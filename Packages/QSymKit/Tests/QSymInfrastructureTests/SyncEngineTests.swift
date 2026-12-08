import FirebaseFirestore
import Foundation
import Synchronization
import Testing
import QSymCore
import QSymIdentity
@testable import QSymMessaging
@testable import QSymInfrastructure

/// Repositorio con comportamientos programables por llamada a `store` (dobles `Faulty…`, §3):
/// guarda de verdad en un `InMemoryMessageRepository` y retrasa, pierde o sustituye la respuesta.
final class ScriptedMessageRepository: MessageRepository {
    enum Behavior: Sendable {
        case pass
        /// No guarda y falla.
        case fail(MessagingError)
        /// Guarda y, aun así, responde con error (confirmación perdida).
        case storeThenFail(MessagingError)
        /// Guarda al instante y responde tarde.
        case delayResult(Duration)
        /// Responde tarde con error, sin guardar.
        case delayThenFail(Duration, MessagingError)
    }

    let base = InMemoryMessageRepository()
    private let script = Mutex<[Behavior]>([])
    private let calls = Mutex<[MessageID]>([])

    func then(_ behaviors: Behavior...) { script.withLock { $0 += behaviors } }
    var storeCalls: [MessageID] { calls.withLock { $0 } }

    func store(_ message: OutgoingMessage) async throws(MessagingError) -> StoreReceipt {
        calls.withLock { $0.append(message.id) }
        let behavior = script.withLock { $0.isEmpty ? Behavior.pass : $0.removeFirst() }
        switch behavior {
        case .pass:
            return try await base.store(message)
        case .fail(let error):
            throw error
        case .storeThenFail(let error):
            _ = try await base.store(message)
            throw error
        case .delayResult(let delay):
            let receipt = try await base.store(message)
            try? await Task.sleep(for: delay)
            return receipt
        case .delayThenFail(let delay, let error):
            try? await Task.sleep(for: delay)
            throw error
        }
    }

    func page(in id: ConversationID, after: MessageCursor?, limit: Int) async throws(MessagingError) -> MessagePage {
        try await base.page(in: id, after: after, limit: limit)
    }
    func page(in id: ConversationID, before: MessageCursor?, limit: Int) async throws(MessagingError) -> MessagePage {
        try await base.page(in: id, before: before, limit: limit)
    }
    func live(in id: ConversationID, after: MessageCursor?) -> MessagingStream<[ServerMessage]> { base.live(in: id, after: after) }
}

/// Bandera de red para el motor.
final class NetworkFlag: Sendable {
    private let online = Mutex(true)
    init(_ value: Bool) { online.withLock { $0 = value } }
    func set(_ value: Bool) { online.withLock { $0 = value } }
    var isOnline: Bool { online.withLock { $0 } }
}

/// Registra cada estado publicado de un mensaje, para comprobar las transiciones.
actor StateRecorder {
    private(set) var history: [MessageID: [OutgoingState]] = [:]
    func record(_ entries: [OutboxEntry]) {
        for entry in entries where history[entry.id]?.last != entry.state { history[entry.id, default: []].append(entry.state) }
    }
}

private func quickConfig(timeout: Duration = .seconds(5), grace: Duration = .seconds(2)) -> MessageSyncEngine.Configuration {
    MessageSyncEngine.Configuration(
        attemptTimeout: timeout, overlapGrace: grace,
        retry: RetryPolicy(maxAttempts: 1, baseDelay: .milliseconds(20), maxDelay: .milliseconds(80), jitter: 0),
        offlinePoll: .milliseconds(20)
    )
}

/// Si en algún momento estuvo `failed`.
private func wasFailed(_ states: [OutgoingState]) -> Bool {
    states.contains { if case .failed = $0 { true } else { false } }
}

/// `sent` nunca vuelve a otro estado.
private func neverLeavesSent(_ states: [OutgoingState]) -> Bool {
    guard let firstSent = states.firstIndex(where: \.isSent) else { return true }
    return states[firstSent...].allSatisfy(\.isSent)
}

