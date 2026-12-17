import FirebaseCore
import FirebaseFirestore
import Foundation
import Synchronization
import Testing
import QSymCore
@testable import QSymIdentity
@testable import QSymInfrastructure
@testable import QSymMessaging

/// C3 · Persistencia y recuperación contra Firebase Emulator Suite (borrador de reglas 001-C).
/// Los cortes de red son reales (`TCPToggleProxy`). Cada cliente tiene su propia instancia de
/// Firebase, su identidad ficticia y su carpeta local temporal.
@Suite("C3 · Persistencia y recuperación (integración con emulador)", .serialized, .enabled(if: Integration.isEnabled))
struct PersistenceIntegrationTests {
    struct Peer {
        let services: FirebaseServices
        let profile: IdentityProfile
        let repository: FirestoreMessageRepository
        let directory: URL
        let auth: TCPToggleProxy?
        let firestore: TCPToggleProxy?
        var id: QSymID { profile.qsymID }
        func set(_ mode: TCPToggleProxy.Mode) async throws { try await auth?.setMode(mode); try await firestore?.setMode(mode) }
    }

    /// Cliente con identidad ficticia nueva; `proxied` lo conecta a través de un proxy TCP cortable.
    static func peer(_ name: String, proxied: Bool) async throws -> Peer {
        let services: FirebaseServices
        var authProxy: TCPToggleProxy?, firestoreProxy: TCPToggleProxy?
        // Mismo formato de nombre que antes; ahora se registra para identificar instancias residuales (I-8).
        let appName = "c3\(name)\(UUID().uuidString.prefix(6))"
        if proxied {
            authProxy = try await TCPToggleProxy.start(targetPort: 9099)
            firestoreProxy = try await TCPToggleProxy.start(targetPort: 8080)
            let endpoint = EmulatorEndpoint(host: "127.0.0.1", authPort: Int(authProxy!.port), firestorePort: Int(firestoreProxy!.port), projectID: "demo-qsym")
            services = FirebaseBootstrap.makeIsolatedEmulatorServices(name: appName, endpoint: endpoint)
            try services.auth.signOut()
        } else {
            services = try Clients.make(appName)
        }
        print("EVIDENCIA I-8 peer · instancia=\(appName) proxied=\(proxied) auth=\(authProxy.map { "\($0.port)" } ?? "9099") firestore=\(firestoreProxy.map { "\($0.port)" } ?? "8080")")
        // A través del proxy, el arranque en frío puede rechazar la primera creación
        // (`temporarilyUnavailable`, CI 48146234472): se reintenta y, si ya se creó, se restaura.
        let identities = FirebaseIdentityRepository(services: services)
        let username = try Clients.username("c3\(name.prefix(6))")
        var created: IdentityProfile?
        for attempt in 1...4 where created == nil {
            do {
                created = try await identities.createIdentity(username: username, displayName: DisplayName("C3 \(name)"))
            } catch {
                // I-3: medida del reintento existente (sin cambiar su comportamiento).
                print("EVIDENCIA I-3 peer · reintento de creación · \(name) proxied=\(proxied) intento=\(attempt) puertos=\(authProxy.map { "\($0.port)" } ?? "-")/\(firestoreProxy.map { "\($0.port)" } ?? "-") error=\(error)")
                if attempt == 4 { throw error }
                try await Task.sleep(for: .seconds(2))
                if case .identity(let existing)? = try? await identities.restoreSession() { created = existing }
            }
        }
        let profile = try #require(created)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("qsym-c3-int-\(UUID().uuidString)", isDirectory: true)
        let directory = try LocalMessagingStorage.directory(for: profile.qsymID, root: root)
        return Peer(services: services, profile: profile, repository: FirestoreMessageRepository(services: services, storeTimeout: .seconds(8)),
                    directory: directory, auth: authProxy, firestore: firestoreProxy)
    }

    static func conversation(_ a: Peer, _ b: Peer) async throws -> ConversationID {
        try await FirestoreConversationRepository(services: a.services).openDirectConversation(me: a.id, with: b.id).id
    }

    static func storedCount(_ cid: ConversationID) async throws -> Int {
        try await EmulatorAdmin.documents("conversations/\(cid.rawValue)/messages").count
    }

