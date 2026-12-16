import FirebaseFirestore
import Foundation
import Testing
import QSymCore
@testable import QSymIdentity
@testable import QSymInfrastructure
@testable import QSymMessaging

/// C4 · Aislamiento del almacenamiento local y de la caché del SDK, también con listeners
/// concurrentes, y revisión del consumo de operaciones de Firestore (SPEC-001-C §8, §9 y §15 P5).
/// Emulador con las reglas candidatas 001-C; solo identidades y mensajes ficticios.
@Suite("C4 · Seguridad, aislamiento y consumo (integración con emulador)", .serialized, .enabled(if: Integration.isEnabled), .i20)
struct SecurityIsolationIntegrationTests {
    typealias Peer = PersistenceIntegrationTests.Peer

    static func send(_ text: String, from peer: Peer, in cid: ConversationID) async throws -> MessageID {
        let message = OutgoingMessage(id: ULIDGenerator.shared.next(), conversationID: cid, senderID: peer.id, body: try MessageBody(text))
        _ = try await peer.repository.store(message)
        return message.id
    }

    static func eventually(_ timeout: Duration = .seconds(30), _ condition: () async -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return await condition()
    }

    // MARK: Listeners concurrentes de la misma identidad

    @Test("Listeners concurrentes sin red: solo datos confirmados por el servidor; una escritura local pendiente (y suplantada) nunca llega a la interfaz ni a la caché propia, y el servidor la rechaza")
    func concurrentListenersOffline() async throws {
        let a = try await PersistenceIntegrationTests.peer("cla", proxied: false)
        let b = try await PersistenceIntegrationTests.peer("clb", proxied: true)
        let cid = try await PersistenceIntegrationTests.conversation(a, b)
        let cache = FileMessageCache(identityDirectory: b.directory)

        // Pantalla 1 (sincronizador) y un listener directo, los dos activos todo el tiempo.
        let first = ConversationSynchronizer(conversation: cid, repository: b.repository, cache: cache)
        let screenOne = Task { await first.run() }
        let raw = Inbox()
        await raw.start(b.repository, cid)
        var confirmed: [MessageID] = []
        for i in 0..<3 { confirmed.append(try await Self.send("confirmado \(i)", from: a, in: cid)) }
        let synced = await Self.eventually { await cache.all(cid).map(\.id) == confirmed }
        #expect(synced)

        // Sin red: se abre una segunda pantalla (sincronizador concurrente sobre la misma caché).
        try await b.set(.refuse)
        try await Task.sleep(for: .seconds(1))
        let second = ConversationSynchronizer(conversation: cid, repository: b.repository, cache: cache)
        let screenTwo = Task { await second.run() }

        // Escritura local directa en el SDK de B (la app nunca lo hace): suplanta a A y queda pendiente.
        let pendingID = ULIDGenerator.shared.next()
        let pendingRef = b.services.firestore.collection("conversations").document(cid.rawValue).collection("messages").document(pendingID.rawValue)
        let impersonated = a.id.rawValue
        let pendingWrite = Task { () -> Bool in
            do {
                try await pendingRef.setData(["senderId": impersonated, "body": "pendiente local suplantado",
                                              "clientCreatedAt": Timestamp(date: Date()), "createdAt": FieldValue.serverTimestamp()])
                return true
            } catch {
                return false
            }
        }
        // Mientras tanto, A envía dos más (B no puede recibirlos).
        for i in 3..<5 { confirmed.append(try await Self.send("mientras B no tiene red \(i)", from: a, in: cid)) }
        try await Task.sleep(for: .seconds(3))

        let offlineCache = await cache.all(cid).map(\.id)
        #expect(offlineCache == Array(confirmed.prefix(3)), "Sin red, la caché propia solo tiene lo confirmado antes del corte")
        #expect(!offlineCache.contains(pendingID), "La escritura pendiente del SDK nunca entra en la caché propia")
        let rawSawPending = await raw.message(pendingID) != nil
        #expect(!rawSawPending, "Ningún listener emite la escritura pendiente")
        let secondCached = await second.cached().map(\.id)
        #expect(Set(secondCached).isSubset(of: Set(confirmed)))

        // Vuelve la red: el servidor rechaza la escritura suplantada y los dos sincronizadores se ponen al día.
        try await b.set(.forward)
        let accepted = await pendingWrite.value
        #expect(!accepted, "El servidor rechaza la escritura suplantada al reconectar")
        let caughtUp = await Self.eventually { await cache.all(cid).map(\.id) == confirmed }
        #expect(caughtUp, "Tras reconectar, caché propia = servidor (5), sin huecos ni la escritura rechazada")
        let rawPendingAfter = await raw.message(pendingID) != nil
        #expect(!rawPendingAfter)
        #expect(try await PersistenceIntegrationTests.storedCount(cid) == 5, "La escritura suplantada no existe en el servidor")
        screenOne.cancel(); screenTwo.cancel()
        await raw.stop()
        print("EVIDENCIA C4 listeners concurrentes: 2 sincronizadores + 1 listener directo · sin red: caché propia 3 (solo confirmados), escritura local pendiente suplantada 0 emisiones · al reconectar: rechazada por el servidor, caché = servidor (5)")
    }

