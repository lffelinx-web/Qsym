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
        /// La transacción sigue viva hasta que la prueba abre la compuerta; entonces guarda (como haría
        /// Firestore: si el documento ya existe, `alreadyStored`) o falla con `error`.
        case hold(Gate, failing: MessagingError? = nil)
        /// Guarda al instante y responde cuando la prueba abre la compuerta: `delayResult` con el orden
        /// fijado por eventos en lugar del reloj (I-6).
        case storeThenHold(Gate)
    }

    let base = InMemoryMessageRepository()
    private let script = Mutex<[Behavior]>([])
    private let calls = Mutex<[MessageID]>([])
    /// I-6 · traza opcional (solo medidas): no cambia el comportamiento del doble.
    private let trace: I6Trace?

    init(trace: I6Trace? = nil) { self.trace = trace }

    func then(_ behaviors: Behavior...) { script.withLock { $0 += behaviors } }
    var storeCalls: [MessageID] { calls.withLock { $0 } }

    func store(_ message: OutgoingMessage) async throws(MessagingError) -> StoreReceipt {
        let n = calls.withLock { $0.append(message.id); return $0.count }
        let behavior = script.withLock { $0.isEmpty ? Behavior.pass : $0.removeFirst() }
        guard let trace else { return try await perform(behavior, message) }
        trace.event("store \(n) · inicio · \(behavior)")
        do throws(MessagingError) {
            let receipt = try await perform(behavior, message)
            trace.event("store \(n) · fin · \(receipt.outcome)")
            return receipt
        } catch {
            trace.event("store \(n) · error · \(error)")
            throw error
        }
    }

    private func perform(_ behavior: Behavior, _ message: OutgoingMessage) async throws(MessagingError) -> StoreReceipt {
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
        case .hold(let gate, let failure):
            await gate.wait()
            if let failure { throw failure }
            return try await base.store(message)
        case .storeThenHold(let gate):
            let receipt = try await base.store(message)
            await gate.wait()
            return receipt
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

/// Compuerta que la prueba abre cuando quiere que una transacción «viva» termine.
final class Gate: Sendable {
    private let stream: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation
    init() { (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1)) }
    func open() { continuation.yield(); continuation.finish() }
    func wait() async { for await _ in stream { return } }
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
        // I-9 · cada motor recibe un envoltorio que etiqueta sus llamadas a `store` y las reenvía al
        // mismo doble `repo` (mismas respuestas y mismo orden; solo medida, §19 de I3-COMPARATIVE).
        let storeLog = I9StoreLog()
        let before = MessageSyncEngine(me: alicePersist, outbox: FileOutboxStore(me: alicePersist, identityDirectory: dir), repository: I9TaggedRepository(repo, engine: "antes", log: storeLog), isOnline: { network.isOnline }, configuration: quickConfig())
        var ids: [MessageID] = []
        for i in 0..<20 { ids.append(try await before.send(outgoingPersist("antes de cerrar \(i)", at: Double(i))).id) }
        await before.stop()
        storeLog.mark("motor «antes» detenido")

        let after = MessageSyncEngine(me: alicePersist, outbox: FileOutboxStore(me: alicePersist, identityDirectory: dir), repository: I9TaggedRepository(repo, engine: "después", log: storeLog), isOnline: { network.isOnline }, configuration: quickConfig())
        #expect(await after.entries().map(\.id) == ids)
        network.set(true)
        storeLog.mark("red disponible")
        await after.flush()
        let idle = await after.waitUntilIdle(timeout: .seconds(20))
        storeLog.mark("waitUntilIdle=\(idle)")
        #expect(idle)
        let server = try await repo.base.page(in: cidPersist, after: nil, limit: 100).messages.map(\.id)
        let calls = repo.storeCalls
        print("EVIDENCIA I-9 · llamadas a store=\(calls.count) · servidor=\(server.count) · esperadas=\(ids.count)")
        if !(server == ids && calls == ids) {
            print(storeLog.report(expected: ids, server: server, storeCalls: calls))
        }
        #expect(server == ids && repo.storeCalls == ids, "Exactamente esos, en orden y una vez")
    }

    @Test("Confirmación perdida → el reintento es alreadyStored, sin duplicado")
    func lostConfirmation() async throws {
        let trace = I6Trace("confirmación perdida"); trace.startProbe(); defer { trace.finish() }
        let repo = ScriptedMessageRepository(trace: trace), outbox = InMemoryOutboxStore(), recorder = StateRecorder()
        repo.then(.storeThenFail(.outcomeUnknown))
        let engine = MessageSyncEngine(me: alicePersist, outbox: outbox, repository: repo, configuration: quickConfig())
        let watching = Task {
            let updates = await engine.updates()
            trace.event("suscripción lista")
            for await entries in updates { trace.event("emisión · \(entries.map { "\($0.state)" })"); await recorder.record(entries) }
        }
        let entry = try await engine.send(outgoingPersist("confirmación perdida"))
        trace.event("send devuelto")
        let idle = await engine.waitUntilIdle(timeout: .seconds(10))
        let metrics = await engine.metrics
        trace.event("waitUntilIdle=\(idle) · llamadas a store=\(repo.storeCalls.count) · métricas \(metrics)")
        #expect(idle)
        #expect(repo.storeCalls == [entry.id, entry.id])
        #expect(try await repo.base.page(in: cidPersist, after: nil, limit: 10).messages.count == 1)
        #expect(await engine.metrics.alreadyStored == 1)
        let final = await outbox.entries().first?.state
        trace.event("estado final en el outbox · \(final.map { "\($0)" } ?? "nil")")
        #expect(final?.isSent == true)
        watching.cancel()
    }

    // I-6 · Estas tres pruebas usaban el reloj real: un tiempo límite de 100 ms frente a respuestas
    // retenidas 600–700 ms. Con excesos del planificador de ese orden (unos 650 ms en 48914617646) el
    // escenario no llegaba a construirse. Ahora el orden lo fijan eventos: el tiempo límite vence cuando
    // la prueba lo indica (`ManualAttemptTimer`) y la respuesta retenida sale al abrir una compuerta.
    // Mismo escenario, mismos límites y margen de gracia, mismas comprobaciones (I3-COMPARATIVE §21).

    @Test("Tiempo agotado con la transacción viva: no se lanza otra; el recibo tardío se aplica y nunca hay failed")
    func lateReceiptAfterTimeout() async throws {
        let trace = I6Trace("recibo tardío tras tiempo agotado"); trace.startProbe(); defer { trace.finish() }
        let repo = ScriptedMessageRepository(trace: trace), outbox = InMemoryOutboxStore(), recorder = StateRecorder()
        let timer = ManualAttemptTimer(timeout: .milliseconds(100)), gate = Gate()
        // Antes: `.delayResult(600 ms)` (guarda al instante y responde tarde). Ahora responde al abrir `gate`.
        repo.then(.storeThenHold(gate))
        let engine = MessageSyncEngine(me: alicePersist, outbox: I6Outbox(outbox, trace: trace), repository: repo, configuration: quickConfig(timeout: .milliseconds(100), grace: .seconds(5)),
                                       sleep: { try await timer.sleep($0) })
        let watching = Task { for await entries in await engine.updates() { await recorder.record(entries) } }
        let first = try await engine.send(outgoingPersist("tarde"))
        let second = try await engine.send(outgoingPersist("después"))
        // Evento 1: vence el tiempo límite del primer intento con la transacción aún viva.
        let armed = await eventually { timer.count >= 1 }
        #expect(armed, "El tiempo límite del primer intento se arma")
        timer.fire(0)
        // Evento 2: el bucle está esperando a la transacción viva; entonces llega el recibo tardío.
        let waiting = await eventually { await engine.metrics.overlapWaits >= 1 }
        trace.event("espera a la transacción viva=\(waiting) · llamadas a store=\(repo.storeCalls.count)")
        gate.open()
        #expect(await engine.waitUntilIdle(timeout: .seconds(10)))
        let metrics = await engine.metrics
        #expect(metrics.timeouts == 1 && metrics.lateReceipts == 1 && metrics.overlapWaits >= 1)
        #expect(repo.storeCalls == [first.id, second.id], "Una sola transacción del primero; el segundo no se adelantó")
        let history = await settledHistory(first.id, outbox: outbox, recorder: recorder)
        #expect(!wasFailed(history))
        #expect(neverLeavesSent(history))
        let server = try await repo.base.page(in: cidPersist, after: nil, limit: 10).messages.map(\.id)
        #expect(server == [first.id, second.id])
        await trace.classify(engine: engine, repo: repo, recorder: recorder)
        watching.cancel()
    }

    @Test("Recibo tardío después de un failed del intento vigente → pasa a sent; nada lo saca de sent")
    func lateReceiptAfterFailed() async throws {
        let trace = I6Trace("recibo tardío tras failed"); trace.startProbe(); defer { trace.finish() }
        let repo = ScriptedMessageRepository(trace: trace), outbox = InMemoryOutboxStore(), recorder = StateRecorder()
        let timer = ManualAttemptTimer(timeout: .milliseconds(100)), gate = Gate()
        // 1.º: guarda y responde tarde (antes `.delayResult(700 ms)`; ahora al abrir `gate`, tras el failed).
        // 2.º (tras la gracia): rechazo definitivo.
        repo.then(.storeThenHold(gate), .fail(.notAllowed))
        let engine = MessageSyncEngine(me: alicePersist, outbox: I6Outbox(outbox, trace: trace), repository: repo, configuration: quickConfig(timeout: .milliseconds(100), grace: .milliseconds(50)),
                                       sleep: { try await timer.sleep($0) })
        let watching = Task {
            let updates = await engine.updates()
            trace.event("suscripción lista")
            for await entries in updates { trace.event("emisión · \(entries.map { "\($0.state)" })"); await recorder.record(entries) }
        }
        let entry = try await engine.send(outgoingPersist("tardío tras failed"))
        trace.event("send devuelto")
        // Evento 1: vence el tiempo límite del primer intento. Tras la gracia, el segundo falla.
        let armed = await eventually { timer.count >= 1 }
        #expect(armed, "El tiempo límite del primer intento se arma")
        timer.fire(0)
        // Evento 2: el intento vigente queda failed; solo entonces llega el recibo tardío del primero.
        let failedSeen = await eventually { await recorder.history[entry.id]?.contains(.failed(.notAllowed)) == true }
        trace.event("failed observado=\(failedSeen) · llamadas a store=\(repo.storeCalls.count)")
        gate.open()
        // Espera por condición (no un tiempo fijo): con muchas pruebas en paralelo el runner va lento.
        let applied = await eventually { await recorder.history[entry.id]?.last?.isSent == true }
        let metrics = await engine.metrics
        trace.event("aplicado=\(applied) · llamadas a store=\(repo.storeCalls.count) · métricas \(metrics)")
        #expect(applied)
        let history = await recorder.history[entry.id] ?? []
        trace.event("historial registrado · \(history)")
        #expect(history.contains(.failed(.notAllowed)))
        #expect(history.last?.isSent == true, "El recibo tardío se aplica aunque estuviera failed")
        #expect(neverLeavesSent(history))
        #expect(try await repo.base.page(in: cidPersist, after: nil, limit: 10).messages.count == 1)
        await trace.classify(engine: engine, repo: repo, recorder: recorder)
        watching.cancel()
    }

    @Test("Un error tardío de un intento anterior se descarta")
    func lateErrorDiscarded() async throws {
        let trace = I6Trace("error tardío descartado"); trace.startProbe(); defer { trace.finish() }
        let repo = ScriptedMessageRepository(trace: trace), outbox = InMemoryOutboxStore(), recorder = StateRecorder()
        let timer = ManualAttemptTimer(timeout: .milliseconds(100)), gate = Gate()
        // 1.º: no guarda y falla tarde (antes `.delayThenFail(700 ms, .notAllowed)`; ahora al abrir `gate`,
        // cuando el segundo ya ha tenido éxito). 2.º: guarda.
        repo.then(.hold(gate, failing: .notAllowed), .pass)
        let engine = MessageSyncEngine(me: alicePersist, outbox: I6Outbox(outbox, trace: trace), repository: repo, configuration: quickConfig(timeout: .milliseconds(100), grace: .milliseconds(50)),
                                       sleep: { try await timer.sleep($0) })
        let watching = Task {
            let updates = await engine.updates()
            trace.event("suscripción lista")
            for await entries in updates { trace.event("emisión · \(entries.map { "\($0.state)" })"); await recorder.record(entries) }
        }
        let entry = try await engine.send(outgoingPersist("error tardío"))
        trace.event("send devuelto")
        // Evento 1: vence el tiempo límite del primer intento. Tras la gracia, el segundo guarda.
        let armed = await eventually { timer.count >= 1 }
        #expect(armed, "El tiempo límite del primer intento se arma")
        timer.fire(0)
        // Evento 2: el mensaje ya está en sent; solo entonces llega el error tardío del primero.
        let sentSeen = await eventually { await recorder.history[entry.id]?.last?.isSent == true }
        trace.event("sent observado=\(sentSeen) · llamadas a store=\(repo.storeCalls.count)")
        gate.open()
        let discarded = await eventually { await engine.metrics.discardedLateErrors >= 1 }
        let metrics = await engine.metrics
        trace.event("descartado=\(discarded) · llamadas a store=\(repo.storeCalls.count) · métricas \(metrics)")
        #expect(discarded)
        let history = await recorder.history[entry.id] ?? []
        trace.event("historial registrado · \(history)")
        #expect(history.last?.isSent == true)
        #expect(!wasFailed(history))
        #expect(await engine.metrics.discardedLateErrors >= 1)
        await trace.classify(engine: engine, repo: repo, recorder: recorder)
        watching.cancel()
    }

    @Test("Un mensaje con otro remitente en el outbox nunca se envía")
    func foreignNeverSent() async throws {
        let repo = ScriptedMessageRepository(), outbox = InMemoryOutboxStore()
        let foreign = try await outbox.enqueue(outgoingPersist("de otra identidad", from: bobPersist))
        let engine = MessageSyncEngine(me: alicePersist, outbox: outbox, repository: repo, configuration: quickConfig())
        let mine = try await engine.send(outgoingPersist("mío"))
        // I-10 · antes, una pausa fija de 200 ms. Ahora se espera al evento: el mensaje propio en `sent`.
        let delivered = await eventually { await engine.entries().first { $0.id == mine.id }?.state.isSent == true }
        #expect(delivered, "El mensaje propio se envía")
        #expect(repo.storeCalls == [mine.id])
        #expect(await engine.metrics.ignoredForeign >= 1)
        #expect(await engine.entries().first { $0.id == foreign.id }?.isPending == true, "El mensaje ajeno sigue sin enviarse")
        #expect(try await repo.base.page(in: cidPersist, after: nil, limit: 10).messages.map(\.id) == [mine.id], "En el servidor solo el propio")
        await engine.stop()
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

// MARK: - Observación 2 de LF’AZ sobre C3: transacción viva más allá del margen de 60 s

/// I-6 · traza con marcas de tiempo para las tres pruebas afectadas (líneas «EVIDENCIA I-6 t=… ms ·
/// <prueba> · …») y latencia del planificador del proceso (una tarea duerme 100 ms en bucle y
/// registra el exceso). Solo mide: no cambia el motor, los dobles, los plazos ni las comprobaciones.
final class I6Trace: @unchecked Sendable {
    let test: String
    private let start = ContinuousClock.now
    private let lock = NSLock()
    private var overshoot: [Int] = []
    private var probe: Task<Void, Never>?

    init(_ test: String) { self.test = test }

    private static func ms(_ d: Duration) -> Int { Int(d.components.seconds) * 1000 + Int(d.components.attoseconds / 1_000_000_000_000_000) }
    var ms: Int { Self.ms(ContinuousClock.now - start) }
    func event(_ text: String) { print("EVIDENCIA I-6 t=\(ms) ms · \(test) · \(text)") }

    func startProbe() {
        probe = Task.detached(priority: .medium) { [self] in
            while !Task.isCancelled {
                let t0 = ContinuousClock.now
                try? await Task.sleep(for: .milliseconds(100))
                record(Self.ms(ContinuousClock.now - t0) - 100)
            }
        }
    }
    private func record(_ value: Int) { lock.lock(); overshoot.append(value); lock.unlock() }

    func finish() {
        probe?.cancel()
        lock.lock(); let sorted = overshoot.sorted(); lock.unlock()
        func p(_ q: Int) -> Int { sorted.isEmpty ? -1 : sorted[min(sorted.count - 1, sorted.count * q / 100)] }
        event("fin · planificador (exceso sobre 100 ms) muestras=\(sorted.count) p50=\(p(50)) p95=\(p(95)) máx=\(sorted.last ?? -1)")
    }
}

/// Espera activa a una condición (las transacciones «vivas» dependen de compuertas, no de tiempos).
private func eventually(_ timeout: Duration = .seconds(10), _ condition: () async -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return await condition()
}

/// Historial del registrador cuando ya ha recibido el estado vigente del outbox (las emisiones le
/// llegan de forma asíncrona; leerlo antes es una carrera de la prueba, no del motor: 5fd7e18).
private func settledHistory(_ id: MessageID, outbox: InMemoryOutboxStore, recorder: StateRecorder) async -> [OutgoingState] {
    let settled = await eventually {
        guard let current = await outbox.entries().first(where: { $0.id == id })?.state else { return false }
        return await recorder.history[id]?.last == current
    }
    #expect(settled, "El registrador recibe el estado vigente del outbox")
    return await recorder.history[id] ?? []
}

/// Límite 100 ms y margen 300 ms (a escala de los 20 s y 60 s reales).
private func overlapConfig() -> MessageSyncEngine.Configuration {
    quickConfig(timeout: .milliseconds(100), grace: .milliseconds(300))
}

@Suite("C3 · Observación 2: transacción viva tras el margen y nuevo intento con el mismo MessageID")
struct OverlapBeyondGraceTests {
    struct Run {
        /// I-6 · traza, registro de intentos en el outbox y clasificación final (solo medidas).
        let trace: I6Trace
        let repo: ScriptedMessageRepository
        let outbox = InMemoryOutboxStore()
        let recorder = StateRecorder()
        let engine: MessageSyncEngine
        let watching: Task<Void, Never>

        init(_ name: String) async {
            trace = I6Trace(name)
            trace.startProbe()
            repo = ScriptedMessageRepository(trace: trace)
            engine = MessageSyncEngine(me: alicePersist, outbox: I6Outbox(outbox, trace: trace), repository: repo, configuration: overlapConfig())
            let engine = engine, recorder = recorder
            let stream = await engine.updates()
            watching = Task { for await entries in stream { await recorder.record(entries) } }
        }

        func state(_ id: MessageID) async -> OutgoingState? { await outbox.entries().first { $0.id == id }?.state }
        func history(_ id: MessageID) async -> [OutgoingState] { await recorder.history[id] ?? [] }
        func serverIDs() async throws -> [MessageID] { try await repo.base.page(in: cidPersist, after: nil, limit: 50).messages.map(\.id) }
        /// Clasificación final y cierre de la traza (siempre, también si alguna comprobación falló).
        func finish() async {
            await trace.classify(engine: engine, repo: repo, recorder: recorder)
            trace.finish()
            watching.cancel()
        }
    }

    @Test("La vieja confirma después de que el nuevo intento ya confirmó → alreadyStored tardío, 1 documento, sigue sent; FIFO intacto")
    func oldCommitsAfterNewSucceeded() async throws {
        let run = await Run("vieja confirma tras éxito del nuevo"), gate = Gate()
        run.repo.then(.hold(gate), .pass)
        let first = try await run.engine.send(outgoingPersist("viva tras el margen"))
        let second = try await run.engine.send(outgoingPersist("posterior"))
        let reached419 = await eventually { let a = await run.state(first.id)?.isSent == true; let b = await run.state(second.id)?.isSent == true; return a && b }
        #expect(reached419)
        #expect(try await run.serverIDs() == [first.id, second.id], "El posterior no se adelantó al abandonado")
        gate.open()
        let reached422 = await eventually { await run.engine.metrics.lateReceipts == 1 }
        #expect(reached422)
        let metrics = await run.engine.metrics
        #expect(metrics.abandonedAttempts == 1)
        #expect(metrics.maxAliveTransactions == 2)
        #expect(metrics.alreadyStored == 1)
        #expect(run.repo.storeCalls == [first.id, first.id, second.id])
        #expect(try await run.serverIDs() == [first.id, second.id], "La confirmación tardía no duplica")
        let history = await run.history(first.id)
        let clean428 = !wasFailed(history) && neverLeavesSent(history)
        #expect(clean428, "\(history)")
        await run.finish()
    }

    @Test("La vieja falla tarde (definitivo) después del éxito del nuevo intento → se descarta; sigue sent")
    func oldFailsAfterNewSucceeded() async throws {
        let run = await Run("vieja falla tras éxito del nuevo"), gate = Gate()
        run.repo.then(.hold(gate, failing: .notAllowed), .pass)
        let entry = try await run.engine.send(outgoingPersist("error tardío tras éxito"))
        let reached437 = await eventually { await run.state(entry.id)?.isSent == true }
        #expect(reached437)
        gate.open()
        let reached439 = await eventually { await run.engine.metrics.discardedLateErrors == 1 }
        #expect(reached439)
        #expect(await run.state(entry.id)?.isSent == true)
        let history = await run.history(entry.id)
        let clean442 = !wasFailed(history) && neverLeavesSent(history)
        #expect(clean442, "\(history)")
        #expect(try await run.serverIDs() == [entry.id])
        await run.finish()
    }

    @Test("Dos transacciones vivas del mismo mensaje: confirma la vieja, después falla la nueva → sent, sin tercer intento, 1 documento")
    func oldCommitsWhileNewAlive() async throws {
        let run = await Run("vieja confirma con el nuevo vivo"), oldGate = Gate(), newGate = Gate()
        run.repo.then(.hold(oldGate), .hold(newGate, failing: .notAllowed))
        let entry = try await run.engine.send(outgoingPersist("dos vivas"))
        let reached452 = await eventually { run.repo.storeCalls.count == 2 }
        #expect(reached452, "El nuevo intento empezó con la vieja aún viva")
        #expect(await run.state(entry.id) == .pending)
        oldGate.open()
        let reached455 = await eventually { await run.state(entry.id)?.isSent == true }
        #expect(reached455, "El recibo de la vieja se aplica aunque haya otro intento")
        newGate.open()
        // El error de la nueva se descarta (si llega tarde) o se ignora como definitivo sobre un sent (si
        // llega a tiempo): en ningún caso cambia el estado.
        let reached457 = await eventually { let m = await run.engine.metrics; return m.discardedLateErrors + m.definitiveFailures >= 1 }
        #expect(reached457)
        try await Task.sleep(for: .milliseconds(600))
        #expect(run.repo.storeCalls == [entry.id, entry.id], "Con el mensaje ya sent no se lanza un tercer intento")
        #expect(await run.state(entry.id)?.isSent == true)
        let history = await run.history(entry.id)
        let clean462 = !wasFailed(history) && neverLeavesSent(history)
        #expect(clean462, "\(history)")
        #expect(await run.engine.metrics.maxAliveTransactions == 2)
        #expect(try await run.serverIDs() == [entry.id])
        await run.finish()
    }

    @Test("Error definitivo tardío de la vieja mientras el nuevo intento sigue vivo → se descarta; decide el nuevo")
    func oldFailsWhileNewAlive() async throws {
        let run = await Run("vieja falla con el nuevo vivo"), oldGate = Gate(), newGate = Gate()
        run.repo.then(.hold(oldGate, failing: .notAllowed), .hold(newGate))
        let entry = try await run.engine.send(outgoingPersist("decide el vigente"))
        let reached473 = await eventually { run.repo.storeCalls.count == 2 }
        #expect(reached473)
        oldGate.open()
        let reached475 = await eventually { await run.engine.metrics.discardedLateErrors == 1 }
        #expect(reached475)
        #expect(await run.state(entry.id) == .pending, "El error de un intento anterior no lo marca failed")
        newGate.open()
        let reached478 = await eventually { await run.state(entry.id)?.isSent == true }
        #expect(reached478)
        let history = await run.history(entry.id)
        let clean480 = !wasFailed(history) && neverLeavesSent(history)
        #expect(clean480, "\(history)")
        #expect(try await run.serverIDs() == [entry.id])
        await run.finish()
    }

    @Test("La vieja confirma después de que el nuevo intento fallara definitivamente → failed pasa a sent (sin pérdida)")
    func oldCommitsAfterNewFailed() async throws {
        let run = await Run("vieja confirma tras failed del nuevo"), gate = Gate()
        run.repo.then(.hold(gate), .fail(.notAllowed))
        let entry = try await run.engine.send(outgoingPersist("rescatado por la vieja"))
        let reached490 = await eventually { await run.state(entry.id) == .failed(.notAllowed) }
        #expect(reached490)
        gate.open()
        let reached492 = await eventually { await run.state(entry.id)?.isSent == true }
        #expect(reached492)
        let history = await run.history(entry.id)
        #expect(neverLeavesSent(history), "\(history)")
        #expect(try await run.serverIDs() == [entry.id])
        await run.finish()
    }

    @Test("Mensajes posteriores: ninguno se adelanta mientras se espera el margen; después salen en orden y una vez")
    func laterMessagesKeepOrder() async throws {
        let run = await Run("posteriores en orden"), gate = Gate()
        run.repo.then(.hold(gate))
        var ids: [MessageID] = []
        for i in 0..<5 { ids.append(try await run.engine.send(outgoingPersist("orden \(i)", at: Double(i))).id) }
        try await Task.sleep(for: .milliseconds(250)) // dentro del margen
        #expect(run.repo.storeCalls == [ids[0]], "Nada se adelanta durante el margen")
        #expect(await run.engine.waitUntilIdle(timeout: .seconds(10)))
        #expect(try await run.serverIDs() == ids)
        gate.open()
        let reached510 = await eventually { await run.engine.metrics.lateReceipts == 1 }
        #expect(reached510)
        #expect(try await run.serverIDs() == ids, "Sin duplicados ni pérdidas")
        for id in ids {
            let history = await run.history(id)
            let clean514 = !wasFailed(history) && neverLeavesSent(history)
            #expect(clean514)
        }
        await run.finish()
    }
}

// MARK: I-9 · Instrumentación de `relaunchWithPending` (solo medidas)

/// I-9 · Registro de las llamadas a `store` de cada motor. Solo guarda índices, la etiqueta del motor,
/// identificadores sintéticos (ULID de la prueba) y tiempos: ni cuerpos de mensaje, ni credenciales, ni tokens.
final class I9StoreLog: Sendable {
    private struct Entry: Sendable {
        let index: Int
        let engine: String
        let id: MessageID
        let startMs: Int
        var endMs: Int?
        var outcome: String?
    }

    private let clock = ContinuousClock()
    private let start: ContinuousClock.Instant
    private let entries = Mutex<[Entry]>([])
    private let marks = Mutex<[String]>([])

    init() { start = clock.now }

    private var elapsedMs: Int {
        let d = clock.now - start
        return Int(d.components.seconds) * 1000 + Int(d.components.attoseconds / 1_000_000_000_000_000)
    }

    func begin(_ engine: String, _ id: MessageID) -> Int {
        let t = elapsedMs
        return entries.withLock { list in
            let position = list.count
            list.append(Entry(index: position + 1, engine: engine, id: id, startMs: t))
            return position
        }
    }

    func finish(_ position: Int, _ outcome: String) {
        let t = elapsedMs
        entries.withLock { list in
            list[position].endMs = t
            list[position].outcome = outcome
        }
    }

    func mark(_ text: String) {
        let t = elapsedMs
        marks.withLock { $0.append("t=\(t) ms · \(text)") }
    }

    /// Detalle para cuando la comprobación falla: orden, cantidad, identificadores y motor de cada llamada.
    func report(expected: [MessageID], server: [MessageID], storeCalls: [MessageID]) -> String {
        let list = entries.withLock { $0 }
        let p = "EVIDENCIA I-9 · DETALLE ·"
        var lines = ["\(p) la comprobación falló · esperadas=\(expected.count) · servidor=\(server.count) (igual a las esperadas: \(server == expected)) · llamadas a store=\(storeCalls.count)"]
        let byEngine = Dictionary(grouping: list, by: \.engine).map { "\($0.key)=\($0.value.count)" }.sorted().joined(separator: " ")
        lines.append("\(p) llamadas por motor: \(byEngine)")
        lines.append("\(p) registro del envoltorio coincide con el del doble: \(list.map(\.id) == storeCalls)")
        for mark in marks.withLock({ $0 }) { lines.append("\(p) hito · \(mark)") }
        for e in list {
            let position = expected.firstIndex(of: e.id).map { "\($0 + 1)" } ?? "no esperado"
            lines.append("\(p) #\(e.index) · motor=\(e.engine) · id=\(e.id.rawValue) · posición esperada=\(position) · inicio=\(e.startMs) ms · fin=\(e.endMs.map { "\($0) ms" } ?? "sin terminar") · resultado=\(e.outcome ?? "sin resultado")")
        }
        let repeated = Dictionary(grouping: storeCalls.indices, by: { storeCalls[$0] }).filter { $0.value.count > 1 }
        for (id, indices) in repeated.sorted(by: { $0.value[0] < $1.value[0] }) {
            lines.append("\(p) repetido · id=\(id.rawValue) · llamadas #\(indices.map { "\($0 + 1)" }.joined(separator: ", #"))")
        }
        let missing = expected.filter { !storeCalls.contains($0) }
        let extra = storeCalls.filter { !expected.contains($0) }
        if !missing.isEmpty { lines.append("\(p) sin llamada: \(missing.map(\.rawValue).joined(separator: ", "))") }
        if !extra.isEmpty { lines.append("\(p) no esperadas: \(extra.map(\.rawValue).joined(separator: ", "))") }
        if let first = zip(storeCalls, expected).enumerated().first(where: { $0.element.0 != $0.element.1 })?.offset {
            lines.append("\(p) primera diferencia de orden en la llamada #\(first + 1)")
        }
        return lines.joined(separator: "\n")
    }
}

/// I-9 · Envoltorio de pruebas: etiqueta cada `store` con el motor que lo hace y lo reenvía al mismo
/// doble. Mismas respuestas y mismo orden: no cambia el comportamiento del motor ni del doble.
final class I9TaggedRepository: MessageRepository {
    private let inner: ScriptedMessageRepository
    private let engine: String
    private let log: I9StoreLog

    init(_ inner: ScriptedMessageRepository, engine: String, log: I9StoreLog) {
        self.inner = inner
        self.engine = engine
        self.log = log
    }

    func store(_ message: OutgoingMessage) async throws(MessagingError) -> StoreReceipt {
        let position = log.begin(engine, message.id)
        do throws(MessagingError) {
            let receipt = try await inner.store(message)
            log.finish(position, "\(receipt.outcome)")
            return receipt
        } catch {
            log.finish(position, "error · \(error)")
            throw error
        }
    }

    func page(in id: ConversationID, after: MessageCursor?, limit: Int) async throws(MessagingError) -> MessagePage {
        try await inner.page(in: id, after: after, limit: limit)
    }
    func page(in id: ConversationID, before: MessageCursor?, limit: Int) async throws(MessagingError) -> MessagePage {
        try await inner.page(in: id, before: before, limit: limit)
    }
    func live(in id: ConversationID, after: MessageCursor?) -> MessagingStream<[ServerMessage]> { inner.live(in: id, after: after) }
}

// MARK: - I-6 · Instrumentación de las pruebas afectadas (solo medidas; el motor no cambia)

extension I6Trace {
    /// Etiqueta corta de un mensaje: los 4 últimos caracteres de su ULID sintético de prueba.
    static func tag(_ id: MessageID) -> String { "m…\(id.rawValue.suffix(4))" }

    static func short(_ state: OutgoingState) -> String {
        switch state {
        case .pending: "pending"
        case .sent(let receipt): "sent(\(receipt.outcome))"
        case .failed(let error): "failed(\(error))"
        }
    }

    /// Clasificación final, separando las tres cosas que I-6 podría ser:
    /// - intento adicional: más de una llamada a `store` con el mismo MessageID;
    /// - documento duplicado: más de un documento con el mismo MessageID en el servidor (el doble guarda
    ///   por MessageID, como la transacción de Firestore, que devuelve `alreadyStored`);
    /// - transición incorrecta: un mensaje que sale de `sent`, o un error de un intento que no es el
    ///   vigente que cambia el estado (las líneas «outbox · … sin efecto/con efecto» lo muestran).
    func classify(engine: MessageSyncEngine, repo: ScriptedMessageRepository, recorder: StateRecorder) async {
        let calls = repo.storeCalls
        var perCall: [String: Int] = [:]
        for id in calls { perCall[id.rawValue, default: 0] += 1 }
        let server = (try? await repo.base.page(in: cidPersist, after: nil, limit: 500).messages.map(\.id)) ?? []
        var perServer: [String: Int] = [:]
        for id in server { perServer[id.rawValue, default: 0] += 1 }
        let histories = await recorder.history
        let metrics = await engine.metrics
        for id in Set(calls).union(histories.keys).sorted() {
            let raw = id.rawValue
            let states = (histories[id] ?? []).map(Self.short)
            event("clasificación · \(Self.tag(id)) · llamadas a store=\(perCall[raw] ?? 0) · documentos en el servidor=\(perServer[raw] ?? 0) · transiciones=\(states)")
        }
        let extra = perCall.values.contains { $0 > 1 }
        let duplicate = perServer.values.contains { $0 > 1 }
        let leavesSent = histories.values.contains { !neverLeavesSent($0) }
        event("clasificación · intento adicional=\(extra ? "sí" : "no") · documento duplicado=\(duplicate ? "sí" : "no") · sale de sent=\(leavesSent ? "sí" : "no") · métricas \(metrics)")
    }
}

/// I-6 · Outbox que registra cada operación del motor con el número de intento, el estado antes y
/// después y si tuvo efecto. Reenvía todo al outbox real. Solo mide (añade dos lecturas por operación).
final class I6Outbox: OutboxStore {
    private let inner: any OutboxStore
    private let trace: I6Trace

    init(_ inner: any OutboxStore, trace: I6Trace) {
        self.inner = inner
        self.trace = trace
    }

    private func state(_ id: MessageID) async -> String {
        guard let entry = await inner.entries().first(where: { $0.id == id }) else { return "—" }
        return "\(I6Trace.short(entry.state)) vigente=\(entry.attemptID)"
    }

    private func log(_ id: MessageID, _ what: String, before: String, after: String) {
        trace.event("outbox · \(I6Trace.tag(id)) · \(what) · \(before) → \(after) · \(before == after ? "sin efecto" : "con efecto")")
    }

    func enqueue(_ message: OutgoingMessage) async throws(LocalStoreError) -> OutboxEntry { try await inner.enqueue(message) }
    func entries() async -> [OutboxEntry] { await inner.entries() }

    func beginAttempt(_ id: MessageID) async throws(LocalStoreError) -> UInt64 {
        let attempt = try await inner.beginAttempt(id)
        trace.event("outbox · \(I6Trace.tag(id)) · intento \(attempt) iniciado")
        return attempt
    }

    func markSent(_ id: MessageID, receipt: StoreReceipt) async throws(LocalStoreError) {
        let before = await state(id)
        try await inner.markSent(id, receipt: receipt)
        let after = await state(id)
        log(id, "recibo \(receipt.outcome)", before: before, after: after)
    }

    func recordRetryable(_ id: MessageID, _ error: MessagingError, attempt: UInt64) async throws(LocalStoreError) {
        let before = await state(id)
        try await inner.recordRetryable(id, error, attempt: attempt)
        let after = await state(id)
        log(id, "reintentable \(error) del intento \(attempt)", before: before, after: after)
    }

    func markFailed(_ id: MessageID, _ error: MessagingError, attempt: UInt64) async throws(LocalStoreError) {
        let before = await state(id)
        try await inner.markFailed(id, error, attempt: attempt)
        let after = await state(id)
        log(id, "definitivo \(error) del intento \(attempt)", before: before, after: after)
    }

    func retry(_ id: MessageID, newID: MessageID?) async throws(LocalStoreError) { try await inner.retry(id, newID: newID) }
    func removeConfirmed(_ ids: Set<MessageID>) async throws(LocalStoreError) { try await inner.removeConfirmed(ids) }
    func issues() async -> [LocalStoreIssue] { await inner.issues() }
}

// MARK: - I-6 · Escenarios deterministas (compuertas y tiempo límite controlado por la prueba)

/// Tiempo límite de cada intento controlado por la prueba: el temporizador del intento k (en orden de
/// inicio) solo vence cuando la prueba llama a `fire(k)`. Las demás esperas del motor que pasan por
/// `sleep` (reintento, sin red) vuelven de inmediato. Así, el orden «tiempo agotado / resultado» lo
/// decide la prueba y no el planificador.
final class ManualAttemptTimer: Sendable {
    let timeout: Duration
    private let armed = Mutex<[AsyncStream<Void>.Continuation]>([])

    init(timeout: Duration) { self.timeout = timeout }

    /// Temporizadores armados hasta ahora (uno por intento iniciado).
    var count: Int { armed.withLock { $0.count } }

    func fire(_ index: Int) {
        let continuation: AsyncStream<Void>.Continuation? = armed.withLock { index < $0.count ? $0[index] : nil }
        continuation?.yield()
        continuation?.finish()
    }

    func sleep(_ duration: Duration) async throws {
        guard duration == timeout else {
            await Task.yield()
            try Task.checkCancellation()
            return
        }
        let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        armed.withLock { $0.append(continuation) }
        for await _ in stream { return }
        throw CancellationError() // cancelado: el resultado llegó antes
    }
}

/// Versiones deterministas de las pruebas afectadas por I-6 (C3 y Observación 2). Mismos escenarios y
/// mismas comprobaciones que las originales, que se conservan sin cambios; aquí el orden de los
/// eventos lo fijan compuertas y el temporizador manual. El margen de gracia es 60 s cuando el
/// escenario exige esperar a la transacción viva y 0 cuando exige abandonarla: en ambos casos el
/// resultado no depende del reloj real.
@Suite("I-6 · Escenarios deterministas del motor (compuertas y tiempo límite controlado)")
struct MessageSyncEngineDeterministicTests {
    struct DRun {
        let trace: I6Trace
        let repo: ScriptedMessageRepository
        let outbox = InMemoryOutboxStore()
        let recorder = StateRecorder()
        let timer = ManualAttemptTimer(timeout: .milliseconds(100))
        let engine: MessageSyncEngine
        let watching: Task<Void, Never>

        init(_ name: String, grace: Duration) async {
            trace = I6Trace("determinista · \(name)")
            trace.startProbe()
            repo = ScriptedMessageRepository(trace: trace)
            let timer = timer
            engine = MessageSyncEngine(me: alicePersist, outbox: I6Outbox(outbox, trace: trace), repository: repo,
                                       configuration: quickConfig(timeout: .milliseconds(100), grace: grace),
                                       sleep: { try await timer.sleep($0) })
            let engine = engine, recorder = recorder
            let stream = await engine.updates()
            watching = Task { for await entries in stream { await recorder.record(entries) } }
        }

        func state(_ id: MessageID) async -> OutgoingState? { await outbox.entries().first { $0.id == id }?.state }
        func history(_ id: MessageID) async -> [OutgoingState] { await recorder.history[id] ?? [] }
        func serverIDs() async throws -> [MessageID] { try await repo.base.page(in: cidPersist, after: nil, limit: 50).messages.map(\.id) }
        /// Historial del registrador una vez que ha recibido el estado vigente del outbox. Las emisiones
        /// llegan al registrador de forma asíncrona: leerlo justo después de observar el outbox es una
        /// carrera de la prueba, no del motor (fallo de 977 en la ejecución 48914617646).
        func settledHistory(_ id: MessageID) async -> [OutgoingState] {
            let settled = await eventually {
                guard let current = await state(id) else { return false }
                return await history(id).last == current
            }
            #expect(settled, "El registrador recibe el estado vigente del outbox")
            return await history(id)
        }


        /// Vence el tiempo límite del intento `index` (0 = el primero) en cuanto está armado.
        func timeOut(_ index: Int) async -> Bool {
            let armed = await eventually { timer.count > index }
            if armed { timer.fire(index) }
            return armed
        }

        func finish() async {
            await trace.classify(engine: engine, repo: repo, recorder: recorder)
            trace.finish()
            watching.cancel()
        }
    }

    @Test("Determinista · tiempo agotado con la transacción viva: se espera, no se lanza otra; el recibo tardío se aplica")
    func lateReceiptAfterTimeout() async throws {
        let run = await DRun("recibo tardío tras tiempo agotado", grace: .seconds(60)), gate = Gate()
        run.repo.then(.hold(gate))
        let first = try await run.engine.send(outgoingPersist("tarde"))
        let second = try await run.engine.send(outgoingPersist("después"))
        let fired = await run.timeOut(0)
        #expect(fired)
        let waiting = await eventually { await run.engine.metrics.overlapWaits >= 1 }
        #expect(waiting, "El bucle espera a la transacción viva")
        #expect(run.repo.storeCalls == [first.id], "Ni otro intento ni el posterior mientras la transacción sigue viva")
        gate.open()
        #expect(await run.engine.waitUntilIdle(timeout: .seconds(10)))
        let metrics = await run.engine.metrics
        #expect(metrics.timeouts == 1 && metrics.lateReceipts == 1 && metrics.overlapWaits >= 1 && metrics.abandonedAttempts == 0)
        #expect(run.repo.storeCalls == [first.id, second.id], "Una sola transacción del primero; el segundo no se adelantó")
        let history = await run.settledHistory(first.id)
        #expect(!wasFailed(history))
        #expect(neverLeavesSent(history))
        #expect(try await run.serverIDs() == [first.id, second.id])
        await run.finish()
    }

    @Test("Determinista · recibo tardío después de un failed del intento vigente → pasa a sent; nada lo saca de sent")
    func lateReceiptAfterFailed() async throws {
        let run = await DRun("recibo tardío tras failed", grace: .zero), gate = Gate()
        run.repo.then(.hold(gate), .fail(.notAllowed))
        let entry = try await run.engine.send(outgoingPersist("tardío tras failed"))
        let fired = await run.timeOut(0)
        #expect(fired)
        let failed = await eventually { await run.state(entry.id) == .failed(.notAllowed) }
        #expect(failed, "El nuevo intento falla de forma definitiva")
        #expect(run.repo.storeCalls == [entry.id, entry.id])
        gate.open()
        let applied = await eventually { await run.state(entry.id)?.isSent == true }
        #expect(applied, "El recibo tardío se aplica aunque estuviera failed")
        let history = await run.settledHistory(entry.id)
        #expect(history.contains(.failed(.notAllowed)))
        #expect(history.last?.isSent == true)
        #expect(neverLeavesSent(history))
        let metrics = await run.engine.metrics
        #expect(metrics.abandonedAttempts == 1 && metrics.lateReceipts == 1)
        #expect(try await run.serverIDs() == [entry.id])
        await run.finish()
    }

    @Test("Determinista · un error tardío de un intento anterior se descarta")
    func lateErrorDiscarded() async throws {
        let run = await DRun("error tardío descartado", grace: .zero), gate = Gate()
        run.repo.then(.hold(gate, failing: .notAllowed), .pass)
        let entry = try await run.engine.send(outgoingPersist("error tardío"))
        let fired = await run.timeOut(0)
        #expect(fired)
        let sent = await eventually { await run.state(entry.id)?.isSent == true }
        #expect(sent)
        gate.open()
        let discarded = await eventually { await run.engine.metrics.discardedLateErrors >= 1 }
        #expect(discarded)
        let history = await run.settledHistory(entry.id)
        #expect(history.last?.isSent == true)
        #expect(!wasFailed(history))
        #expect(run.repo.storeCalls == [entry.id, entry.id])
        #expect(try await run.serverIDs() == [entry.id])
        await run.finish()
    }

    @Test("Determinista · la vieja confirma después de que el nuevo intento ya confirmó → alreadyStored tardío, 1 documento, FIFO intacto")
    func oldCommitsAfterNewSucceeded() async throws {
        let run = await DRun("vieja confirma tras éxito del nuevo", grace: .zero), gate = Gate()
        run.repo.then(.hold(gate), .pass)
        let first = try await run.engine.send(outgoingPersist("viva tras el margen"))
        let second = try await run.engine.send(outgoingPersist("posterior"))
        let fired = await run.timeOut(0)
        #expect(fired)
        let both = await eventually { let a = await run.state(first.id)?.isSent == true; let b = await run.state(second.id)?.isSent == true; return a && b }
        #expect(both)
        #expect(try await run.serverIDs() == [first.id, second.id], "El posterior no se adelantó al abandonado")
        gate.open()
        let late = await eventually { await run.engine.metrics.lateReceipts == 1 }
        #expect(late)
        let metrics = await run.engine.metrics
        #expect(metrics.abandonedAttempts == 1)
        #expect(metrics.maxAliveTransactions == 2)
        #expect(metrics.alreadyStored == 1)
        #expect(run.repo.storeCalls == [first.id, first.id, second.id])
        #expect(try await run.serverIDs() == [first.id, second.id], "La confirmación tardía no duplica")
        let history = await run.settledHistory(first.id)
        let clean = !wasFailed(history) && neverLeavesSent(history)
        #expect(clean, "\(history)")
        await run.finish()
    }

    @Test("Determinista · la vieja falla tarde (definitivo) después del éxito del nuevo intento → se descarta; sigue sent")
    func oldFailsAfterNewSucceeded() async throws {
        let run = await DRun("vieja falla tras éxito del nuevo", grace: .zero), gate = Gate()
        run.repo.then(.hold(gate, failing: .notAllowed), .pass)
        let entry = try await run.engine.send(outgoingPersist("error tardío tras éxito"))
        let fired = await run.timeOut(0)
        #expect(fired)
        let sent = await eventually { await run.state(entry.id)?.isSent == true }
        #expect(sent)
        gate.open()
        let discarded = await eventually { await run.engine.metrics.discardedLateErrors == 1 }
        #expect(discarded)
        #expect(await run.state(entry.id)?.isSent == true)
        let history = await run.settledHistory(entry.id)
        let clean = !wasFailed(history) && neverLeavesSent(history)
        #expect(clean, "\(history)")
        #expect(try await run.serverIDs() == [entry.id])
        await run.finish()
    }

    @Test("Determinista · dos transacciones vivas del mismo mensaje: confirma la vieja, después falla la nueva → sent, sin tercer intento")
    func oldCommitsWhileNewAlive() async throws {
        let run = await DRun("vieja confirma con el nuevo vivo", grace: .zero), oldGate = Gate(), newGate = Gate()
        run.repo.then(.hold(oldGate), .hold(newGate, failing: .notAllowed))
        let entry = try await run.engine.send(outgoingPersist("dos vivas"))
        let fired = await run.timeOut(0)
        #expect(fired)
        let two = await eventually { run.repo.storeCalls.count == 2 }
        #expect(two, "El nuevo intento empezó con la vieja aún viva")
        #expect(await run.state(entry.id) == .pending)
        oldGate.open()
        let sent = await eventually { await run.state(entry.id)?.isSent == true }
        #expect(sent, "El recibo de la vieja se aplica aunque haya otro intento")
        newGate.open()
        let handled = await eventually { let m = await run.engine.metrics; return m.discardedLateErrors + m.definitiveFailures >= 1 }
        #expect(handled)
        #expect(await run.engine.waitUntilIdle(timeout: .seconds(10)))
        #expect(run.repo.storeCalls == [entry.id, entry.id], "Con el mensaje ya sent no se lanza un tercer intento")
        #expect(await run.state(entry.id)?.isSent == true)
        let history = await run.settledHistory(entry.id)
        let clean = !wasFailed(history) && neverLeavesSent(history)
        #expect(clean, "\(history)")
        #expect(await run.engine.metrics.maxAliveTransactions == 2)
        #expect(try await run.serverIDs() == [entry.id])
        await run.finish()
    }

    @Test("Determinista · error definitivo tardío de la vieja mientras el nuevo intento sigue vivo → se descarta; decide el nuevo")
    func oldFailsWhileNewAlive() async throws {
        let run = await DRun("vieja falla con el nuevo vivo", grace: .zero), oldGate = Gate(), newGate = Gate()
        run.repo.then(.hold(oldGate, failing: .notAllowed), .hold(newGate))
        let entry = try await run.engine.send(outgoingPersist("decide el vigente"))
        let fired = await run.timeOut(0)
        #expect(fired)
        let two = await eventually { run.repo.storeCalls.count == 2 }
        #expect(two)
        oldGate.open()
        let discarded = await eventually { await run.engine.metrics.discardedLateErrors == 1 }
        #expect(discarded)
        #expect(await run.state(entry.id) == .pending, "El error de un intento anterior no lo marca failed")
        newGate.open()
        let sent = await eventually { await run.state(entry.id)?.isSent == true }
        #expect(sent)
        let history = await run.settledHistory(entry.id)
        let clean = !wasFailed(history) && neverLeavesSent(history)
        #expect(clean, "\(history)")
        #expect(try await run.serverIDs() == [entry.id])
        await run.finish()
    }
}

// MARK: - I-9 · Relanzamiento determinista (I3-COMPARATIVE §21.3, autorizado por LF’AZ)

/// D1–D3: relanzamiento con mensajes pendientes en un `FileOutboxStore` real, con el tiempo límite
/// controlado por la prueba (`ManualAttemptTimer`) y compuertas. Comprueban orden, integridad,
/// entrega y deduplicación. `relaunchWithPending` se conserva sin cambios como cobertura con el reloj
/// real. El motor no cambia.
@Suite("I-9 · Relanzamiento determinista con mensajes pendientes")
struct RelaunchDeterministicTests {
    /// Estado en disco y en el servidor tras el relanzamiento.
    struct Relaunch {
        let name: String
        let dir: URL
        let repo = ScriptedMessageRepository()
        let log = I9StoreLog()
        var ids: [MessageID] = []
        var texts: [String] = []

        init(_ name: String) throws {
            self.name = name
            dir = try LocalMessagingStorage.directory(for: alicePersist, root: temporaryRoot())
        }

        func engine(_ label: String, timer: ManualAttemptTimer?, online: NetworkFlag, grace: Duration = .seconds(2)) -> MessageSyncEngine {
            let outbox = FileOutboxStore(me: alicePersist, identityDirectory: dir)
            let repository = I9TaggedRepository(repo, engine: label, log: log)
            guard let timer else {
                return MessageSyncEngine(me: alicePersist, outbox: outbox, repository: repository, isOnline: { online.isOnline }, configuration: quickConfig(timeout: .milliseconds(100), grace: grace))
            }
            return MessageSyncEngine(me: alicePersist, outbox: outbox, repository: repository, isOnline: { online.isOnline },
                                     configuration: quickConfig(timeout: timer.timeout, grace: grace), sleep: { try await timer.sleep($0) })
        }

        mutating func sendAll(_ engine: MessageSyncEngine, count: Int = 20) async throws {
            for i in 0..<count {
                let text = "\(name) · pendiente \(i)"
                ids.append(try await engine.send(outgoingPersist(text, at: Double(i))).id)
                texts.append(text)
            }
        }

        func server() async throws -> [ServerMessage] { try await repo.base.page(in: cidPersist, after: nil, limit: 100).messages }

        /// Lo que queda en disco, leído por un outbox nuevo (como un tercer arranque).
        func disk() async -> [OutboxEntry] { await FileOutboxStore(me: alicePersist, identityDirectory: dir).entries() }

        func evidence(_ text: String) { print("EVIDENCIA I-9 \(name) · \(text)") }

        /// Detalle de las llamadas solo si una comprobación de llamadas falla.
        func detailIfNeeded(expectedCalls: [MessageID], server: [MessageID]) {
            if repo.storeCalls != expectedCalls || server != ids {
                print(log.report(expected: ids, server: server, storeCalls: repo.storeCalls))
            }
        }
    }

    static func receipt(_ state: OutgoingState?) -> StoreReceipt.Outcome? {
        if case .sent(let receipt)? = state { receipt.outcome } else { nil }
    }

    /// Registro de transiciones del motor «después».
    static func watch(_ engine: MessageSyncEngine, into recorder: StateRecorder) async -> Task<Void, Never> {
        let stream = await engine.updates()
        return Task { for await entries in stream { await recorder.record(entries) } }
    }

    @Test("D1 · Relanzamiento con 20 pendientes y ningún tiempo límite vencido: exactamente esos, en orden, íntegros y una vez")
    func d1NoTimeout() async throws {
        var r = try Relaunch("D1")
        let network = NetworkFlag(false)
        let before = r.engine("antes", timer: nil, online: network)
        try await r.sendAll(before)
        await before.stop()
        r.log.mark("motor «antes» detenido")

        let timer = ManualAttemptTimer(timeout: .milliseconds(100)), recorder = StateRecorder()
        let after = r.engine("después", timer: timer, online: network)
        let watching = await Self.watch(after, into: recorder)
        #expect(await after.entries().map(\.id) == r.ids)
        network.set(true)
        await after.flush()
        let idle = await after.waitUntilIdle(timeout: .seconds(20))
        #expect(idle)

        let server = try await r.server()
        let metrics = await after.metrics
        r.evidence("llamadas a store=\(r.repo.storeCalls.count) · servidor=\(server.count) · esperadas=\(r.ids.count) · temporizadores armados=\(timer.count) (ninguno vencido) · métricas \(metrics)")
        r.detailIfNeeded(expectedCalls: r.ids, server: server.map(\.id))
        #expect(r.repo.storeCalls == r.ids, "Una llamada por mensaje, en orden")
        #expect(server.map(\.id) == r.ids, "Servidor: exactamente esos, en orden")
        #expect(server.map(\.body) == r.texts, "Cuerpos idénticos")
        #expect(metrics.timeouts == 0 && metrics.attempts == r.ids.count)
        let entries = await after.entries()
        #expect(entries.map(\.id) == r.ids && entries.allSatisfy { Self.receipt($0.state) == .stored })
        let disk = await r.disk()
        #expect(disk.map(\.id) == r.ids && disk.allSatisfy(\.state.isSent), "En disco, los 20 en sent")
        let settled = await eventually { let h = await recorder.history; return h.count == r.ids.count && h.values.allSatisfy { $0.last?.isSent == true } }
        #expect(settled)
        #expect(await recorder.history.values.allSatisfy(neverLeavesSent))
        await after.stop()
        watching.cancel()
    }

    @Test("D2 · Relanzamiento con un store vivo del motor anterior: orden intacto, un documento por mensaje; el resultado tardío del motor detenido no cambia el estado del nuevo")
    func d2LiveStoreFromStoppedEngine() async throws {
        var r = try Relaunch("D2")
        let network = NetworkFlag(true), gate = Gate()
        r.repo.then(.hold(gate)) // 1.er store (del motor «antes»): vivo hasta abrir la compuerta
        let beforeTimer = ManualAttemptTimer(timeout: .milliseconds(100)) // nunca vence
        let before = r.engine("antes", timer: beforeTimer, online: network)
        try await r.sendAll(before)
        let held = await eventually { r.repo.storeCalls.count == 1 }
        #expect(held, "El motor «antes» tiene un store vivo")
        #expect(r.repo.storeCalls == [r.ids[0]])
        await before.stop()
        r.log.mark("motor «antes» detenido con un store vivo")

        let timer = ManualAttemptTimer(timeout: .milliseconds(100)), recorder = StateRecorder()
        let after = r.engine("después", timer: timer, online: network)
        let watching = await Self.watch(after, into: recorder)
        #expect(await after.entries().map(\.id) == r.ids)
        await after.flush()
        let idle = await after.waitUntilIdle(timeout: .seconds(20))
        #expect(idle)
        let afterBeforeLate = await after.entries()

        gate.open()
        r.log.mark("compuerta abierta: termina el store del motor detenido")
        let late = await eventually { await before.metrics.receipts == 1 }
        #expect(late, "El store del motor detenido termina")

        let server = try await r.server()
        let expectedCalls = [r.ids[0]] + r.ids
        let metrics = await after.metrics, beforeMetrics = await before.metrics
        r.evidence("llamadas a store=\(r.repo.storeCalls.count) · servidor=\(server.count) · esperadas=\(r.ids.count) · métricas «después» \(metrics) · «antes» \(beforeMetrics)")
        r.detailIfNeeded(expectedCalls: expectedCalls, server: server.map(\.id))
        #expect(r.repo.storeCalls == expectedCalls, "Un intento adicional por diseño: el del motor detenido")
        #expect(server.map(\.id) == r.ids, "Servidor: un documento por MessageID, en orden")
        #expect(server.map(\.body) == r.texts, "Cuerpos idénticos")
        #expect(beforeMetrics.alreadyStored == 1, "El store tardío del motor detenido se deduplica")
        #expect(metrics.timeouts == 0 && metrics.alreadyStored == 0 && metrics.attempts == r.ids.count)
        let entries = await after.entries()
        #expect(entries == afterBeforeLate, "El resultado tardío del motor detenido no cambia el estado del nuevo")
        #expect(entries.allSatisfy { Self.receipt($0.state) == .stored })
        let disk = await r.disk()
        #expect(disk.map(\.id) == r.ids && disk.allSatisfy(\.state.isSent), "En disco, los 20 en sent")
        let settled = await eventually { let h = await recorder.history; return h.count == r.ids.count && h.values.allSatisfy { $0.last?.isSent == true } }
        #expect(settled)
        #expect(await recorder.history.values.allSatisfy(neverLeavesSent))
        await after.stop()
        watching.cancel()
    }

    @Test("D3 · Tiempo límite vencido durante el envío tras el relanzamiento: el reintento con el mismo MessageID es alreadyStored; exactamente una llamada de más; orden y entrega intactos")
    func d3TimeoutAfterRelaunch() async throws {
        var r = try Relaunch("D3")
        let network = NetworkFlag(false), gate = Gate()
        let before = r.engine("antes", timer: nil, online: network)
        try await r.sendAll(before)
        await before.stop()
        r.log.mark("motor «antes» detenido")

        // 1.er store del motor «después»: guarda y su respuesta queda retenida; el tiempo límite vence
        // antes y, con margen 0, el intento se abandona y se reintenta con el mismo MessageID.
        r.repo.then(.storeThenHold(gate))
        let timer = ManualAttemptTimer(timeout: .milliseconds(100)), recorder = StateRecorder()
        let after = r.engine("después", timer: timer, online: network, grace: .zero)
        let watching = await Self.watch(after, into: recorder)
        #expect(await after.entries().map(\.id) == r.ids)
        network.set(true)
        await after.flush()
        let armed = await eventually { timer.count >= 1 }
        #expect(armed, "El tiempo límite del primer intento se arma")
        timer.fire(0)
        r.log.mark("tiempo límite del primer intento vencido")
        let idle = await after.waitUntilIdle(timeout: .seconds(20))
        #expect(idle)
        gate.open()
        r.log.mark("compuerta abierta: llega el recibo tardío del intento abandonado")
        let late = await eventually { await after.metrics.lateReceipts == 1 }
        #expect(late, "El recibo tardío del intento abandonado se recibe")

        let server = try await r.server()
        let expectedCalls = [r.ids[0]] + r.ids
        let metrics = await after.metrics
        r.evidence("llamadas a store=\(r.repo.storeCalls.count) · servidor=\(server.count) · esperadas=\(r.ids.count) · métricas \(metrics)")
        r.detailIfNeeded(expectedCalls: expectedCalls, server: server.map(\.id))
        #expect(r.repo.storeCalls == expectedCalls, "Exactamente una llamada de más, la del MessageID afectado")
        #expect(server.map(\.id) == r.ids, "Servidor: un documento por MessageID, en orden")
        #expect(server.map(\.body) == r.texts, "Cuerpos idénticos")
        #expect(metrics.timeouts == 1 && metrics.abandonedAttempts == 1 && metrics.alreadyStored == 1)
        let entries = await after.entries()
        #expect(Self.receipt(entries.first?.state) == .alreadyStored, "El reintento del afectado se deduplica")
        #expect(entries.dropFirst().allSatisfy { Self.receipt($0.state) == .stored })
        let disk = await r.disk()
        #expect(disk.map(\.id) == r.ids && disk.allSatisfy(\.state.isSent), "En disco, los 20 en sent")
        let settled = await eventually { let h = await recorder.history; return h.count == r.ids.count && h.values.allSatisfy { $0.last?.isSent == true } }
        #expect(settled)
        let histories = await recorder.history
        #expect(histories.values.allSatisfy(neverLeavesSent))
        #expect(!histories.values.contains(where: wasFailed))
        await after.stop()
        watching.cancel()
    }
}
