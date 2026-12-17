#if QSYM_CM005_EXPERIMENT
import FirebaseCore
import FirebaseFirestore
import Foundation
import Synchronization
import Testing
import QSymCore
@testable import QSymInfrastructure
@testable import QSymMessaging

/// CM-005 · I-21 (propuesta) · Experimento sobre la retirada de escuchas.
///
/// Solo se compila con `QSYM_CM005_EXPERIMENT` (mismo patrón que R3/R4): la suite normal no lo contiene, así que
/// sus 308 pruebas y el control de omitidas no cambian. No decide el resultado: registra líneas `CM005|…` que
/// clasifica `scripts/codemagic/cm005-classify.sh`.

/// Una línea de datos en UNA sola escritura: `print` usa un búfer que puede partir líneas entre la salida del
/// sistema (ocurrió en CM-004). Empieza con un salto para no continuar una línea ajena a medias.
private func emit(_ line: String) { FileHandle.standardOutput.write(Data("\n\(line)\n".utf8)) }

// MARK: - Casos negativos del límite (sin Firebase)

@Suite("CM-005 · Límite de la retirada", .serialized)
struct CM005RemovalLimitTests {
    private static let limit: Duration = .seconds(1)
    private static let passes: @Sendable (@escaping @Sendable () -> Void) -> Void = { $0() }

    private static func queue() -> DispatchQueue { DispatchQueue(label: "qsym.tests.cm005.release") }

    /// Espera que no termina hasta abrirla. No atiende a la cancelación, igual que `Task.value`.
    private final class Latch: Sendable {
        private let state = Mutex<(open: Bool, waiters: [CheckedContinuation<Void, Never>])>((false, []))
        func wait() async {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let open = state.withLock { state -> Bool in
                    if !state.open { state.waiters.append(continuation) }
                    return state.open
                }
                if open { continuation.resume() }
            }
        }
        func open() {
            let waiters = state.withLock { state -> [CheckedContinuation<Void, Never>] in
                defer { state = (true, []) }
                return state.waiters
            }
            waiters.forEach { $0.resume() }
        }
    }

    private static func expectExpired(_ report: ListenerRemovalReport, last: ListenerRemovalPhase?, _ name: String) {
        #expect(report.timedOut)
        #expect(report.last == last)
        #expect(report.elapsedMs >= 1_000)
        emit("CM005N|caso=\(name)|vencido=\(report.timedOut ? "si" : "no")|fases=\(report.reached.count)")
    }

    @Test("Camino correcto: las cuatro fases, en orden y sin vencer")
    func completes() async {
        let report = await ListenerRemoval.run(limit: .seconds(30), releaseQueue: Self.queue(), cancel: {}, consumerEnd: {}, sdkBarrier: Self.passes)
        #expect(!report.timedOut)
        #expect(report.reached.count == ListenerRemovalPhase.allCases.count)
        let times = ListenerRemovalPhase.allCases.compactMap { report.reached[$0] }
        #expect(times == times.sorted())
        emit("CM005N|caso=correcto|vencido=\(report.timedOut ? "si" : "no")|fases=\(report.reached.count)")
    }

    @Test("La cancelación se bloquea: vence el límite y ninguna fase se da por alcanzada")
    func cancelBlocks() async {
        let gate = DispatchSemaphore(value: 0)
        let report = await ListenerRemoval.run(limit: Self.limit, releaseQueue: Self.queue(), cancel: { gate.wait() }, consumerEnd: {}, sdkBarrier: Self.passes)
        Self.expectExpired(report, last: nil, "cancelacion_bloqueada")
        gate.signal()
    }

    @Test("El consumidor no termina nunca: vence el límite (la espera de la tarea está cubierta)")
    func consumerNeverEnds() async {
        let latch = Latch()
        let report = await ListenerRemoval.run(limit: Self.limit, releaseQueue: Self.queue(), cancel: {}, consumerEnd: { await latch.wait() }, sdkBarrier: Self.passes)
        Self.expectExpired(report, last: .requested, "consumidor_no_termina")
        latch.open()
    }

    @Test("La cola de retirada está ocupada: vence el límite y no consta la entrega al SDK")
    func releaseQueueBusy() async {
        let queue = Self.queue(), gate = DispatchSemaphore(value: 0)
        queue.async { gate.wait() }
        let report = await ListenerRemoval.run(limit: Self.limit, releaseQueue: queue, cancel: {}, consumerEnd: {}, sdkBarrier: Self.passes)
        Self.expectExpired(report, last: .consumerEnded, "cola_ocupada")
        gate.signal()
    }

    @Test("El SDK no responde: vence el límite; consta la entrega, pero no el proceso")
    func sdkNeverAnswers() async {
        let report = await ListenerRemoval.run(limit: Self.limit, releaseQueue: Self.queue(), cancel: {}, consumerEnd: {}, sdkBarrier: { _ in })
        Self.expectExpired(report, last: .handedToSDK, "sdk_no_responde")
    }

    @Test("Respuesta tardía o repetida: no cambia el informe ni reanuda dos veces")
    func lateAnswer() async throws {
        let box = LateBox()
        let report = await ListenerRemoval.run(limit: Self.limit, releaseQueue: Self.queue(), cancel: {}, consumerEnd: {}, sdkBarrier: { box.store($0) })
        Self.expectExpired(report, last: .handedToSDK, "respuesta_tardia")
        box.call(); box.call()   // una segunda reanudación abortaría el proceso
        try await Task.sleep(for: .milliseconds(100))
        #expect(!report.has(.processedInferred))
    }

    @Test("Temporizador retrasado: una respuesta fuera de plazo no se acepta como favorable")
    func lateTimer() async {
        let report = await ListenerRemoval.run(
            limit: Self.limit, timerDelay: .seconds(10), releaseQueue: Self.queue(), cancel: {}, consumerEnd: {},
            sdkBarrier: { passed in DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) { passed() } }
        )
        Self.expectExpired(report, last: .handedToSDK, "temporizador_retrasado")
        #expect(report.elapsedMs < 10_000, "Lo decide el reloj, no el temporizador")
    }

    private final class LateBox: Sendable {
        private let late = Mutex<(@Sendable () -> Void)?>(nil)
        func store(_ body: @escaping @Sendable () -> Void) { late.withLock { $0 = body } }
        func call() { late.withLock { $0 }?() }
    }
}