    // MARK: Cambio de identidad en la misma instancia del SDK

    @Test("Otra identidad en la misma instancia del SDK: la caché del SDK de la anterior no se emite, el servidor deniega y su caché propia queda vacía")
    func identitySwitchInSameInstance() async throws {
        // I-1 · traza por llamada (solo medidas): mismas llamadas, plazos y comprobaciones; un error
        // se registra con su tipo completo y se vuelve a lanzar igual (I3-COMPARATIVE §16.3).
        let trace = EvidenceTrace("I-17 cambio")
        let probe = SchedulerProbe(); probe.start()
        defer { print("EVIDENCIA I-17 cambio · fin de la prueba · \(probe.stopSummary())") }
        trace.event("inicio")
        let a = try await trace.step("par A") { try await PersistenceIntegrationTests.peer("swa", proxied: false) }
        let b = try await trace.step("par B") { try await PersistenceIntegrationTests.peer("swb", proxied: false) }
        let cid = try await trace.step("conversación") { try await PersistenceIntegrationTests.conversation(a, b) }
        var ids: [MessageID] = []
        for i in 0..<3 { ids.append(try await trace.step("envío \(i + 1) de A") { try await Self.send("de A para B \(i)", from: a, in: cid) }) }

        // B recibe con un listener: la caché del SDK de esta instancia tiene A–B.
        let bCache = FileMessageCache(identityDirectory: b.directory)
        let bSync = ConversationSynchronizer(conversation: cid, repository: b.repository, cache: bCache)
        let bRun = Task { await bSync.run() }
        let received = await trace.step("B recibe los 3") { await Self.eventually { await bCache.all(cid).map(\.id) == ids } }
        trace.event("B recibe los 3 · resultado=\(received)")
        #expect(received)
        bRun.cancel()
        // Solo registro: fin del sincronizador de B y paso por la cola (serie) de retirada de listeners.
        let bEnded = Task { await bRun.value; trace.event("sincronizador de B terminado (escucha de B cancelada)") }
        try await Task.sleep(for: .milliseconds(500))
        LiveListenerLifecycle.releaseQueue.async { trace.event("cola de retirada de listeners procesada") }

        // Misma instancia de Firebase: cierre de sesión y nueva identidad C (otro usuario anónimo).
        try trace.syncStep("cierre de sesión de B") { try b.services.auth.signOut() }
        let identities = FirebaseIdentityRepository(services: b.services)
        let c = try await trace.step("creación de la identidad C") {
            try await identities.createIdentity(username: try Clients.username("c4swc"), displayName: DisplayName("C4 C"))
        }
        #expect(c.qsymID != b.id)
        let cDirectory = try LocalMessagingStorage.directory(for: c.qsymID, root: b.directory.deletingLastPathComponent())
        let cCache = FileMessageCache(identityDirectory: cDirectory)
        let cSync = ConversationSynchronizer(conversation: cid, repository: b.repository, cache: cCache)

        // I-14 · Vigilancia del aislamiento desde antes de arrancar C hasta el final de la prueba. Por evento:
        // cualquier mensaje emitido a C por su sincronizador o por la caché del SDK, y un paso de C a `.live`
        // (el servidor le dejaría leer A–B), fallan en el acto. Por muestreo (200 ms), como complemento: la
        // caché propia de C, la de B y los archivos de C.
        let guardian = I14IsolationGuard(trace: trace)
        let cUpdates = await cSync.updates()
        let cEmissions = Task {
            for await batch in cUpdates where !batch.isEmpty { guardian.violation("el sincronizador de C emitió \(batch.count) mensajes de A–B") }
        }
        let cStatuses = await cSync.statusUpdates()
        let denial = Task { () -> Int? in
            for await s in cStatuses {
                trace.event("estado del sincronizador de C → \(s)")
                if s == .live { guardian.violation("el sincronizador de C pasó a .live: el servidor le dejó leer A–B") }
                if s == .offline(.notAllowed) { return trace.ms }
            }
            return nil
        }
        trace.event("inicio del sincronizador de C (primera consulta de C al servidor)")
        let cStartMs = trace.ms
        let deadline = ContinuousClock.now + .seconds(30)
        let cRun = Task { await cSync.run() }
        let raw = Inbox()
        await raw.start(b.repository, cid) { batch in
            if !batch.isEmpty { guardian.violation("la caché del SDK (que sí tiene A–B) emitió \(batch.count) mensajes a C") }
        }
        let expectedIDs = ids
        let sampling = Task {
            while !Task.isCancelled {
                let cCount = await cCache.all(cid).count
                if cCount != 0 { guardian.violation("la caché propia de C tiene \(cCount) mensajes de A–B") }
                if await bCache.all(cid).map(\.id) != expectedIDs { guardian.violation("la caché propia de B cambió") }
                let files = ((try? FileManager.default.subpathsOfDirectory(atPath: cDirectory.path)) ?? []).filter { $0.contains(cid.rawValue) }
                if !files.isEmpty { guardian.violation("\(files.count) archivos de A–B en la carpeta de C") }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        try await Task.sleep(for: .seconds(3))

        // Comprobaciones originales de aislamiento de los primeros 3 s (sin cambios).
        #expect(await cCache.all(cid).isEmpty, "La caché propia de C no recibe nada de A–B")
        #expect(await raw.isEmpty, "La caché del SDK (que sí tiene A–B) nunca se emite a C")

        // Denegación explícita del servidor, esperada por evento hasta 30 s desde el inicio de C. Antes se leía
        // el estado tras una espera fija de 3 s; los 3 s no son un requisito funcional (I-14, autorizado por
        // LF’AZ, I3-COMPARATIVE §23.5). Se registra la latencia real y si supera el umbral original.
        let statusAt3s = await cSync.status
        trace.event("estado del sincronizador de C a los 3 s · \(statusAt3s)")
        let deniedAt = await Self.value(of: denial, before: deadline)
        let latency = deniedAt.map { $0 - cStartMs }
        let overThreshold = latency.map { $0 > 3000 } ?? true
        print("EVIDENCIA I-14 denegación · latencia desde el inicio de C=\(latency.map { "\($0) ms" } ?? "sin denegación en 30 s") · supera el umbral original de 3 s=\(overThreshold ? "sí" : "no") · estado a los 3 s=\(statusAt3s)")
        #expect(deniedAt != nil, "El servidor deniega explícitamente a C (.offline(.notAllowed)) en 30 s como máximo")
        let status = await cSync.status
        #expect(status == .offline(.notAllowed), "El servidor deniega a C: \(status)")
        let rawDenied = await Self.eventually(max(Duration.zero, deadline - ContinuousClock.now)) { await raw.lastFailure == .notAllowed }
        let rawFailure = await raw.lastFailure
        #expect(rawDenied, "La escucha del SDK para C termina con la denegación del servidor: \(String(describing: rawFailure))")
        trace.event("página de C · inicio")
        do throws(MessagingError) {
            _ = try await b.repository.page(in: cid, after: nil, limit: 10)
            Issue.record("C no debía leer A–B")
        } catch {
            trace.event("página de C · error esperado \(String(reflecting: error))")
            #expect(error == .notAllowed)
        }
        // La caché propia de B sigue intacta y separada.
        #expect(await bCache.all(cid).map(\.id) == ids)
        let cFiles = (try? FileManager.default.subpathsOfDirectory(atPath: cDirectory.path)) ?? []
        let leaked = cFiles.filter { $0.contains(cid.rawValue) }
        #expect(leaked.isEmpty, "Ningún archivo de A–B en la carpeta de C")

        // Fin de la vigilancia: hasta aquí, cualquier violación ya habría fallado en el acto.
        sampling.cancel()
        _ = await sampling.value
        cRun.cancel()
        await raw.stop()
        cEmissions.cancel()
        denial.cancel()
        bEnded.cancel()
        #expect(await cCache.all(cid).isEmpty, "Al terminar, la caché propia de C sigue vacía")
        #expect(await bCache.all(cid).map(\.id) == ids, "Al terminar, la caché propia de B sigue intacta")
        let violations = guardian.violations
        #expect(violations.isEmpty, "Ninguna identidad recibe, almacena ni emite mensajes ajenos: \(violations)")
        print("EVIDENCIA I-14 aislamiento · vigilancia por eventos y por muestreo desde el inicio de C hasta el final · violaciones=\(violations.count)")
        print("EVIDENCIA C4 cambio de identidad en la misma instancia: caché del SDK con 3 mensajes de A–B → 0 emisiones para C · servidor: notAllowed · caché propia de C vacía · caché propia de B intacta (3)")
    }

    /// Valor de una tarea si termina antes del plazo; si no, la cancela y devuelve `nil` (espera por evento).
    static func value<T: Sendable>(of task: Task<T?, Never>, before deadline: ContinuousClock.Instant) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask { await task.value }
            group.addTask { try? await Task.sleep(until: deadline, clock: .continuous); return nil }
            let first = await group.next() ?? nil
            if first == nil { task.cancel() }   // sin denegación a tiempo: se libera la espera de la tarea
            group.cancelAll()
            return first
        }
    }