@Suite("C3 · MessageSyncEngine (envío único, intentos y confirmaciones tardías)")
struct MessageSyncEngineTests {
    @Test("100 send y 50 flush concurrentes → un solo envío en curso, FIFO y cero duplicados")
    func singleFlightFIFO() async throws {
        let repo = ScriptedMessageRepository(), outbox = InMemoryOutboxStore()
        let engine = MessageSyncEngine(me: alicePersist, outbox: outbox, repository: repo, configuration: quickConfig())
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<100 { group.addTask { _ = try? await engine.send(outgoingPersist("m\(i)", at: Double(i))) } }
            for _ in 0..<50 { group.addTask { await engine.flush() } }
        }
        #expect(await engine.waitUntilIdle(timeout: .seconds(20)))
        #expect(await engine.maxConcurrentStores == 1)
        let fifo = await outbox.entries().map(\.id)
        let server = try await repo.base.page(in: cidPersist, after: nil, limit: 500).messages.map(\.id)
        #expect(server == fifo, "El orden del servidor es el del outbox")
        #expect(Set(server).count == 100 && repo.storeCalls.count == 100)
    }

    @Test("Sin red no se intenta; al volver, los 50 salen en orden y una sola vez")
    func offlineThenOnline() async throws {
        let repo = ScriptedMessageRepository(), outbox = InMemoryOutboxStore(), network = NetworkFlag(false)
        let engine = MessageSyncEngine(me: alicePersist, outbox: outbox, repository: repo, isOnline: { network.isOnline }, configuration: quickConfig())
        for i in 0..<50 { try await engine.send(outgoingPersist("sin red \(i)", at: Double(i))) }
        try await Task.sleep(for: .milliseconds(200))
        #expect(repo.storeCalls.isEmpty, "Sin red, el motor no intenta")
        let pending = await outbox.entries().filter(\.isPending).count
        #expect(pending == 50)
        network.set(true)
        #expect(await engine.waitUntilIdle(timeout: .seconds(20)))
        let server = try await repo.base.page(in: cidPersist, after: nil, limit: 100).messages
        #expect(server.map(\.body) == (0..<50).map { "sin red \($0)" })
        #expect(repo.storeCalls.count == 50)
    }

    @Test("Cierre con pendientes y relanzamiento: el nuevo motor reenvía exactamente esos mensajes")
    func relaunchWithPending() async throws {
        let dir = try LocalMessagingStorage.directory(for: alicePersist, root: temporaryRoot())
        let repo = ScriptedMessageRepository(), network = NetworkFlag(false)
        let before = MessageSyncEngine(me: alicePersist, outbox: FileOutboxStore(me: alicePersist, identityDirectory: dir), repository: repo, isOnline: { network.isOnline }, configuration: quickConfig())
        var ids: [MessageID] = []
        for i in 0..<20 { ids.append(try await before.send(outgoingPersist("antes de cerrar \(i)", at: Double(i))).id) }
        await before.stop()

        let after = MessageSyncEngine(me: alicePersist, outbox: FileOutboxStore(me: alicePersist, identityDirectory: dir), repository: repo, isOnline: { network.isOnline }, configuration: quickConfig())
        #expect(await after.entries().map(\.id) == ids)
        network.set(true)
        await after.flush()
        #expect(await after.waitUntilIdle(timeout: .seconds(20)))
        let server = try await repo.base.page(in: cidPersist, after: nil, limit: 100).messages.map(\.id)
        #expect(server == ids && repo.storeCalls == ids, "Exactamente esos, en orden y una vez")
    }

    @Test("Confirmación perdida → el reintento es alreadyStored, sin duplicado")
    func lostConfirmation() async throws {
        let repo = ScriptedMessageRepository(), outbox = InMemoryOutboxStore(), recorder = StateRecorder()
        repo.then(.storeThenFail(.outcomeUnknown))
        let engine = MessageSyncEngine(me: alicePersist, outbox: outbox, repository: repo, configuration: quickConfig())
        let watching = Task { for await entries in await engine.updates() { await recorder.record(entries) } }
        let entry = try await engine.send(outgoingPersist("confirmación perdida"))
        #expect(await engine.waitUntilIdle(timeout: .seconds(10)))
        #expect(repo.storeCalls == [entry.id, entry.id])
        #expect(try await repo.base.page(in: cidPersist, after: nil, limit: 10).messages.count == 1)
        #expect(await engine.metrics.alreadyStored == 1)
        let final = await outbox.entries().first?.state
        #expect(final?.isSent == true)
        watching.cancel()
    }

    @Test("Tiempo agotado con la transacción viva: no se lanza otra; el recibo tardío se aplica y nunca hay failed")
    func lateReceiptAfterTimeout() async throws {
        let repo = ScriptedMessageRepository(), outbox = InMemoryOutboxStore(), recorder = StateRecorder()
        repo.then(.delayResult(.milliseconds(600)))
        let engine = MessageSyncEngine(me: alicePersist, outbox: outbox, repository: repo, configuration: quickConfig(timeout: .milliseconds(100), grace: .seconds(5)))
        let watching = Task { for await entries in await engine.updates() { await recorder.record(entries) } }
        let first = try await engine.send(outgoingPersist("tarde"))
        let second = try await engine.send(outgoingPersist("después"))
        #expect(await engine.waitUntilIdle(timeout: .seconds(10)))
        let metrics = await engine.metrics
        #expect(metrics.timeouts == 1 && metrics.lateReceipts == 1 && metrics.overlapWaits >= 1)
        #expect(repo.storeCalls == [first.id, second.id], "Una sola transacción del primero; el segundo no se adelantó")
        let history = await recorder.history[first.id] ?? []
        #expect(!wasFailed(history))
        #expect(neverLeavesSent(history))
        let server = try await repo.base.page(in: cidPersist, after: nil, limit: 10).messages.map(\.id)
        #expect(server == [first.id, second.id])
        watching.cancel()
    }

    @Test("Recibo tardío después de un failed del intento vigente → pasa a sent; nada lo saca de sent")
    func lateReceiptAfterFailed() async throws {
        let repo = ScriptedMessageRepository(), outbox = InMemoryOutboxStore(), recorder = StateRecorder()
        // 1.º: guarda y responde tarde (tras el tiempo límite). 2.º (tras la gracia): rechazo definitivo.
        repo.then(.delayResult(.milliseconds(700)), .fail(.notAllowed))
        let engine = MessageSyncEngine(me: alicePersist, outbox: outbox, repository: repo, configuration: quickConfig(timeout: .milliseconds(100), grace: .milliseconds(50)))
        let watching = Task { for await entries in await engine.updates() { await recorder.record(entries) } }
        let entry = try await engine.send(outgoingPersist("tardío tras failed"))
        try await Task.sleep(for: .milliseconds(1_500))
        let history = await recorder.history[entry.id] ?? []
        #expect(history.contains(.failed(.notAllowed)))
        #expect(history.last?.isSent == true, "El recibo tardío se aplica aunque estuviera failed")
        #expect(neverLeavesSent(history))
        #expect(try await repo.base.page(in: cidPersist, after: nil, limit: 10).messages.count == 1)
        watching.cancel()
    }

    @Test("Un error tardío de un intento anterior se descarta")
    func lateErrorDiscarded() async throws {
        let repo = ScriptedMessageRepository(), outbox = InMemoryOutboxStore(), recorder = StateRecorder()
        repo.then(.delayThenFail(.milliseconds(700), .notAllowed), .pass)
        let engine = MessageSyncEngine(me: alicePersist, outbox: outbox, repository: repo, configuration: quickConfig(timeout: .milliseconds(100), grace: .milliseconds(50)))
        let watching = Task { for await entries in await engine.updates() { await recorder.record(entries) } }
        let entry = try await engine.send(outgoingPersist("error tardío"))
        try await Task.sleep(for: .milliseconds(1_500))
        let history = await recorder.history[entry.id] ?? []
        #expect(history.last?.isSent == true)
        #expect(!wasFailed(history))
        #expect(await engine.metrics.discardedLateErrors >= 1)
        watching.cancel()
    }

    @Test("Un mensaje con otro remitente en el outbox nunca se envía")
    func foreignNeverSent() async throws {
        let repo = ScriptedMessageRepository(), outbox = InMemoryOutboxStore()
        _ = try await outbox.enqueue(outgoingPersist("de otra identidad", from: bobPersist))
        let engine = MessageSyncEngine(me: alicePersist, outbox: outbox, repository: repo, configuration: quickConfig())
        let mine = try await engine.send(outgoingPersist("mío"))
        try await Task.sleep(for: .milliseconds(200))
        #expect(repo.storeCalls == [mine.id])
        #expect(await engine.metrics.ignoredForeign >= 1)
    }

    @Test("Sin espacio al encolar: el motor no lo recibe y no envía nada")
    func storageFailureOnSend() async {
        let repo = ScriptedMessageRepository(), outbox = InMemoryOutboxStore()
        outbox.setWriteFailure(.insufficientStorage)
        let engine = MessageSyncEngine(me: alicePersist, outbox: outbox, repository: repo, configuration: quickConfig())
        await #expect(throws: LocalStoreError.insufficientStorage) { try await engine.send(outgoingPersist("no cabe")) }
        try? await Task.sleep(for: .milliseconds(100))
        #expect(repo.storeCalls.isEmpty)
    }
}