// MARK: - Recursos de una repetición y su limpieza

/// Motivos posibles de una repetición no válida. Solo códigos: el detalle queda en la traza, no en los datos.
enum CM005Reason: String, Error {
    case preparacion, primera_escucha, cola_no_retenida, retirada_incompleta, corte, liberacion_anticipada, otro
}

/// Todo lo que crea una repetición. `release()` se llama SIEMPRE, también tras un error, y antes de la siguiente.
private final class CM005Resources: @unchecked Sendable {
    /// Prefijo de las instancias de Firebase de este experimento (`PersistenceIntegrationTests.peer` antepone «c3»).
    static let peerPrefix = "cm5"
    private static let appPrefix = "c3cm5"
    private static let stepLimit: Duration = .seconds(30)

    private let trace: EvidenceTrace
    private let lock = NSLock()
    private var peers: [PersistenceIntegrationTests.Peer] = []
    private var inboxes: [(Inbox, FirebaseServices)] = []
    private var direct: [any ListenerRegistration] = []
    private var gate: CM005QueueGate?
    private let proxiesBefore = TCPToggleProxy.live.value

    init(trace: EvidenceTrace) { self.trace = trace }

    private func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }

    func peer(_ suffix: String, proxied: Bool) async throws -> PersistenceIntegrationTests.Peer {
        // Si falla a medias, la instancia de Firebase se localiza después por su prefijo y los proxys se cierran en su `deinit`.
        let peer = try await PersistenceIntegrationTests.peer(Self.peerPrefix + suffix, proxied: proxied)
        locked { peers.append(peer) }
        return peer
    }
    func inbox(_ services: FirebaseServices) -> Inbox {
        let inbox = Inbox()
        locked { inboxes.append((inbox, services)) }
        return inbox
    }
    func add(_ registration: any ListenerRegistration) { locked { direct.append(registration) } }
    func hold(_ queue: DispatchQueue) -> CM005QueueGate {
        let gate = CM005QueueGate(queue)
        locked { self.gate = gate }
        return gate
    }

    static func ownApps() -> [String] { (FirebaseApp.allApps ?? [:]).keys.filter { $0.hasPrefix(appPrefix) }.sorted() }

    /// Orden: abrir la cola, retirar escuchas, cerrar proxys, cerrar instancias y comprobar. Cada paso tiene su límite
    /// y un fallo no impide los siguientes. `false`: queda algo; el experimento no debe continuar en este proceso.
    func release() async -> Bool {
        let (gate, inboxes, direct, peers) = locked { (self.gate, self.inboxes, self.direct, self.peers) }
        var ok = true
        func step(_ name: String, _ passed: Bool) { trace.event("limpieza · \(name) · \(passed ? "correcta" : "FALLO")"); if !passed { ok = false } }

        gate?.open()
        direct.forEach { $0.remove() }
        for (index, (inbox, services)) in inboxes.enumerated() {
            let removal = await inbox.remove(from: services, limit: Self.stepLimit)
            step("escucha \(index + 1) de \(inboxes.count)", !removal.timedOut)
        }
        for peer in peers { peer.auth?.stop(); peer.firestore?.stop() }
        for name in Self.ownApps() {
            let terminated = await Self.bounded { done in
                guard let app = FirebaseApp.app(name: name) else { return done(true) }
                Firestore.firestore(app: app).terminate { error in done(error == nil) }
            }
            let deleted = await Self.bounded { done in
                guard let app = FirebaseApp.app(name: name) else { return done(true) }
                app.delete { done($0) }
            }
            step("instancia de Firebase", terminated && deleted)
        }
        for peer in peers { try? FileManager.default.removeItem(at: peer.directory.deletingLastPathComponent()) }

        // Comprobación: ni instancias propias ni proxys de esta repetición. El cierre del puerto es asíncrono.
        let deadline = ContinuousClock.now + Self.stepLimit
        while TCPToggleProxy.live.value > proxiesBefore, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(20)) }
        step("proxys liberados", TCPToggleProxy.live.value <= proxiesBefore)
        step("sin instancias propias", Self.ownApps().isEmpty)
        return ok
    }

    /// Operación con respuesta por bloque, límite y una sola reanudación. Fuera de plazo cuenta como fallo.
    private static func bounded(_ body: @escaping @Sendable (_ done: @escaping @Sendable (Bool) -> Void) -> Void) async -> Bool {
        let deadline = ContinuousClock.now + stepLimit
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let pending = CM005Once(continuation)
            DispatchQueue(label: "qsym.tests.cm005.cleanup").asyncAfter(deadline: .now() + .milliseconds(i3Milliseconds(stepLimit))) { pending.resume(false) }
            Thread.detachNewThread { body { pending.resume($0 && ContinuousClock.now < deadline) } }
        }
    }
}

