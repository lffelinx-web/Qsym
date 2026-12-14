import Foundation
import QSymCore
import QSymIdentity
import Synchronization

/// Motor de envío **único** de una identidad (SPEC-001-C §6.2, §15 P2 y §16.1).
///
/// - **Un solo envío en curso para toda la identidad.** Hay un único bucle de vaciado; `flush()`
///   solo lo despierta. El orden FIFO global implica FIFO por conversación.
/// - **Persistir antes de mostrar:** `send` guarda el mensaje en el outbox antes de devolver.
/// - **Cada intento lleva un número** (`attemptID`). Un recibo de cualquier intento se aplica;
///   un error solo cuenta si viene del intento vigente. Nada saca a un mensaje de `sent`.
/// - **Tiempo límite** de 20 s por intento: el mensaje sigue `pending` con `outcomeUnknown`. La
///   transacción de Firestore puede seguir viva; el siguiente intento de ese mensaje espera a que
///   termine o a que pasen 60 s más, y mientras tanto **ningún mensaje posterior** se envía.
/// - **Reintentos:** errores reintentables → espera de `RetryPolicy` y nuevo intento con el mismo
///   ID (la reconciliación de `store` evita duplicados). Sin red, espera a que vuelva.
/// - Un mensaje con otro remitente (otra identidad) **nunca** se envía (§6.5).
public actor MessageSyncEngine {
    public struct Configuration: Sendable {
        public var attemptTimeout: Duration
        public var overlapGrace: Duration
        public var retry: RetryPolicy
        /// Cada cuánto se vuelve a comprobar la red cuando no la hay.
        public var offlinePoll: Duration

        public init(attemptTimeout: Duration = .seconds(20), overlapGrace: Duration = .seconds(60), retry: RetryPolicy = .standard, offlinePoll: Duration = .seconds(2)) {
            self.attemptTimeout = attemptTimeout
            self.overlapGrace = overlapGrace
            self.retry = retry
            self.offlinePoll = offlinePoll
        }
    }

    /// Métricas de la sesión del motor (para pruebas e informes; sin datos personales).
    public struct Metrics: Equatable, Sendable {
        public var attempts = 0
        public var receipts = 0
        public var alreadyStored = 0
        public var retryableFailures = 0
        public var definitiveFailures = 0
        public var timeouts = 0
        public var lateReceipts = 0
        public var discardedLateErrors = 0
        public var overlapWaits = 0
        public var ignoredForeign = 0
        /// Intentos a los que se dejó de esperar tras el plazo de gracia (su transacción seguía viva).
        public var abandonedAttempts = 0
        /// Mayor número de transacciones del mismo motor vivas a la vez en el servidor (incluidas las
        /// abandonadas). Con un solo envío en curso, solo pasa de 1 cuando se abandona una.
        public var maxAliveTransactions = 0
    }

    private struct InFlight {
        let attempt: UInt64
        let task: Task<Result<StoreReceipt, MessagingError>, Never>
        var timedOut = false
    }

    private enum AttemptOutcome {
        case finished(Result<StoreReceipt, MessagingError>)
        case timedOut
    }

    public let me: QSymID
    private let outbox: any OutboxStore
    private let repository: any MessageRepository
    private let isOnline: @Sendable () -> Bool
    private let configuration: Configuration
    private let sleep: @Sendable (Duration) async throws -> Void

    private var loop: Task<Void, Never>?
    private var wakeRequested = false
    private var stopped = false
    private var inFlight: [MessageID: InFlight] = [:]
    /// Intentos a los que se dejó de esperar tras el plazo de gracia: su resultado, si llega, se aplica.
    private var abandoned: Set<String> = []
    /// Resultados que llegaron mientras el bucle aún esperaba la carrera (se recogen al volver).
    private var earlyResults: [String: Result<StoreReceipt, MessagingError>] = [:]
    private var subscribers: [UUID: AsyncStream<[OutboxEntry]>.Continuation] = [:]
    public private(set) var metrics = Metrics()
    /// Mayor número de envíos simultáneos observado (debe ser siempre 1).
    public private(set) var maxConcurrentStores = 0
    private var concurrentStores = 0
    private var aliveTransactions = 0

    public init(
        me: QSymID,
        outbox: any OutboxStore,
        repository: any MessageRepository,
        isOnline: @escaping @Sendable () -> Bool = { true },
        configuration: Configuration = Configuration(),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.me = me
        self.outbox = outbox
        self.repository = repository
        self.isOnline = isOnline
        self.configuration = configuration
        self.sleep = sleep
    }

    // MARK: API

    /// Guarda el mensaje en el outbox (persistente) y despierta el envío. Si no se puede guardar,
    /// lanza el error y el mensaje **no** existe: no se muestra como pendiente.
    @discardableResult
    public func send(_ message: OutgoingMessage) async throws(LocalStoreError) -> OutboxEntry {
        let entry = try await outbox.enqueue(message)
        await publish()
        flush()
        return entry
    }

    /// «Reintentar» de un mensaje `failed`. Tras `idCollision`, con un ID nuevo.
    public func retry(_ id: MessageID, newID: MessageID? = nil) async throws(LocalStoreError) {
        try await outbox.retry(id, newID: newID)
        await publish()
        flush()
    }

    /// Despierta el bucle (envío, red recuperada, vuelta a primer plano). Nunca abre otro.
    public func flush() {
        guard !stopped else { return }
        wakeRequested = true
        if loop == nil {
            loop = Task { await self.run() }
        }
    }

    /// Detiene el bucle (cierre de sesión o fin de la prueba). Las transacciones vivas terminan solas.
    public func stop() {
        stopped = true
        loop?.cancel()
    }

    public func entries() async -> [OutboxEntry] { await outbox.entries() }

    /// Estado del outbox en cada cambio (el primero, al suscribirse).
    public func updates() -> AsyncStream<[OutboxEntry]> {
        let (stream, continuation) = AsyncStream<[OutboxEntry]>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let token = UUID()
        subscribers[token] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.unsubscribe(token) }
        }
        Task { continuation.yield(await self.outbox.entries()) }
        return stream
    }

    /// Espera (en pruebas) a que no quede nada pendiente o se agote el tiempo.
    public func waitUntilIdle(timeout: Duration) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if await outbox.entries().allSatisfy({ !$0.isPending }), inFlight.isEmpty { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return false
    }

    // MARK: Bucle único

    private func run() async {
        repeat {
            wakeRequested = false
            await drain()
        } while wakeRequested && !stopped && !Task.isCancelled
        loop = nil
    }

    private func nextPending() async -> OutboxEntry? {
        for entry in await outbox.entries() where entry.isPending {
            guard entry.message.senderID == me else {
                // Mensaje de otra identidad en este espacio: se ignora y nunca se envía.
                metrics.ignoredForeign += 1
                continue
            }
            return entry
        }
        return nil
    }

    private func drain() async {
        while !stopped, !Task.isCancelled, let entry = await nextPending() {
            // Sin red: no se intenta. Se vuelve a comprobar cada `offlinePoll`.
            guard isOnline() else {
                do { try await sleep(configuration.offlinePoll) } catch { return }
                continue
            }
            // Una transacción viva de un intento anterior (tiempo agotado): se espera a que termine
            // o a que pasen 60 s más. Mientras, ningún mensaje posterior se adelanta (§15 P2).
            if let alive = inFlight[entry.id] {
                metrics.overlapWaits += 1
                let waited = await waitForOverlap(entry.id, alive)
                if !waited { continue }
                // Si la transacción anterior confirmó, el mensaje ya está `sent`.
                if let current = await outbox.entries().first(where: { $0.id == entry.id }), !current.isPending { continue }
            }

            let attempt: UInt64
            do { attempt = try await outbox.beginAttempt(entry.id) } catch {
                // No se puede guardar el intento: se reintenta más tarde sin enviar.
                do { try await sleep(configuration.retry.maxDelay) } catch { return }
                continue
            }
            metrics.attempts += 1

            switch await attemptStore(entry.message, attempt: attempt) {
            case .finished(.success(let receipt)):
                await applyReceipt(receipt, to: entry.id)
            case .finished(.failure(let error)) where error.isRetryable:
                metrics.retryableFailures += 1
                try? await outbox.recordRetryable(entry.id, error, attempt: attempt)
                await publish()
                guard await backOff(entry.id) else { return }
            case .finished(.failure(let error)):
                metrics.definitiveFailures += 1
                try? await outbox.markFailed(entry.id, error, attempt: attempt)
                await publish()
            case .timedOut:
                metrics.timeouts += 1
                try? await outbox.recordRetryable(entry.id, .outcomeUnknown, attempt: attempt)
                await publish()
                guard await backOff(entry.id) else { return }
            }
        }
    }

    /// Espera de `RetryPolicy` según los fallos consecutivos del mensaje. `false` si se canceló.
    private func backOff(_ id: MessageID) async -> Bool {
        let failures = await outbox.entries().first(where: { $0.id == id })?.retryableFailures ?? 1
        let delay = configuration.retry.jittered(configuration.retry.nominalDelay(beforeRetry: max(1, failures)), unit: Double.random(in: 0...1))
        do { try await sleep(delay) } catch { return false }
        return true
    }

    private func attemptStore(_ message: OutgoingMessage, attempt: UInt64) async -> AttemptOutcome {
        let repository = self.repository
        concurrentStores += 1
        maxConcurrentStores = max(maxConcurrentStores, concurrentStores)
        // Tarea no estructurada: cancelarla no cancela la transacción de Firestore, y su resultado
        // tardío se sigue recibiendo (§15 P2).
        let task = Task<Result<StoreReceipt, MessagingError>, Never> {
            do throws(MessagingError) { return .success(try await repository.store(message)) }
            catch { return .failure(error) }
        }
        inFlight[message.id] = InFlight(attempt: attempt, task: task)
        aliveTransactions += 1
        metrics.maxAliveTransactions = max(metrics.maxAliveTransactions, aliveTransactions)
        Task { [weak self] in
            let result = await task.value
            await self?.completed(message.id, attempt: attempt, result: result)
        }

        // Carrera entre el resultado y el tiempo límite. No se usa un grupo de tareas: un grupo
        // espera a TODAS sus tareas, y esperar el valor de la transacción no se puede cancelar, así
        // que el tiempo agotado no se notaría hasta que la transacción terminara.
        let timeout = configuration.attemptTimeout
        let sleep = self.sleep
        let once = ResumeOnce()
        var outcome: AttemptOutcome = await withCheckedContinuation { continuation in
            let timer = Task {
                do { try await sleep(timeout) } catch { return }
                if once.claim() { continuation.resume(returning: .timedOut) }
            }
            Task {
                let result = await task.value
                timer.cancel()
                if once.claim() { continuation.resume(returning: .finished(result)) }
            }
        }
        concurrentStores -= 1
        // Si el resultado llegó justo al agotarse el tiempo, cuenta como a tiempo.
        if let early = earlyResults.removeValue(forKey: Self.key(message.id, attempt)), case .timedOut = outcome {
            outcome = .finished(early)
        }
        if case .timedOut = outcome {
            inFlight[message.id]?.timedOut = true
        } else if inFlight[message.id]?.attempt == attempt {
            inFlight[message.id] = nil
        }
        return outcome
    }

    /// Resultado de una transacción, llegue cuando llegue (§15 P2).
    ///
    /// - A tiempo: lo gestiona el bucle (aquí no se hace nada).
    /// - Tras el tiempo límite (o tras dejar de esperarlo): se aplica aquí. La entrada de `inFlight`
    ///   se retira **después** de aplicar el resultado, para que el bucle no lance otro intento
    ///   mientras el recibo aún no consta.
    private func completed(_ id: MessageID, attempt: UInt64, result: Result<StoreReceipt, MessagingError>) async {
        aliveTransactions -= 1
        let key = Self.key(id, attempt)
        let tracked = inFlight[id]?.attempt == attempt
        if tracked, inFlight[id]?.timedOut == false {
            earlyResults[key] = result // a tiempo: el bucle lo recoge al volver de la carrera
            return
        }
        if !tracked, abandoned.remove(key) == nil { return } // ya gestionado por el bucle
        switch result {
        case .success(let receipt):
            // Un recibo de cualquier intento se aplica: pending o failed → sent; sent no cambia.
            metrics.lateReceipts += 1
            await applyReceipt(receipt, to: id)
        case .failure(let error):
            // Un error tardío solo cuenta si viene del intento vigente y es definitivo.
            let current = await outbox.entries().first { $0.id == id }
            if current?.attemptID == attempt, current?.isPending == true, !error.isRetryable {
                metrics.definitiveFailures += 1
                try? await outbox.markFailed(id, error, attempt: attempt)
                await publish()
            } else {
                metrics.discardedLateErrors += 1
            }
        }
        if inFlight[id]?.attempt == attempt { inFlight[id] = nil }
        flush()
    }

    private static func key(_ id: MessageID, _ attempt: UInt64) -> String { "\(id.rawValue)#\(attempt)" }

    private func applyReceipt(_ receipt: StoreReceipt, to id: MessageID) async {
        metrics.receipts += 1
        if receipt.outcome == .alreadyStored { metrics.alreadyStored += 1 }
        try? await outbox.markSent(id, receipt: receipt)
        await publish()
    }

    /// Espera a que la transacción viva de un intento anterior termine (y su resultado se aplique)
    /// o a que pase el plazo de gracia (60 s). Después deja de bloquear la cola; si esa transacción
    /// confirma más tarde, su recibo se sigue aplicando. `false` si se canceló.
    private func waitForOverlap(_ id: MessageID, _ alive: InFlight) async -> Bool {
        let deadline = ContinuousClock.now + configuration.overlapGrace
        while inFlight[id]?.attempt == alive.attempt, ContinuousClock.now < deadline {
            do { try await Task.sleep(for: .milliseconds(10)) } catch { return false }
        }
        if inFlight[id]?.attempt == alive.attempt {
            inFlight[id] = nil
            abandoned.insert(Self.key(id, alive.attempt))
            metrics.abandonedAttempts += 1
        }
        return true
    }

    // MARK: Publicación

    private func publish() async {
        guard !subscribers.isEmpty else { return }
        let entries = await outbox.entries()
        for continuation in subscribers.values { continuation.yield(entries) }
    }

    private func unsubscribe(_ token: UUID) { subscribers[token] = nil }
}

/// Garantiza que una continuación se reanude una sola vez (carrera resultado / tiempo límite).
final class ResumeOnce: Sendable {
    private let claimed = Mutex(false)
    func claim() -> Bool { claimed.withLock { done in defer { done = true }; return !done } }
}