/// Repositorio que reproduce una secuencia fija de emisiones en vivo.
final class ReplayRepository: MessageRepository {
    let emissions: [[ServerMessage]]
    init(_ emissions: [[ServerMessage]]) { self.emissions = emissions }
    func store(_ message: OutgoingMessage) async throws(MessagingError) -> StoreReceipt { throw .notAllowed }
    func page(in id: ConversationID, after: MessageCursor?, limit: Int) async throws(MessagingError) -> MessagePage { MessagePage(messages: [], isComplete: true) }
    func page(in id: ConversationID, before: MessageCursor?, limit: Int) async throws(MessagingError) -> MessagePage { MessagePage(messages: [], isComplete: true) }
    func live(in id: ConversationID, after: MessageCursor?) -> MessagingStream<[ServerMessage]> {
        let (stream, continuation) = MessagingStream<[ServerMessage]>.makeStream()
        for emission in emissions { continuation.yield(.success(emission)) }
        continuation.finish()
        return stream
    }
}

@Suite("C3 · ConversationSynchronizer (puesta al día sin huecos, cursores e historial)")
struct ConversationSynchronizerTests {
    @Test("300 mensajes acumulados mientras estaba cerrada: la puesta al día por páginas no deja huecos ni duplicados")
    func accumulated300() async throws {
        let repo = InMemoryMessageRepository()
        let dir = try LocalMessagingStorage.directory(for: bobPersist, root: temporaryRoot())
        for i in 0..<5 { _ = try await repo.store(outgoingPersist("previo \(i)")) }
        let first = ConversationSynchronizer(conversation: cidPersist, repository: repo, cache: FileMessageCache(identityDirectory: dir))
        try await first.catchUp()
        for i in 0..<300 { _ = try await repo.store(outgoingPersist("acumulado \(i)", at: Double(i))) }

        // Relanzamiento: otra instancia de la caché sobre la misma carpeta.
        let cache = FileMessageCache(identityDirectory: dir)
        let relaunched = ConversationSynchronizer(conversation: cidPersist, repository: repo, cache: cache)
        try await relaunched.catchUp()
        let server = try await repo.page(in: cidPersist, after: nil, limit: 1_000).messages
        let cached = await cache.all(cidPersist)
        #expect(cached.map(\.id) == server.map(\.id), "Igual que el servidor: sin huecos y en orden")
        #expect(Set(cached.map(\.id)).count == 305)
        #expect(await cache.syncedThrough(cidPersist) == server.last?.cursor)
        let metrics = await relaunched.metrics
        #expect(metrics.catchUpPages == 2 && metrics.catchUpMessages == 300, "Páginas de 200: 200 + 100")
    }