private final class CM005Once: Sendable {
    private let continuation: Mutex<CheckedContinuation<Bool, Never>?>
    init(_ continuation: CheckedContinuation<Bool, Never>) { self.continuation = Mutex(continuation) }
    func resume(_ value: Bool) {
        let current = continuation.withLock { stored -> CheckedContinuation<Bool, Never>? in
            defer { stored = nil }
            return stored
        }
        current?.resume(returning: value)
    }
}

/// Ocupa la cola de retirada hasta abrirla. Si nadie la abre, se abre sola a los 60 s.
private final class CM005QueueGate: Sendable {
    private let semaphore = DispatchSemaphore(value: 0)
    private let entered = Mutex(false)
    private let released = Mutex(false)
    init(_ queue: DispatchQueue) {
        queue.async { [self] in
            entered.withLock { $0 = true }
            _ = semaphore.wait(timeout: .now() + 60)
            released.withLock { $0 = true }
        }
    }
    var isHolding: Bool { entered.withLock { $0 } && !released.withLock { $0 } }
    func open() { semaphore.signal() }
}

// MARK: - Preparación común de las variantes

/// Estado de la primera escucha cuando empieza la segunda, idéntica y sin red.
private enum CM005Variant: String, CaseIterable, Sendable {
    case a = "A"   // control positivo: sigue activa
    case b = "B"   // control positivo: retirada solicitada, pero retenida antes de llegar al SDK
    case c = "C"   // control negativo: retirada entregada al SDK y proceso inferido