    static func serverTimeline(_ repository: FirestoreMessageRepository, _ cid: ConversationID) async throws -> [ServerMessage] {
        var all: [ServerMessage] = []
        var cursor: MessageCursor?
        while true {
            let page = try await repository.page(in: cid, after: cursor, limit: 200)
            all += page.messages
            cursor = page.messages.last?.cursor ?? cursor
            if page.isComplete { return all }
        }
    }

    static func seconds(_ d: Duration) -> String {
        String(format: "%.1f s", Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18)
    }

    static let engineConfiguration = MessageSyncEngine.Configuration(
        attemptTimeout: .seconds(8), overlapGrace: .seconds(10),
        retry: RetryPolicy(maxAttempts: 1, baseDelay: .milliseconds(300), maxDelay: .seconds(2), jitter: 0.1),
        offlinePoll: .milliseconds(200)
    )

    // MARK: Criterios 1, 2 y 4

    @Test("50 mensajes creados sin conexión: se guardan antes de mostrarse, sobreviven al cierre y llegan una sola vez y en orden")
    func offlineFiftyAcrossRelaunch() async throws {
        #expect(await Integration.awaitFirestoreReachable() == .reachable)
        let setupStart = ContinuousClock.now
        let a = try await Self.peer("offa", proxied: true), b = try await Self.peer("offb", proxied: false)
        let cid = try await Self.conversation(a, b)
        let setup = ContinuousClock.now - setupStart
        FirestoreTransactionMetrics.shared.reset()

        // Sin conexión: la red del dispositivo no está disponible y el servidor no responde.
        try await a.set(.refuse)
        let network = NetworkFlag(false)
        let before = MessageSyncEngine(me: a.id, outbox: FileOutboxStore(me: a.id, identityDirectory: a.directory), repository: a.repository,
                                       isOnline: { network.isOnline }, configuration: Self.engineConfiguration)
        var ids: [MessageID] = []
        for i in 0..<50 {
            let entry = try await before.send(OutgoingMessage(id: ULIDGenerator.shared.next(), conversationID: cid, senderID: a.id, body: try MessageBody("sin conexión \(i)")))
            // Criterio 1: cuando `send` devuelve, el archivo ya existe en el outbox.
            #expect(FileManager.default.fileExists(atPath: a.directory.appendingPathComponent("outbox/\(entry.id.rawValue).json").path))
            ids.append(entry.id)
        }
        try await Task.sleep(for: .seconds(1))
        #expect(try await Self.storedCount(cid) == 0, "Nada llega al servidor sin conexión")
        await before.stop() // cierre de la app con 50 pendientes

        // Relanzamiento: otra instancia del outbox sobre la misma carpeta. La red vuelve pero el
        // servidor aún rechaza conexiones 2 s (fallos reintentables), y después responde.
        let after = MessageSyncEngine(me: a.id, outbox: FileOutboxStore(me: a.id, identityDirectory: a.directory), repository: a.repository,
                                      isOnline: { network.isOnline }, configuration: Self.engineConfiguration)
        let reloaded = await after.entries()
        let allPending = reloaded.allSatisfy(\.isPending)
        #expect(reloaded.map(\.id) == ids && allPending)
        network.set(true)
        await after.flush()
        try await Task.sleep(for: .seconds(2))
        try await a.set(.forward)
        let syncStart = ContinuousClock.now
        #expect(await after.waitUntilIdle(timeout: .seconds(180)))
        let sync = ContinuousClock.now - syncStart

        let server = try await Self.serverTimeline(b.repository, cid)
        #expect(server.map(\.id) == ids, "Exactamente una vez y en el orden de escritura")
        #expect(try await Self.storedCount(cid) == 50)
        let allSent = await after.entries().allSatisfy(\.state.isSent)
        #expect(allSent)
        let metrics = await after.metrics
        #expect(await after.maxConcurrentStores == 1)
        print("EVIDENCIA C3 50 sin conexión: 50 guardados antes de mostrarse · cierre y relanzamiento con 50 pendientes · 50 documentos, orden = escritura · intentos \(metrics.attempts) (fallos reintentables \(metrics.retryableFailures), tiempos agotados \(metrics.timeouts), alreadyStored \(metrics.alreadyStored)) · inicialización \(Self.seconds(setup)) · sincronización \(Self.seconds(sync)) · SDK: \(FirestoreTransactionMetrics.shared.summary())")
    }