    @Test("Si la caché no puede guardar, el cursor no avanza; al recuperarse, continúa sin huecos")
    func cursorOnlyWithPersistedData() async throws {
        let repo = InMemoryMessageRepository(), cache = InMemoryMessageCache()
        for i in 0..<10 { _ = try await repo.store(outgoingPersist("m\(i)")) }
        let sync = ConversationSynchronizer(conversation: cidPersist, repository: repo, cache: cache)
        cache.setWriteFailure(.insufficientStorage)
        try await sync.catchUp()
        #expect(await cache.syncedThrough(cidPersist) == nil)
        #expect(await sync.status == .storageProblem(.insufficientStorage))
        cache.setWriteFailure(nil)
        try await sync.catchUp()
        let server = try await repo.page(in: cidPersist, after: nil, limit: 100).messages
        #expect(await cache.all(cidPersist).map(\.id) == server.map(\.id))
        #expect(await cache.syncedThrough(cidPersist) == server.last?.cursor)
    }

    @Test("Historial antiguo por páginas de 50, sin mover el cursor; y disponible sin red desde la caché")
    func olderHistory() async throws {
        let repo = InMemoryMessageRepository(), cache = InMemoryMessageCache()
        for i in 0..<120 { _ = try await repo.store(outgoingPersist("h\(i)")) }
        let sync = ConversationSynchronizer(conversation: cidPersist, repository: repo, cache: cache)
        try await sync.catchUp()
        let firstPage = await cache.all(cidPersist).count, older = await cache.hasOlderOnServer(cidPersist)
        #expect(firstPage == 50 && older)
        let cursor = await cache.syncedThrough(cidPersist)
        #expect(try await sync.loadOlder())
        #expect(try await sync.loadOlder() == false)
        #expect(await cache.all(cidPersist).map(\.body) == (0..<120).map { "h\($0)" })
        #expect(await cache.syncedThrough(cidPersist) == cursor)

        // Sin red: otra instancia (relanzamiento) lee la caché propia sin tocar el servidor.
        let offline = ConversationSynchronizer(conversation: cidPersist, repository: ReplayRepository([]), cache: cache)
        #expect(await offline.cached().count == 120)
    }

