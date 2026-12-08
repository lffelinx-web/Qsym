import Foundation
import QSymCore
import QSymIdentity

/// Recepción sin huecos de una conversación (SPEC-001-C §6.3 y §15 P3).
///
/// 1. La interfaz muestra primero la **caché propia** (también sin red).
/// 2. **Puesta al día hacia delante:** páginas de 200 desde `syncedThrough` hasta que una vuelva
///    incompleta. Cada página: primero se guardan los mensajes, después el cursor.
///    Primera apertura (sin cursor): los 50 más recientes.
/// 3. **En vivo** desde el cursor: cada emisión (solo instantáneas del servidor) se guarda y, después,
///    mueve el cursor.
/// 4. **Historial antiguo** bajo demanda: páginas de 50 hacia atrás; no mueven el cursor.
/// 5. Si la recepción falla (sin red, servidor caído), se espera y se repite desde el paso 2.
///
/// El cursor **solo avanza con datos del servidor ya guardados**: nunca con un recibo propio, con
/// la caché del SDK ni con un mensaje pendiente del outbox.
public actor ConversationSynchronizer {
    public struct Configuration: Sendable {
        public var catchUpPageSize = 200
        public var initialPageSize = 50
        public var historyPageSize = 50
        public var retry: RetryPolicy = .standard

        public init() {}
    }

    /// Estado de la recepción, para la interfaz.
    public enum Status: Equatable, Sendable {
        case idle
        case catchingUp
        case live
        /// Sin conexión con el servidor: se muestra la caché y se reintenta.
        case offline(MessagingError)
        /// El almacenamiento local falló: los mensajes se ven, pero el cursor no avanza.
        case storageProblem(LocalStoreError)
    }

    public struct Metrics: Equatable, Sendable {
        public var catchUpPages = 0
        public var catchUpMessages = 0
        public var liveEmissions = 0
        public var historyPages = 0
        public var reconnections = 0
    }

    public let conversation: ConversationID
    private let repository: any MessageRepository
    private let cache: any MessageCache
    private let outbox: (any OutboxStore)?
    private let configuration: Configuration
    private let sleep: @Sendable (Duration) async throws -> Void

    public private(set) var status: Status = .idle
    public private(set) var metrics = Metrics()
    private var subscribers: [UUID: AsyncStream<[ServerMessage]>.Continuation] = [:]
    private var statusSubscribers: [UUID: AsyncStream<Status>.Continuation] = [:]

    public init(
        conversation: ConversationID,
        repository: any MessageRepository,
        cache: any MessageCache,
        outbox: (any OutboxStore)? = nil,
        configuration: Configuration = Configuration(),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.conversation = conversation
        self.repository = repository
        self.cache = cache
        self.outbox = outbox
        self.configuration = configuration
        self.sleep = sleep
    }

    // MARK: Lectura de la caché propia

    /// Todo lo guardado de la conversación (la interfaz nunca lee la caché del SDK).
    public func cached() async -> [ServerMessage] { await cache.all(conversation) }

    public func hasOlder() async -> Bool { await cache.hasOlderOnServer(conversation) }

    /// El contenido actual de la caché al suscribirse y, después, cada cambio (contenido completo).
    public func updates() async -> AsyncStream<[ServerMessage]> {
        let (stream, continuation) = AsyncStream<[ServerMessage]>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let token = UUID()
        subscribers[token] = continuation
        continuation.yield(await cache.all(conversation))
        continuation.onTermination = { [weak self] _ in Task { await self?.removeSubscriber(token) } }
        return stream
    }

    public func statusUpdates() -> AsyncStream<Status> {
        let (stream, continuation) = AsyncStream<Status>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let token = UUID()
        statusSubscribers[token] = continuation
        continuation.yield(status)
        continuation.onTermination = { [weak self] _ in Task { await self?.removeStatusSubscriber(token) } }
        return stream
    }

    // MARK: Recepción

    /// Pone al día y escucha hasta que se cancele la tarea. Ante fallos, espera y repite.
    public func run() async {
        var failures = 0
        while !Task.isCancelled {
            do throws(MessagingError) {
                try await catchUp()
                setStatus(.live)
                failures = 0
                try await listen()
                // El flujo terminó sin error (no debería): se vuelve a empezar.
            } catch {
                if Task.isCancelled { break }
                setStatus(.offline(error))
                if !error.isRetryable { return }
            }
            failures += 1
            metrics.reconnections += 1
            let delay = configuration.retry.nominalDelay(beforeRetry: failures)
            do { try await sleep(delay) } catch { break }
        }
    }

    /// Paso 2: páginas hacia delante desde el cursor confirmado (o los más recientes si no hay).
    public func catchUp() async throws(MessagingError) {
        setStatus(.catchingUp)
        if var cursor = await cache.syncedThrough(conversation) {
            while true {
                let page = try await repository.page(in: conversation, after: cursor, limit: configuration.catchUpPageSize)
                metrics.catchUpPages += 1
                metrics.catchUpMessages += page.messages.count
                guard await absorb(page.messages) else { return }
                if let last = page.messages.last { cursor = last.cursor }
                if page.isComplete { return }
            }
        } else {
            let page = try await repository.page(in: conversation, before: nil, limit: configuration.initialPageSize)
            metrics.catchUpPages += 1
            metrics.catchUpMessages += page.messages.count
            guard await absorb(page.messages) else { return }
            try? await cache.setHasOlderOnServer(!page.isComplete, in: conversation)
        }
    }

    /// Paso 3: en vivo desde el cursor guardado.
    func listen() async throws(MessagingError) {
        let start = await cache.syncedThrough(conversation)
        for try await batch in repository.live(in: conversation, after: start) {
            metrics.liveEmissions += 1
            _ = await absorb(batch)
        }
    }

    /// Paso 4: historial antiguo. Devuelve si queda más en el servidor.
    @discardableResult
    public func loadOlder() async throws(MessagingError) -> Bool {
        let oldest = await cache.all(conversation).first?.cursor
        let page = try await repository.page(in: conversation, before: oldest, limit: configuration.historyPageSize)
        metrics.historyPages += 1
        do throws(LocalStoreError) {
            try await cache.merge(page.messages, in: conversation)
            try await cache.setHasOlderOnServer(!page.isComplete, in: conversation)
        } catch {
            setStatus(.storageProblem(error))
        }
        await publish()
        return !page.isComplete
    }

    /// Guarda mensajes del servidor y, **después**, mueve el cursor al mayor de ellos (§15 P3).
    /// `false` si no se pudieron guardar: el cursor no se mueve.
    @discardableResult
    func absorb(_ messages: [ServerMessage]) async -> Bool {
        let relevant = messages.filter { $0.conversationID == conversation }
        do throws(LocalStoreError) {
            try await cache.merge(relevant, in: conversation)
            if let newest = relevant.map(\.cursor).max() {
                let current = await cache.syncedThrough(conversation)
                if current.map({ $0 < newest }) ?? true {
                    try await cache.setSyncedThrough(newest, in: conversation)
                }
            }
        } catch {
            setStatus(.storageProblem(error))
            await publish()
            return false
        }
        // Los propios ya confirmados por el servidor y guardados salen del outbox.
        if let outbox, !relevant.isEmpty {
            try? await outbox.removeConfirmed(Set(relevant.map(\.id)))
        }
        await publish()
        return true
    }

    // MARK: Publicación

    private func setStatus(_ new: Status) {
        guard new != status else { return }
        status = new
        for continuation in statusSubscribers.values { continuation.yield(new) }
    }

    private func publish() async {
        guard !subscribers.isEmpty else { return }
        let all = await cache.all(conversation)
        for continuation in subscribers.values { continuation.yield(all) }
    }

    private func removeSubscriber(_ token: UUID) { subscribers[token] = nil }
    private func removeStatusSubscriber(_ token: UUID) { statusSubscribers[token] = nil }
}