    /// Rotación fija (ABC, BCA, CAB…): ninguna variante queda siempre en la misma posición.
    static func order(_ repetition: Int) -> [CM005Variant] {
        let shift = (repetition - 1) % allCases.count
        return Array(allCases[shift...] + allCases[..<shift])
    }
    static var repetitions: Int { ProcessInfo.processInfo.environment["QSYM_CM005_REPETITIONS"].flatMap(Int.init) ?? 5 }
}

private struct CM005Scene {
    let b: PersistenceIntegrationTests.Peer
    let conversation: ConversationID
    let expected: [MessageID]
    let first: String
    let gate: CM005QueueGate?

    /// Dos clientes nuevos, 3 mensajes, primera escucha en el estado de la variante, 1 s de pausa y corte de red.
    static func prepare(_ variant: CM005Variant, _ resources: CM005Resources, _ trace: EvidenceTrace) async throws -> CM005Scene {
        func stage<T>(_ reason: CM005Reason, _ body: () async throws -> T) async throws -> T {
            do { return try await body() } catch let known as CM005Reason { throw known } catch {
                trace.event("error en «\(reason.rawValue)» · \(type(of: error))")
                throw reason
            }
        }
        let (b, cid, expected) = try await stage(.preparacion) {
            let a = try await resources.peer("a", proxied: false)
            let b = try await resources.peer("b", proxied: true)
            let cid = try await PersistenceIntegrationTests.conversation(a, b)
            for _ in 0..<3 {
                _ = try await a.repository.store(OutgoingMessage(id: ULIDGenerator.shared.next(), conversationID: cid, senderID: a.id, body: try MessageBody("texto ficticio")))
            }
            let expected = try await PersistenceIntegrationTests.serverTimeline(a.repository, cid).map(\.id)
            guard expected.count == 3 else { throw CM005Reason.preparacion }
            return (b, cid, expected)
        }
        let receiving = resources.inbox(b.services)
        await receiving.start(b.repository, cid)
        guard await receiving.waitFor(expected) else { throw CM005Reason.primera_escucha }
        trace.event("primera escucha · los 3 mensajes recibidos")

        var gate: CM005QueueGate?
        let first: String
        switch variant {
        case .a:
            first = "activa"
        case .b:
            let holding = resources.hold(LiveListenerLifecycle.releaseQueue)
            gate = holding
            let deadline = ContinuousClock.now + .seconds(30)
            while !holding.isHolding, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
            guard holding.isHolding else { throw CM005Reason.cola_no_retenida }
            await receiving.stop()
            first = "retenida"
        case .c:
            let removal = await receiving.remove(from: b.services)
            trace.event("primera escucha · retirada · \(removal)")
            guard !removal.timedOut else { throw CM005Reason.retirada_incompleta }
            first = "procesada_inferida"
        }
        trace.event("primera escucha · estado=\(first)")
        // Mismos tiempos que `cacheIsolation`: 1 s de pausa aquí y 3 s de observación después.
        try await Task.sleep(for: .seconds(1))
        try await stage(.corte) { try await b.set(.refuse) }
        trace.event("corte de red")
        return CM005Scene(b: b, conversation: cid, expected: expected, first: first, gate: gate)
    }
}

/// Ejecuta una repetición y limpia SIEMPRE antes de devolver la línea de datos. `nil`: limpieza incompleta, hay que parar.
private func cm005Repetition(_ tag: String, _ variant: CM005Variant, _ repetition: Int,
                             _ body: (CM005Resources, EvidenceTrace) async throws -> String) async -> (line: String, clean: Bool) {
    let trace = EvidenceTrace("CM-005 \(tag)\(variant.rawValue)\(repetition)")
    let resources = CM005Resources(trace: trace)
    let outcome: String
    do {
        outcome = "infra=ok|" + (try await body(resources, trace))
    } catch {
        outcome = "infra=fallo|motivo=\(((error as? CM005Reason) ?? .otro).rawValue)"
    }
    let clean = await resources.release()
    return ("CM005\(tag)|variante=\(variant.rawValue)|rep=\(repetition)|\(outcome)|limpieza=\(clean ? "ok" : "fallo")", clean)
}

// MARK: - Experimento principal: solo las dos escuchas de QSym