    /// §16.2 · prueba obligatoria: la misma secuencia de instantáneas (servidor, caché y servidor
    /// otra vez) produce la misma caché propia y el mismo cursor, sea cual sea el orden en que
    /// lleguen las de caché.
    @Test("§16.2: el orden de las instantáneas de la caché del SDK no cambia la caché propia ni el cursor")
    func snapshotOrderIndependence() async throws {
        func doc(_ m: ServerMessage) -> (id: String, data: [String: Any]) {
            (m.id.rawValue, ["senderId": m.senderID.rawValue, "body": m.body, "clientCreatedAt": Timestamp(seconds: 1, nanoseconds: 0),
                             "createdAt": Timestamp(seconds: m.serverCreatedAt.seconds, nanoseconds: m.serverCreatedAt.nanos)])
        }
        let m1 = serverPersist("uno", second: 10), m2 = serverPersist("dos", second: 11), m3 = serverPersist("tres", second: 12)
        let ghost = serverPersist("solo en la caché del SDK", second: 13)
        let server1 = FirestoreMessageSchema.Snapshot(isFromCache: false, hasPendingWrites: false, documents: [doc(m1), doc(m2)])
        let server2 = FirestoreMessageSchema.Snapshot(isFromCache: false, hasPendingWrites: false, documents: [doc(m1), doc(m2), doc(m3)])
        let caches = [
            FirestoreMessageSchema.Snapshot(isFromCache: true, hasPendingWrites: false, documents: [doc(m1)]),
            FirestoreMessageSchema.Snapshot(isFromCache: true, hasPendingWrites: false, documents: [doc(m1), doc(m2), doc(m3), doc(ghost)]),
            FirestoreMessageSchema.Snapshot(isFromCache: false, hasPendingWrites: true, documents: [doc(m1), doc(ghost)]),
        ]
        // Todas las intercalaciones: los tres de caché en cualquier orden y posición, con server1 antes que server2.
        var sequences: [[FirestoreMessageSchema.Snapshot]] = []
        let cacheOrders = [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]]
        for order in cacheOrders {
            for first in 0...3 {
                for second in first...3 {
                    var sequence = order.map { caches[$0] }
                    sequence.insert(server2, at: second)
                    sequence.insert(server1, at: first)
                    sequences.append(sequence)
                }
            }
        }
        var results: Set<String> = []
        for sequence in sequences {
            let emissions = sequence.compactMap { FirestoreMessageSchema.emission(for: $0, in: cidPersist) }
            let cache = InMemoryMessageCache()
            let sync = ConversationSynchronizer(conversation: cidPersist, repository: ReplayRepository(emissions), cache: cache)
            try await sync.listen()
            let ids = await cache.all(cidPersist).map(\.id.rawValue).joined(separator: ",")
            let cursor = await cache.syncedThrough(cidPersist)?.messageID.rawValue ?? "-"
            results.insert("\(ids)|\(cursor)")
        }
        #expect(sequences.count == 6 * 10)
        #expect(results == ["\([m1, m2, m3].map(\.id.rawValue).joined(separator: ","))|\(m3.id.rawValue)"], "\(results)")
    }
}