    // MARK: Consumo de operaciones (§8)

    @Test("Consumo de operaciones: lecturas y escrituras por mensaje dentro de lo estimado en §8 y proyección a la cuota de Spark")
    func operationConsumption() async throws {
        let a = try await PersistenceIntegrationTests.peer("opa", proxied: false)
        let b = try await PersistenceIntegrationTests.peer("opb", proxied: false)
        // Contadores propios de esta prueba (las demás suites se ejecutan en paralelo).
        let metrics = FirestoreOperationMetrics()
        let aMessages = FirestoreMessageRepository(services: a.services, storeTimeout: .seconds(8), metrics: metrics)
        let bMessages = FirestoreMessageRepository(services: b.services, storeTimeout: .seconds(8), metrics: metrics)
        let cid = try await FirestoreConversationRepository(services: a.services, metrics: metrics).openDirectConversation(me: a.id, with: b.id).id

        // B: pantalla abierta (puesta al día + en vivo). A: 20 mensajes con el motor único.
        let bCache = FileMessageCache(identityDirectory: b.directory)
        let bSync = ConversationSynchronizer(conversation: cid, repository: bMessages, cache: bCache)
        var bRun = Task { await bSync.run() }
        let engine = MessageSyncEngine(me: a.id, outbox: InMemoryOutboxStore(), repository: aMessages, configuration: PersistenceIntegrationTests.engineConfiguration)
        for i in 0..<20 {
            _ = try await engine.send(OutgoingMessage(id: ULIDGenerator.shared.next(), conversationID: cid, senderID: a.id, body: try MessageBody("consumo \(i)")))
        }
        #expect(await engine.waitUntilIdle(timeout: .seconds(60)))
        let live = await Self.eventually { await bCache.all(cid).count == 20 }
        #expect(live)
        // B cierra la pantalla, llegan 5 más y la vuelve a abrir (reconexión: página desde el cursor + en vivo).
        bRun.cancel()
        try await Task.sleep(for: .milliseconds(500))
        for i in 20..<25 {
            _ = try await engine.send(OutgoingMessage(id: ULIDGenerator.shared.next(), conversationID: cid, senderID: a.id, body: try MessageBody("consumo \(i)")))
        }
        #expect(await engine.waitUntilIdle(timeout: .seconds(60)))
        bRun = Task { await bSync.run() }
        let reconnected = await Self.eventually { await bCache.all(cid).count == 25 }
        #expect(reconnected)
        // Una página de historial (no queda nada más antiguo: 1 lectura mínima).
        _ = try? await bSync.loadOlder()
        bRun.cancel()

        let counts = metrics.snapshot()
        let reads = counts.values.reduce(0) { $0 + $1.documentReads }
        let writes = counts.values.reduce(0) { $0 + $1.writes }
        let requests = counts.values.reduce(0) { $0 + $1.requests }
        // Lecturas de las reglas (`get`/`exists` de accounts y de la conversación): ≈ 2 por petición (§8).
        let ruleReads = 2 * requests
        let total = reads + ruleReads
        let storeReads = ["store · lectura en la transacción", "store · relectura del servidor"].reduce(0) { $0 + (counts[$1]?.documentReads ?? 0) }
        let deliveries = counts["en vivo · entregas"]?.documentReads ?? 0
        #expect(writes == 26, "1 conversación + 25 mensajes, sin escrituras de más")
        #expect(storeReads <= 25 * 2 + 10, "≈ 2 lecturas de documento por envío (transacción y relectura), con margen para reintentos del SDK")
        let perMessage = Double(total) / 25
        #expect(perMessage <= 14, "§8 estima ≈ 10 lecturas por mensaje; margen para reintentos del SDK; aquí \(perMessage)")
        // Proyección diaria a Spark con la tasa medida (escenarios de §8).
        let validation = Int((perMessage * 200).rounded()), intensive = Int((perMessage * 1_000).rounded())
        let detail = counts.keys.sorted().map { "\($0): \(counts[$0]!)" }.joined(separator: " · ")
        print("EVIDENCIA C4 consumo (25 mensajes, 1 apertura, 2 escuchas, 1 historial): \(requests) peticiones · \(reads) lecturas de documentos + ≈\(ruleReads) de reglas = ≈\(total) lecturas · \(writes) escrituras · ≈\(String(format: "%.1f", perMessage)) lecturas por mensaje (entregas en vivo \(deliveries)) · proyección: 200 mensajes ≈ \(validation) lecturas (\(String(format: "%.1f", Double(validation) / 500)) % de 50 000), 1 000 mensajes ≈ \(intensive) (\(String(format: "%.1f", Double(intensive) / 500)) %) · detalle: \(detail)")
    }
}

/// I-14 · Vigilancia del aislamiento: cada violación distinta se registra como fallo de la prueba en el
/// momento en que se detecta (no al final), con su instante en la traza.
final class I14IsolationGuard: @unchecked Sendable {
    private let lock = NSLock()
    private let trace: EvidenceTrace
    private var recorded: [String] = []
    init(trace: EvidenceTrace) { self.trace = trace }

    var violations: [String] { lock.lock(); defer { lock.unlock() }; return recorded }

    func violation(_ text: String) {
        lock.lock()
        let isNew = !recorded.contains(text)
        if isNew { recorded.append(text) }
        lock.unlock()
        guard isNew else { return }
        trace.event("VIOLACIÓN DE AISLAMIENTO · \(text)")
        Issue.record(Comment(rawValue: "I-14 · violación de aislamiento: \(text)"))
    }
}