    // MARK: Criterios 5 y 6

    @Test("Confirmación perdida y confirmación tardía tras el tiempo límite: sin duplicados y sin volver de sent")
    func lostAndLateConfirmations() async throws {
        let a = try await Self.peer("lata", proxied: false), b = try await Self.peer("latb", proxied: false)
        let cid = try await Self.conversation(a, b)
        let scripted = FirestoreScripted(a.repository)
        // 1.º: el servidor guarda pero la respuesta se pierde. 2.º: la respuesta llega 4 s tarde (límite: 1 s).
        scripted.then(.storeThenFail(.outcomeUnknown), .pass, .delayResult(.seconds(4)))
        let outbox = InMemoryOutboxStore(), recorder = StateRecorder()
        let engine = MessageSyncEngine(me: a.id, outbox: outbox, repository: scripted, configuration: .init(
            attemptTimeout: .seconds(1), overlapGrace: .seconds(20),
            retry: RetryPolicy(maxAttempts: 1, baseDelay: .milliseconds(200), maxDelay: .seconds(1), jitter: 0), offlinePoll: .milliseconds(200)))
        let watching = Task { for await entries in await engine.updates() { await recorder.record(entries) } }
        let lost = try await engine.send(OutgoingMessage(id: ULIDGenerator.shared.next(), conversationID: cid, senderID: a.id, body: try MessageBody("respuesta perdida")))
        let late = try await engine.send(OutgoingMessage(id: ULIDGenerator.shared.next(), conversationID: cid, senderID: a.id, body: try MessageBody("respuesta tardía")))
        #expect(await engine.waitUntilIdle(timeout: .seconds(60)))

        #expect(scripted.calls == [lost.id, lost.id, late.id], "La transacción tardía no se duplicó")
        #expect(try await Self.storedCount(cid) == 2)
        let metrics = await engine.metrics
        #expect(metrics.alreadyStored == 1 && metrics.timeouts == 1 && metrics.lateReceipts == 1)
        let histories = await recorder.history
        for id in [lost.id, late.id] {
            let states = histories[id] ?? []
            let neverFailed = !states.contains { if case .failed = $0 { true } else { false } }
            let sentIsFinal = states.last?.isSent == true && (states.firstIndex(where: \.isSent).map { states[$0...].allSatisfy(\.isSent) } ?? false)
            #expect(neverFailed && sentIsFinal, "\(states)")
        }
        print("EVIDENCIA C3 confirmaciones: perdida → reintento alreadyStored · tardía (4 s, límite 1 s) → recibo aplicado sin segunda transacción · 2 documentos · métricas \(metrics)")
        watching.cancel()
    }

    // MARK: Observación 2 de LF’AZ sobre C3 (transacción viva tras el margen)