@Suite("CM-005 · Variantes A, B y C (integración con emulador)", .serialized, .enabled(if: Integration.isEnabled))
struct CM005VariantTests {
    @Test("Variantes A, B y C con orden rotatorio: solo registra; no decide el resultado")
    func variants() async throws {
        #expect(await Integration.awaitFirestoreReachable() == .reachable)
        experiment: for repetition in 1...CM005Variant.repetitions {
            for variant in CM005Variant.order(repetition) {
                let result = await cm005Repetition("", variant, repetition) { resources, trace in
                    let scene = try await CM005Scene.prepare(variant, resources, trace)
                    let silent = resources.inbox(scene.b.services)
                    await silent.start(scene.b.repository, scene.conversation) { batch in
                        trace.event("segunda escucha · \(batch.isEmpty ? "lote vacío" : "lote con \(batch.count) mensajes")")
                    }
                    trace.event("segunda escucha · iniciada")
                    try await Task.sleep(for: .seconds(3))
                    let observed = await silent.observation()
                    trace.event("observación a los 3 s · \(observed)")
                    if let gate = scene.gate, !gate.isHolding { throw CM005Reason.liberacion_anticipada }
                    return "primera=\(scene.first)|lotes_vacios=\(observed.emptyBatches)|lotes_con_mensajes=\(observed.batchesWithMessages)|mensajes=\(observed.messageCount)|identidad=\(Self.identity(observed.ids, scene.expected))"
                }
                emit(result.line)
                guard result.clean else { break experiment }   // sin cierre: el clasificador lo da por inconcluso
            }
            if repetition == CM005Variant.repetitions { emit("CM005|fin|repeticiones=\(repetition)") }
        }
    }

    /// Compara con los 3 mensajes esperados sin publicar identificadores ni textos.
    private static func identity(_ ids: Set<MessageID>, _ expected: [MessageID]) -> String {
        if ids.isEmpty { return "ninguno" }
        if ids == Set(expected) { return "todos" }
        return ids.isSubset(of: Set(expected)) ? "parcial" : "ajenos"
    }
}

// MARK: - Serie aparte: metadatos de la segunda escucha

/// La segunda escucha es DIRECTA del SDK, con la misma consulta, y SUSTITUYE a la de QSym: no se añade a ella, así
/// que no altera el experimento principal, que se ejecuta antes y en otro proceso. Informativa: no clasifica.
@Suite("CM-005 · Metadatos de la segunda escucha (integración con emulador)", .serialized, .enabled(if: Integration.isEnabled))
struct CM005MetadataTests {
    private final class Counter: Sendable {
        private let values = Mutex<(server: Int, cache: Int, cachedDocuments: Int)>((0, 0, 0))
        func add(fromCache: Bool, documents: Int) {
            values.withLock {
                if fromCache { $0.cache += 1; $0.cachedDocuments = max($0.cachedDocuments, documents) } else { $0.server += 1 }
            }
        }
        var snapshot: (server: Int, cache: Int, cachedDocuments: Int) { values.withLock { $0 } }
    }

    @Test("Metadatos por variante: isFromCache, escrituras pendientes y número de documentos")
    func metadata() async throws {
        #expect(await Integration.awaitFirestoreReachable() == .reachable)
        for variant in CM005Variant.allCases {
            let result = await cm005Repetition("M", variant, 1) { resources, trace in
                let scene = try await CM005Scene.prepare(variant, resources, trace)
                let counter = Counter()
                let query = scene.b.services.firestore.collection("conversations").document(scene.conversation.rawValue).collection("messages")
                    .order(by: "createdAt").order(by: FieldPath.documentID())
                resources.add(query.addSnapshotListener(includeMetadataChanges: true) { snapshot, error in
                    guard let snapshot else { return trace.event("escucha directa · error \((error as NSError?)?.code ?? -1)") }
                    trace.event("escucha directa · isFromCache=\(snapshot.metadata.isFromCache) hasPendingWrites=\(snapshot.metadata.hasPendingWrites) documentos=\(snapshot.documents.count)")
                    counter.add(fromCache: snapshot.metadata.isFromCache, documents: snapshot.documents.count)
                })
                try await Task.sleep(for: .seconds(3))
                let seen = counter.snapshot
                return "primera=\(scene.first)|servidor=\(seen.server)|cache=\(seen.cache)|documentos_en_cache=\(seen.cachedDocuments)"
            }
            emit(result.line)
            guard result.clean else { break }
        }
    }
}
#endif
