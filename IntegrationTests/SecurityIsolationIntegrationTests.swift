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
@Suite("C4 · Seguridad, aislamiento y consumo (integración con emulador)", .serialized, .enabled(if: Integration.isEnabled))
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
        // I-14 · solo registro: variante de la retirada del listener (etiqueta que pone el script).
        trace.event("I-14 · variante \(ProcessInfo.processInfo.environment["QSYM_I14_VARIANT"] ?? "sin etiqueta")")
        bRun.cancel()
        // I-14 · solo registro: cuándo termina el sincronizador de B (su listener ya se canceló).
        let bEnded = Task { await bRun.value; trace.event("I-14 · sincronizador de B terminado (escucha de B cancelada)") }
        try await Task.sleep(for: .milliseconds(500))
        // I-14 · solo registro: la cola de retirada es serie; esta marca se ejecuta después de cualquier
        // retirada ya programada (variante asíncrona). En la variante síncrona la retirada ya ocurrió
        // dentro de `onTermination` y la cola no se usa.
        LiveListenerLifecycle.releaseQueue.async { trace.event("I-14 · cola de retirada de listeners procesada") }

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
        // I-14 · solo registro: cada estado del sincronizador de C. `catchingUp` marca el inicio de su
        // consulta al servidor; `.offline(.notAllowed)`, la respuesta de denegación.
        let timeline = I14StatusTimeline(trace: trace)
        let statusStream = await cSync.statusUpdates()
        let statusWatch = Task { for await s in statusStream { timeline.record(s) } }
        // El flujo de estados guarda solo el último: este evento marca también el inicio de la consulta de C.
        trace.event("I-14 · inicio del sincronizador de C (primera consulta de C al servidor)")
        let cRun = Task { await cSync.run() }
        let raw = Inbox()
        await raw.start(b.repository, cid)
        // I-14 · vigilancia del aislamiento durante todo el proceso (cada 200 ms): C no recibe, no guarda
        // ni se le emite nada de A–B, y la caché de B no cambia. Se detiene en la primera violación.
        let expectedIDs = ids
        let isolationWatch = Task { () -> [String] in
            var violations: [String] = []
            var samples = 0
            while !Task.isCancelled && violations.isEmpty {
                samples += 1
                let cCount = await cCache.all(cid).count
                if cCount != 0 { violations.append("t=\(trace.ms) caché de C con \(cCount) mensajes") }
                if !(await raw.isEmpty) { violations.append("t=\(trace.ms) la caché del SDK emitió mensajes a C") }
                let bIDs = await bCache.all(cid).map(\.id)
                if bIDs != expectedIDs { violations.append("t=\(trace.ms) caché de B distinta (\(bIDs.count) mensajes)") }
                try? await Task.sleep(for: .milliseconds(200))
            }
            trace.event("I-14 · vigilancia del aislamiento · muestras=\(samples) · violaciones=\(violations.count)")
            return violations
        }
        try await Task.sleep(for: .seconds(3))

        #expect(await cCache.all(cid).isEmpty, "La caché propia de C no recibe nada de A–B")
        #expect(await raw.isEmpty, "La caché del SDK (que sí tiene A–B) nunca se emite a C")
        let status = await cSync.status
        trace.event("estado del sincronizador de C · \(status)")
        #expect(status == .offline(.notAllowed), "El servidor deniega a C: \(status)")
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
        // I-14 · observación posterior a todas las comprobaciones originales (solo registro, no es un
        // criterio): cuánto tarda de verdad la denegación si no había llegado a los 3 s.
        let deniedLater = await Self.eventually(.seconds(20)) { await cSync.status == .offline(.notAllowed) }
        let finalStatus = await cSync.status
        isolationWatch.cancel()
        let violations = await isolationWatch.value
        let rawFailure = await raw.lastFailure
        let lateFiles = ((try? FileManager.default.subpathsOfDirectory(atPath: cDirectory.path)) ?? []).filter { $0.contains(cid.rawValue) }
        // Aislamiento durante todo el proceso: cualquier violación es un defecto real y hace fallar la prueba.
        #expect(violations.isEmpty, "I-14 · ninguna identidad recibe, almacena ni emite mensajes ajenos: \(violations)")
        #expect(lateFiles.isEmpty, "I-14 · ningún archivo de A–B en la carpeta de C al final de la observación")
        print("EVIDENCIA I-14 resumen · variante=\(ProcessInfo.processInfo.environment["QSYM_I14_VARIANT"] ?? "sin etiqueta") · estado a los 3 s=\(status) · \(timeline.summary) · denegado al final de la observación=\(deniedLater) (\(finalStatus)) · escucha del SDK para C: error=\(rawFailure.map { String(reflecting: $0) } ?? "ninguno") · violaciones de aislamiento=\(violations.count) · archivos de A–B en C=\(lateFiles.count)")
        cRun.cancel()
        await raw.stop()
        statusWatch.cancel()
        bEnded.cancel()
        print("EVIDENCIA C4 cambio de identidad en la misma instancia: caché del SDK con 3 mensajes de A–B → 0 emisiones para C · servidor: notAllowed · caché propia de C vacía · caché propia de B intacta (3)")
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

/// I-14 · Línea temporal de estados del sincronizador de C (solo registro; no cambia la prueba).
final class I14StatusTimeline: @unchecked Sendable {
    private let lock = NSLock()
    private let trace: EvidenceTrace
    private var firstCatchingUp: Int?
    private var firstDenied: Int?
    private var sequence: [String] = []
    init(trace: EvidenceTrace) { self.trace = trace }

    func record(_ status: ConversationSynchronizer.Status) {
        let ms = trace.ms
        trace.event("I-14 · estado del sincronizador de C → \(status)")
        lock.lock(); defer { lock.unlock() }
        sequence.append("\(status)@\(ms)")
        if status == .catchingUp, firstCatchingUp == nil { firstCatchingUp = ms }
        if status == .offline(.notAllowed), firstDenied == nil { firstDenied = ms }
    }

    /// Inicio de la consulta de C, denegación y su diferencia (ms desde el inicio de la prueba).
    var summary: String {
        lock.lock(); defer { lock.unlock() }
        let delta = (firstCatchingUp != nil && firstDenied != nil) ? "\(firstDenied! - firstCatchingUp!)" : "?"
        return "consulta de C t=\(firstCatchingUp.map { "\($0)" } ?? "?") · denegado t=\(firstDenied.map { "\($0)" } ?? "no") · consulta→denegado ms=\(delta) · secuencia=\(sequence.joined(separator: " → "))"
    }
}