    @Test("Transacción viva más allá del margen y nuevo intento con el mismo MessageID: sin duplicados, sin pérdidas, sin regresiones")
    func transactionAliveBeyondGrace() async throws {
        // I-2 · Instrumentación (solo medidas, sin cambiar el comportamiento ni los plazos):
        // marcas de tiempo de cada llamada al transporte, del servidor real, de cada estado y de las métricas.
        let trace = I2Trace()
        trace.event("inicio")
        let a = try await Self.peer("ovra", proxied: false), b = try await Self.peer("ovrb", proxied: false)
        let cid = try await Self.conversation(a, b)
        trace.event("pares y conversación listos")
        let scripted = FirestoreScripted(a.repository, trace: trace)
        let firstOld = IntegrationGate(), secondOld = IntegrationGate(), secondNew = IntegrationGate()
        // Caso 1: la vieja (retenida) llega al servidor después de que el nuevo intento confirmara.
        // Caso 2: dos transacciones reales vivas del mismo mensaje; confirma la nueva y después la vieja.
        scripted.then(.hold(firstOld), .pass, .pass, .hold(secondOld), .hold(secondNew))
        let outbox = InMemoryOutboxStore(), recorder = StateRecorder()
        let engine = MessageSyncEngine(me: a.id, outbox: outbox, repository: scripted, configuration: .init(
            attemptTimeout: .seconds(1), overlapGrace: .seconds(2),
            retry: RetryPolicy(maxAttempts: 1, baseDelay: .milliseconds(100), maxDelay: .milliseconds(500), jitter: 0), offlinePoll: .milliseconds(200)))
        let watching = Task {
            var seen: [MessageID: String] = [:]
            for await entries in await engine.updates() {
                await recorder.record(entries)
                for entry in entries where seen[entry.id] != "\(entry.state)" {
                    seen[entry.id] = "\(entry.state)"
                    trace.event("estado · id=…\(String("\(entry.id)".suffix(6))) · \(entry.state)")
                }
            }
        }
        func message(_ text: String) throws -> OutgoingMessage {
            OutgoingMessage(id: ULIDGenerator.shared.next(), conversationID: cid, senderID: a.id, body: try MessageBody(text))
        }
        func isSent(_ id: MessageID) async -> Bool { await outbox.entries().first { $0.id == id }?.state.isSent == true }
        func eventually(_ condition: () async -> Bool) async -> Bool {
            for _ in 0..<600 { if await condition() { return true }; try? await Task.sleep(for: .milliseconds(50)) }
            return false
        }
        func checkpoint(_ label: String) async {
            trace.event("\(label) · llamadas=\(scripted.calls.count) · métricas \(await engine.metrics)")
        }

        let first = try await engine.send(try message("viva tras el margen"))
        let following = try await engine.send(try message("posterior"))
        trace.event("enviados · primero=…\(String("\(first.id)".suffix(6))) · posterior=…\(String("\(following.id)".suffix(6)))")
        let bothSent = await eventually { let x = await isSent(first.id); let y = await isSent(following.id); return x && y }
        await checkpoint("ambos enviados=\(bothSent)")
        #expect(bothSent)
        #expect(try await Self.storedCount(cid) == 2)
        firstOld.open()
        trace.event("compuerta firstOld abierta")
        let lateApplied = await eventually { await engine.metrics.lateReceipts >= 1 }
        await checkpoint("recibo tardío 1 aplicado=\(lateApplied)")
        #expect(lateApplied, "La transacción vieja confirma contra el servidor real: alreadyStored")

        let second = try await engine.send(try message("dos transacciones vivas"))
        trace.event("enviado · segundo=…\(String("\(second.id)".suffix(6)))")
        let bothAlive = await eventually { scripted.calls.count == 5 }
        await checkpoint("cinco llamadas (dos vivas)=\(bothAlive)")
        #expect(bothAlive, "El nuevo intento empezó con la vieja aún viva")
        secondNew.open()
        trace.event("compuerta secondNew abierta")
        let secondSent = await eventually { await isSent(second.id) }
        await checkpoint("segundo enviado=\(secondSent)")
        #expect(secondSent)
        secondOld.open()
        trace.event("compuerta secondOld abierta")
        let secondLate = await eventually { await engine.metrics.lateReceipts >= 2 }
        await checkpoint("recibo tardío 2 aplicado=\(secondLate)")
        #expect(secondLate)

        let server = try await Self.serverTimeline(a.repository, cid).map(\.id)
        #expect(server == [first.id, following.id, second.id], "Orden FIFO y un documento por mensaje")
        #expect(try await Self.storedCount(cid) == 3)
        let metrics = await engine.metrics
        #expect(metrics.abandonedAttempts == 2)
        #expect(metrics.maxAliveTransactions == 2)
        #expect(metrics.definitiveFailures == 0)
        let histories = await recorder.history
        for id in [first.id, following.id, second.id] {
            let states = histories[id] ?? []
            let neverFailed = !states.contains { if case .failed = $0 { true } else { false } }
            let sentIsFinal = states.last?.isSent == true && (states.firstIndex(where: \.isSent).map { states[$0...].allSatisfy(\.isSent) } ?? false)
            #expect(neverFailed && sentIsFinal, "\(states)")
        }
        print("EVIDENCIA C3 obs. 2 (emulador): 2 transacciones abandonadas tras el margen, nuevo intento con el mismo ID · llamadas \(scripted.calls.count) · 3 documentos, orden FIFO · métricas \(metrics)")
        watching.cancel()
    }

    // MARK: Criterios 3 y 7

    @Test("300 mensajes acumulados durante la desconexión: puesta al día por páginas, sin huecos ni duplicados")
    func accumulatedThreeHundred() async throws {
        // I-8 · traza por paso (solo medidas): misma secuencia, mismos plazos y comprobaciones.
        let trace = EvidenceTrace("I-8")
        let probe = SchedulerProbe(); probe.start()
        defer { print("EVIDENCIA I-8 · fin de la prueba · \(probe.stopSummary()) · \(Self.firebaseInstances())") }
        trace.event("inicio · \(Self.firebaseInstances())")
        let a = try await trace.step("par A (sin proxy)") { try await Self.peer("acua", proxied: false) }
        let b = try await trace.step("par B (con proxy)") { try await Self.peer("acub", proxied: true) }
        let cid = try await trace.step("conversación") { try await Self.conversation(a, b) }
        try await trace.step("5 mensajes previos") {
            for i in 0..<5 { _ = try await a.repository.store(OutgoingMessage(id: ULIDGenerator.shared.next(), conversationID: cid, senderID: a.id, body: try MessageBody("previo \(i)"))) }
        }

        // B se pone al día y después se cierra.
        let firstCache = FileMessageCache(identityDirectory: b.directory)
        try await trace.step("puesta al día inicial de B") {
            try await ConversationSynchronizer(conversation: cid, repository: b.repository, cache: firstCache).catchUp()
        }
        #expect(await firstCache.all(cid).count == 5)
        try await trace.step("B sin red (refuse)") { try await b.set(.refuse) }

        // A envía 300 mientras B está desconectado (10 a la vez).
        let sendStart = ContinuousClock.now
        for batch in 0..<30 {
            try await withThrowingTaskGroup(of: Void.self) { group in
                for i in 0..<10 {
                    group.addTask {
                        _ = try await a.repository.store(OutgoingMessage(id: ULIDGenerator.shared.next(), conversationID: cid, senderID: a.id, body: try MessageBody("acumulado \(batch * 10 + i)")))
                    }
                }
                try await group.waitForAll()
            }
            if batch % 10 == 9 { trace.event("envío · \((batch + 1) * 10) de 300 · planificador último=\(probe.latest) ms") }
        }
        let sending = ContinuousClock.now - sendStart

        // B se relanza todavía sin conexión: ve su caché; después vuelve la red y se pone al día.
        let cache = FileMessageCache(identityDirectory: b.directory)
        let sync = ConversationSynchronizer(conversation: cid, repository: b.repository, cache: cache)
        let cachedOffline = await trace.step("caché de B sin red") { await sync.cached().count }
        #expect(cachedOffline == 5, "Sin red, el historial guardado se ve")
        let catchUpStart = ContinuousClock.now
        let running = Task { await sync.run() }
        trace.event("sincronizador en marcha")
        try await Task.sleep(for: .seconds(2))
        try await trace.step("B con red (forward)") { try await b.set(.forward) }
        let server = try await trace.step("línea temporal del servidor (A)") { try await Self.serverTimeline(a.repository, cid) }
        trace.event("servidor · \(server.count) mensajes")
        #expect(server.count == 305)
        var synced = false
        var polls = 0
        for _ in 0..<1_200 where !synced {
            try await Task.sleep(for: .milliseconds(100))
            synced = await cache.syncedThrough(cid) == server.last?.cursor
            polls += 1
            if polls % 100 == 0 {
                let inCache = await cache.all(cid).count
                trace.event("espera de sincronización · \(polls) comprobaciones · al día=\(synced) · en caché=\(inCache) · planificador último=\(probe.latest) ms")
            }
        }
        trace.event("espera de sincronización · terminada · al día=\(synced) · \(polls) comprobaciones")
        let catchUp = ContinuousClock.now - catchUpStart
        running.cancel()

        let cached = await trace.step("lectura de la caché de B") { await cache.all(cid) }
        #expect(cached.map(\.id) == server.map(\.id), "Igual que el servidor: sin huecos y en orden")
        #expect(Set(cached.map(\.id)).count == 305)
        #expect(synced, "El cursor llega al último mensaje confirmado")
        // Persistido: otra instancia ve lo mismo.
        let reread = await trace.step("relectura con otra instancia de caché") { await FileMessageCache(identityDirectory: b.directory).all(cid) }
        #expect(reread.map(\.id) == server.map(\.id))
        let metrics = await trace.step("métricas del sincronizador") { await sync.metrics }
        print("EVIDENCIA C3 300 acumulados: caché = servidor (305, sin huecos ni duplicados) · páginas \(metrics.catchUpPages) con \(metrics.catchUpMessages) mensajes · emisiones en vivo \(metrics.liveEmissions) · reconexiones \(metrics.reconnections) · envío de los 300 \(Self.seconds(sending)) · puesta al día (incluye 2 s sin red) \(Self.seconds(catchUp))")
    }

    /// I-8 · instancias de Firebase vivas en el proceso (solo lectura), para seguir las residuales.
    static func firebaseInstances() -> String {
        let names = (FirebaseApp.allApps?.keys).map { Array($0).sorted() } ?? []
        return "instancias de Firebase vivas=\(names.count) [\(names.joined(separator: ", "))]"
    }

    // MARK: Criterio 8

    @Test("Aislamiento: sin red la interfaz solo ve la caché propia; la caché del SDK nunca se emite ni se comparte entre identidades")
    func cacheIsolation() async throws {
        // I-7 · traza por llamada (solo medidas): mismas llamadas, plazos y comprobaciones; un error
        // se registra con su tipo completo y se vuelve a lanzar igual (§16.3).
        let trace = EvidenceTrace("I-17 aislamiento")
        let probe = SchedulerProbe(); probe.start()
        defer { print("EVIDENCIA I-17 aislamiento · fin de la prueba · \(probe.stopSummary())") }
        trace.event("inicio")
        let a = try await trace.step("par A (sin proxy)") { try await Self.peer("isoa", proxied: false) }
        let b = try await trace.step("par B (con proxy)") { try await Self.peer("isob", proxied: true) }
        let cid = try await trace.step("conversación") { try await Self.conversation(a, b) }
        for i in 0..<3 {
            _ = try await trace.step("store \(i + 1) de A") {
                try await a.repository.store(OutgoingMessage(id: ULIDGenerator.shared.next(), conversationID: cid, senderID: a.id, body: try MessageBody("aislado \(i)")))
            }
        }

        // B recibe (la caché del SDK de B y su caché propia tienen los 3 mensajes).
        let ownCache = FileMessageCache(identityDirectory: b.directory)
        try await trace.step("puesta al día de B") {
            try await ConversationSynchronizer(conversation: cid, repository: b.repository, cache: ownCache).catchUp()
        }
        // Un listener que recibe y después se retira. Mientras un listener está activo y al día, uno
        // nuevo recibe con razón datos ya confirmados por el servidor; aquí se prueba sin él.
        let receiving = Inbox()
        await trace.step("listener de B · inicio") { await receiving.start(b.repository, cid) }
        let expectedIDs = try await trace.step("línea temporal del servidor (A)") { try await Self.serverTimeline(a.repository, cid).map(\.id) }
        let receivedAll = await trace.step("listener de B · espera de los 3") { await receiving.waitFor(expectedIDs) }
        #expect(receivedAll && expectedIDs.count == 3)
        // I-21 (propuesta): `stop()` solo solicita la retirada. Si la escucha siguiera registrada, el SDK
        // entregaría a una nueva e idéntica su última instantánea del servidor. Se comprueba antes de seguir.
        let removal = await trace.step("listener de B · retirada") { await receiving.remove(from: b.services) }
        trace.event("listener de B · retirada · \(removal)")
        try #require(!removal.timedOut, "Infraestructura de prueba: la retirada del listener de B no se completó (\(removal))")
        try await Task.sleep(for: .seconds(1))

        try await trace.step("B sin red (refuse)") { try await b.set(.refuse) }
        // Con el servidor caído, un listener nuevo solo tendría instantáneas de la caché del SDK: no emite nada.
        let silent = Inbox()
        await silent.start(b.repository, cid) { batch in trace.event("listener sin red · lote recibido · mensajes=\(batch.count)") }
        try await Task.sleep(for: .seconds(3))
        let observed = await silent.observation()
        #expect(observed.isEmpty, "La caché del SDK no llega a la interfaz")
        await silent.stop()
        // Las páginas exigen el servidor.
        trace.event("página sin servidor · inicio")
        var pageOutcome = "resuelta sin servidor"
        do throws(MessagingError) {
            _ = try await b.repository.page(in: cid, after: nil, limit: 10)
            Issue.record("Sin servidor, la página no debía resolverse desde la caché del SDK")
        } catch {
            trace.event("página sin servidor · error esperado \(String(reflecting: error))")
            pageOutcome = "rechazada (\(error))"
            #expect([.offline, .transient].contains(error))
        }
        // La caché propia sí está disponible sin red.
        let ownMessages = await ownCache.all(cid)
        #expect(ownMessages.count == 3)
        // Otra identidad en el mismo dispositivo (otra carpeta) no ve nada, aunque la caché del SDK sí lo tenga.
        let otherIdentity = try LocalMessagingStorage.directory(for: a.id, root: b.directory.deletingLastPathComponent())
        let foreign = ConversationSynchronizer(conversation: cid, repository: b.repository, cache: FileMessageCache(identityDirectory: otherIdentity))
        let foreignMessages = await foreign.cached()
        #expect(foreignMessages.isEmpty)
        try await trace.step("B con red (forward)") { try await b.set(.forward) }
        print("EVIDENCIA C3 aislamiento: sin red, a los 3 s → \(observed) · página \(pageOutcome) · caché propia \(ownMessages.count) mensajes · otra identidad \(foreignMessages.count)")
    }
}

/// `FirestoreMessageRepository` con comportamientos programables en `store` (pérdida y retraso de respuestas).
final class FirestoreScripted: MessageRepository {
    let base: FirestoreMessageRepository
    private let script = Mutex<[ScriptedMessageBehavior]>([])
    private let recorded = Mutex<[MessageID]>([])
    /// I-2 · traza opcional (solo medidas): no cambia el comportamiento.
    private let trace: I2Trace?

    init(_ base: FirestoreMessageRepository, trace: I2Trace? = nil) { self.base = base; self.trace = trace }
    func then(_ behaviors: ScriptedMessageBehavior...) { script.withLock { $0 += behaviors } }
    var calls: [MessageID] { recorded.withLock { $0 } }

    func store(_ message: OutgoingMessage) async throws(MessagingError) -> StoreReceipt {
        let n = recorded.withLock { ids -> Int in ids.append(message.id); return ids.count }
        let behavior = script.withLock({ $0.isEmpty ? ScriptedMessageBehavior.pass : $0.removeFirst() })
        trace?.event("llamada \(n) · inicio · id=…\(String("\(message.id)".suffix(6))) · \(behavior.label)")
        switch behavior {
        case .pass:
            return try await serverStore(message, n)
        case .storeThenFail(let error):
            _ = try await serverStore(message, n)
            throw error
        case .delayResult(let delay):
            let receipt = try await serverStore(message, n)
            try? await Task.sleep(for: delay)
            return receipt
        case .hold(let gate):
            // La transacción real empieza cuando la prueba abre la compuerta (sigue «viva» hasta entonces).
            await gate.wait()
            trace?.event("llamada \(n) · compuerta abierta")
            return try await serverStore(message, n)
        }
    }

    /// Transacción real contra el emulador, con su duración en la traza.
    private func serverStore(_ message: OutgoingMessage, _ n: Int) async throws(MessagingError) -> StoreReceipt {
        guard let trace else { return try await base.store(message) }
        let started = trace.ms
        trace.event("llamada \(n) · servidor · inicio")
        do throws(MessagingError) {
            let receipt = try await base.store(message)
            trace.event("llamada \(n) · servidor · fin correcto en \(trace.ms - started) ms · \(receipt)")
            return receipt
        } catch {
            trace.event("llamada \(n) · servidor · error en \(trace.ms - started) ms · \(error)")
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

enum ScriptedMessageBehavior: Sendable {
    case pass
    case storeThenFail(MessagingError)
    case delayResult(Duration)
    case hold(IntegrationGate)

    var label: String {
        switch self {
        case .pass: "pasa"
        case .storeThenFail(let error): "guarda y falla (\(error))"
        case .delayResult(let delay): "resultado retrasado \(delay)"
        case .hold: "retenida hasta abrir su compuerta"
        }
    }
}

/// Compuerta que la prueba abre para que una transacción retenida llegue al servidor.
final class IntegrationGate: Sendable {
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

/// Registra cada estado publicado de un mensaje.
actor StateRecorder {
    private(set) var history: [MessageID: [OutgoingState]] = [:]
    func record(_ entries: [OutboxEntry]) {
        for entry in entries where history[entry.id]?.last != entry.state { history[entry.id, default: []].append(entry.state) }
    }
}
