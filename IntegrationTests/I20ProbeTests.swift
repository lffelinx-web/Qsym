#if QSYM_I20_PROBES
@preconcurrency import FirebaseCore
@preconcurrency import FirebaseFirestore
import Foundation
import Testing
@testable import QSymIdentity
@testable import QSymInfrastructure

/// I-20 · Sondas P-MUTEX, P-AUTH, P-TXN y P-CANCEL, y calibración de M1 (K3-011, Pista A).
///
/// - Solo se compilan con `QSYM_I20_PROBES` (como R3/R4 de I-3 con `QSYM_I3_LOAD_TESTS`): la suite
///   normal no las contiene, así que no cambian las 308 pruebas ni cuentan como omitidas.
/// - Aun compiladas, solo se ejecutan con `QSYM_I20_PROBE_RUN=1` (sondas) o `QSYM_I20_WIDTH_RUN=1`
///   (calibración); el script las lanza en su propio proceso y con un emulador nuevo.
/// - No modifican QSymKit: usan la API existente (`@testable`) y Firebase tal como está.
/// - Cada operación de red tiene un LÍMITE EXTERNO (`I20Race`) que devuelve aunque la operación no
///   atienda la cancelación; cada sonda libera proxies, sesiones y apps al terminar.
/// - P-MUTEX mide el tiempo TOTAL de `makeIsolatedEmulatorServices` (espera + inicialización). La
///   espera se ESTIMA comparando niveles de N; no es una medida directa del Mutex.
enum I20Probe {
    static var isEnabled: Bool {
        Integration.isEnabled && ProcessInfo.processInfo.environment["QSYM_I20_PROBE_RUN"] == "1"
    }

    static var widthEnabled: Bool { ProcessInfo.processInfo.environment["QSYM_I20_WIDTH_RUN"] == "1" }

    static let levels = [1, 4, 12]
    static let operationLimit: Duration = .seconds(90)

    struct SetupFailed: Error {}

    static func endpoint() throws -> EmulatorEndpoint {
        let env = try BackendConfigurationResolver.resolve(
            environment: ["QSYM_BACKEND": "emulator"].merging(ProcessInfo.processInfo.environment) { own, _ in own },
            googleServiceInfoURL: nil
        )
        guard case .emulator(let endpoint) = env else { throw SetupFailed() }
        return endpoint
    }

    static func uniqueName(_ prefix: String) -> String { "i20\(prefix)\(UUID().uuidString.prefix(8))" }

    /// Apps creadas por las sondas: se borran al final (con límite externo). Una app que ya no existe
    /// cuenta como liberada; una que no se pudo borrar o cuyo borrado agotó el plazo, no.
    static func deleteApps(_ names: [String]) async -> (deleted: Int, missing: Int, failed: Int, timedOut: Int) {
        var deleted = 0, missing = 0, failed = 0, timedOut = 0
        for name in names {
            guard let app = FirebaseApp.app(name: name) else { missing += 1; continue }
            let outcome = await I20Race.run(limit: .seconds(10)) { await app.delete() }
            switch outcome.state {
            case .timedOut: timedOut += 1
            case .completed where outcome.value == true: deleted += 1
            default: failed += 1
            }
        }
        return (deleted, missing, failed, timedOut)
    }

    /// Limpieza verificada (OBS-A2L-04). Confirmada solo si: ninguna operación lanzada con límite
    /// externo sigue viva, todas las sesiones están cerradas, todas las apps están liberadas y, si hay
    /// proxies, sus listeners están liberados. Una ejecución sin limpieza confirmada no es válida.
    struct Cleanup {
        var pending = 0, sessionsOpen = 0, listenersLive = 0
        var apps: (deleted: Int, missing: Int, failed: Int, timedOut: Int) = (0, 0, 0, 0)
        var appsTotal = 0
        /// Estado final, leído después de borrar las apps (K3-013): operaciones aún vivas y apps que
        /// siguen registradas en Firebase.
        var pendingFinal = 0, appsRemaining = 0

        var confirmed: Bool {
            pending == 0 && sessionsOpen == 0 && listenersLive == 0 && apps.failed == 0 && apps.timedOut == 0
                && apps.deleted + apps.missing == appsTotal && pendingFinal == 0 && appsRemaining == 0
        }

        var fields: [(StaticString, I20.Value)] {
            [("pending_operations", .int(pending)), ("sessions_open", .int(sessionsOpen)), ("listeners_live", .int(listenersLive)),
             ("apps_total", .int(appsTotal)), ("apps_deleted", .int(apps.deleted)), ("apps_missing", .int(apps.missing)),
             ("apps_failed", .int(apps.failed)), ("apps_timed_out", .int(apps.timedOut)),
             ("pending_final", .int(pendingFinal)), ("apps_remaining", .int(appsRemaining)), ("confirmed", .bool(confirmed))]
        }
    }

    /// Espera (acotado) a que terminen las operaciones pendientes, cierra sesiones y las comprueba
    /// después del drenaje (un inicio de sesión tardío no puede reabrir una sesión sin que se cuente),
    /// borra las apps y verifica el estado final de los recursos (K3-013).
    static func cleanUp(_ clients: [FirebaseServices], appNames: [String], listenersLive: Int = 0) async -> Cleanup {
        var cleanup = Cleanup()
        cleanup.pending = await I20Race.drain(limit: .seconds(30))
        for client in clients { try? client.auth.signOut() }
        cleanup.sessionsOpen = clients.filter { $0.auth.currentUser != nil }.count
        cleanup.listenersLive = listenersLive
        cleanup.appsTotal = appNames.count
        cleanup.apps = await deleteApps(appNames)
        cleanup.pendingFinal = I20Race.outstanding.inFlight
        cleanup.appsRemaining = appNames.filter { FirebaseApp.app(name: $0) != nil }.count
        return cleanup
    }

    static func emitCleanup(_ probe: StaticString, _ cleanup: Cleanup) {
        var fields: [(StaticString, I20.Value)] = [("probe", .fixed(probe))]
        fields += cleanup.fields
        I20.emit("probe_cleanup", fields)
    }

    /// Transacción con la misma forma que la de `createIdentity` (3 lecturas y 3 escrituras sobre
    /// `accounts`, `usernames` y `profiles`, válida para las reglas). Cuenta las veces que Firestore
    /// ejecuta el bloque (reintentos por contención).
    static func creationLikeTransaction(_ services: FirebaseServices, id: String, attempts: I20Counter) async throws -> Bool {
        guard let uid = services.auth.currentUser?.uid else { throw SetupFailed() }
        let username = try Clients.username("tx").rawValue
        let db = services.firestore
        let accountRef = db.collection(FirestoreIdentitySchema.accounts).document(uid)
        let usernameRef = db.collection(FirestoreIdentitySchema.usernames).document(username)
        let profileRef = db.collection(FirestoreIdentitySchema.profiles).document(id)
        let result = try await db.runTransaction { transaction, errorPointer -> Any? in
            attempts.increment()
            do {
                _ = try transaction.getDocument(accountRef)
                _ = try transaction.getDocument(usernameRef)
                _ = try transaction.getDocument(profileRef)
                let createdAt = FieldValue.serverTimestamp()
                transaction.setData(["qsymId": id, "createdAt": createdAt], forDocument: accountRef)
                transaction.setData(["qsymId": id, "username": username, "displayName": "I20 probe", "createdAt": createdAt],
                                    forDocument: profileRef)
                transaction.setData(["qsymId": id], forDocument: usernameRef)
                return id
            } catch let error as NSError {
                errorPointer?.pointee = error
                return nil
            }
        }
        return (result as? String) == id
    }

    static func stats(_ values: [Int]) -> [(StaticString, I20.Value)] {
        let sorted = values.sorted()
        guard let first = sorted.first, let last = sorted.last else { return [("n", .int(0))] }
        return [("n", .int(sorted.count)), ("min_ms", .int(first)), ("p50_ms", .int(sorted[sorted.count / 2])), ("max_ms", .int(last))]
    }

    enum CancelKind: CaseIterable, Sendable {
        case auth, transaction, read

        var label: StaticString {
            switch self {
            case .auth: "auth.signInAnonymously"
            case .transaction: "firestore.runTransaction"
            case .read: "firestore.getDocument.server"
            }
        }
    }

    /// P-CANCEL para una operación: proxy en `blackhole` desde el principio, cancelación a los 2 s,
    /// espera acotada a 15 s del retorno, reapertura (`forward`) y espera acotada a 30 s de una
    /// finalización tardía y de su efecto. Limpieza garantizada al final, ocurra lo que ocurra.
    @discardableResult
    static func cancellation(_ kind: CancelKind) async -> Bool {
        var fields: [(StaticString, I20.Value)] = [("op", .fixed(kind.label))]
        let ledger = LiveListenerCount()
        var proxies: [TCPToggleProxy] = []
        var appNames: [String] = []
        var pending: Task<Bool, any Error>?
        var services: FirebaseServices?
        var measured = false
        do {
            let authProxy = try await TCPToggleProxy.start(targetPort: 9099, ledger: ledger)
            proxies.append(authProxy)
            let storeProxy = try await TCPToggleProxy.start(targetPort: 8080, ledger: ledger)
            proxies.append(storeProxy)
            let endpoint = EmulatorEndpoint(host: "127.0.0.1", authPort: Int(authProxy.port), firestorePort: Int(storeProxy.port),
                                            projectID: "demo-qsym")
            let name = uniqueName("c")
            appNames.append(name)
            let client = FirebaseBootstrap.makeIsolatedEmulatorServices(name: name, endpoint: endpoint)
            services = client
            try client.auth.signOut()
            let docID = try QSymIDGenerator().next().rawValue

            switch kind {
            case .auth:
                try await authProxy.setMode(.blackhole)
            case .transaction, .read:
                let signIn = await I20Race.run(limit: operationLimit) { _ = try await client.auth.signInAnonymously(); return true }
                guard signIn.succeeded else {
                    fields.append(("setup", .tag("signin " + signIn.tag)))
                    throw SetupFailed()
                }
                // Cliente nuevo: Firestore aún no ha conectado, así que su primera conexión queda «muda».
                try await storeProxy.setMode(.blackhole)
            }

            let task: Task<Bool, any Error>
            switch kind {
            case .auth:
                task = Task { _ = try await client.auth.signInAnonymously(); return true }
            case .transaction:
                task = Task { try await creationLikeTransaction(client, id: docID, attempts: I20Counter()) }
            case .read:
                task = Task {
                    _ = try await client.firestore.collection(FirestoreIdentitySchema.profiles).document(docID).getDocument(source: .server)
                    return true
                }
            }
            pending = task

            let early = await I20Race.run(limit: .seconds(2)) { try await task.value }
            fields.append(("hung_before_cancel", .bool(!early.finished)))
            if early.finished {
                // La operación terminó antes de cancelarla: la sonda no midió una cancelación.
                fields.append(("early_result", .tag(early.tag)))
                fields.append(("cancel_outcome", .fixed("finished_before_cancel")))
            } else {
                task.cancel()
                let afterCancel = await I20Race.run(limit: .seconds(15)) { try await task.value }
                // Plazo agotado ≠ cancelación efectiva ≠ operación completada pese a la cancelación.
                let cancelOutcome: StaticString = switch afterCancel.state {
                case .cancelled: "cancelled"
                case .timedOut: "timed_out"
                case .completed: "completed_despite_cancel"
                case .failed: "failed_other"
                }
                measured = true
                fields.append(("cancel_outcome", .fixed(cancelOutcome)))
                fields.append(("returned_after_cancel", .bool(afterCancel.finished)))
                fields.append(("cancel_return_ms", .int(afterCancel.finished ? afterCancel.ms : -1)))
                fields.append(("cancel_result", .tag(afterCancel.tag)))
                fields.append(("cancel_honored_1s", .bool(afterCancel.state == .cancelled && afterCancel.ms <= 1000)))

                try await authProxy.setMode(.forward)
                try await storeProxy.setMode(.forward)
                if !afterCancel.finished {
                    let late = await I20Race.run(limit: .seconds(30)) { try await task.value }
                    fields.append(("late_finished", .bool(late.finished)))
                    fields.append(("late_state", .fixed(late.state.label)))
                    fields.append(("late_result", .tag(late.tag)))
                }
                switch kind {
                case .auth:
                    fields.append(("late_effect_session", .bool(client.auth.currentUser != nil)))
                case .transaction:
                    let profiles = await I20Race.run(limit: .seconds(15)) { try await EmulatorAdmin.documents("profiles").map(\.id) }
                    fields.append(("late_effect_check", .tag(profiles.tag)))
                    fields.append(("late_effect_written", .bool(profiles.value?.contains(docID) ?? false)))
                case .read:
                    break
                }
            }
        } catch {
            fields.append(("error", .tag(I20.tag(error))))
        }

        // Limpieza verificada (condición 5 y OBS-A2L-04): se espera a la tarea cancelada y a todas
        // las carreras pendientes; los proxies se reabren antes para que nada quede retenido en ellos.
        pending?.cancel()
        for proxy in proxies { try? await proxy.setMode(.forward) }
        if let pending {
            let settled = await I20Race.run(limit: .seconds(30)) { try await pending.value }
            fields.append(("pending_task_state", .fixed(settled.state.label)))
        }
        for proxy in proxies { proxy.stop() }
        let release = await TCPToggleProxyTests.awaitRelease(ledger)
        let cleanup = await cleanUp(services.map { [$0] } ?? [], appNames: appNames, listenersLive: release.live)
        fields.append(("measured", .bool(measured)))
        fields.append(("cleanup_confirmed", .bool(cleanup.confirmed)))
        fields += cleanup.fields
        // Válida solo si midió una cancelación y la limpieza está confirmada.
        fields.append(("valid", .bool(measured && cleanup.confirmed)))
        I20.emit("probe_cancel", fields)
        return measured && cleanup.confirmed
    }
}

@Suite("I-20 · Sondas P-MUTEX, P-AUTH, P-TXN y P-CANCEL (emulador)", .serialized, .enabled(if: I20Probe.isEnabled), .i20)
struct I20ProbeTests {
    @Test("P-MUTEX · creación concurrente de apps aisladas, N = 1, 4 y 12 (tiempo total; la espera del Mutex se estima)",
          .timeLimit(.minutes(5)))
    func pMutex() async throws {
        let endpoint = try I20Probe.endpoint()
        var names: [String] = []
        for pass in 1...2 {
            for level in I20Probe.levels {
                let batch = (0..<level).map { _ in I20Probe.uniqueName("m") }
                names += batch
                let inside = I20Counter()
                let wallStart = I20.clock.now
                let durations = await withTaskGroup(of: Int.self) { group in
                    for name in batch {
                        group.addTask {
                            inside.enter()
                            let start = I20.clock.now
                            _ = FirebaseBootstrap.makeIsolatedEmulatorServices(name: name, endpoint: endpoint)
                            let elapsed = I20.ms(I20.clock.now - start)
                            inside.leave()
                            return elapsed
                        }
                    }
                    var all: [Int] = []
                    for await value in group { all.append(value) }
                    return all
                }
                for value in durations {
                    I20.emit("probe_mutex_call", ["level": .int(level), "round": .int(pass), "ms": .int(value)])
                }
                var summary: [(StaticString, I20.Value)] = [
                    ("level", .int(level)), ("round", .int(pass)), ("wall_ms", .int(I20.ms(I20.clock.now - wallStart))),
                    ("effective_peak", .int(inside.peak)), ("measure", .fixed("factory_total_wait_plus_init_estimate_not_direct_mutex")),
                ]
                summary += I20Probe.stats(durations)
                I20.emit("probe_mutex", summary)
                #expect(durations.count == level)
            }
        }
        let cleanup = await I20Probe.cleanUp([], appNames: names)
        I20Probe.emitCleanup("P-MUTEX", cleanup)
        #expect(cleanup.confirmed, "P-MUTEX: limpieza no confirmada")
    }

    @Test("P-AUTH · signInAnonymously concurrente, N = 1, 4 y 12, con límite externo", .timeLimit(.minutes(8)))
    func pAuth() async throws {
        let endpoint = try I20Probe.endpoint()
        var names: [String] = []
        var everyClient: [FirebaseServices] = []
        for level in I20Probe.levels {
            var clients: [FirebaseServices] = []
            for _ in 0..<level {
                let name = I20Probe.uniqueName("a")
                names.append(name)
                let client = FirebaseBootstrap.makeIsolatedEmulatorServices(name: name, endpoint: endpoint)
                try client.auth.signOut()
                clients.append(client)
                everyClient.append(client)
            }
            let inside = I20Counter()
            let results = await withTaskGroup(of: I20Race.Outcome<Bool>.self) { group in
                for client in clients {
                    group.addTask {
                        inside.enter()
                        defer { inside.leave() }
                        return await I20Race.run(limit: I20Probe.operationLimit) { _ = try await client.auth.signInAnonymously(); return true }
                    }
                }
                var all: [I20Race.Outcome<Bool>] = []
                for await value in group { all.append(value) }
                return all
            }
            for result in results {
                I20.emit("probe_auth_call", ["level": .int(level), "ms": .int(result.ms), "result": .tag(result.tag)])
            }
            var summary: [(StaticString, I20.Value)] = [
                ("level", .int(level)), ("effective_peak", .int(inside.peak)),
                ("ok", .int(results.filter { $0.succeeded }.count)), ("limit_reached", .int(results.filter { !$0.finished }.count)),
            ]
            summary += I20Probe.stats(results.map { $0.ms })
            I20.emit("probe_auth", summary)
            for client in clients { try? client.auth.signOut() }
            #expect(results.count == level)
        }
        let cleanup = await I20Probe.cleanUp(everyClient, appNames: names)
        I20Probe.emitCleanup("P-AUTH", cleanup)
        #expect(cleanup.confirmed, "P-AUTH: limpieza no confirmada")
    }

    @Test("P-TXN · transacción con la forma de la de creación (3 lecturas, 3 escrituras), N = 1, 4 y 12", .timeLimit(.minutes(10)))
    func pTxn() async throws {
        let endpoint = try I20Probe.endpoint()
        var names: [String] = []
        var everyClient: [FirebaseServices] = []
        for level in I20Probe.levels {
            var clients: [FirebaseServices] = []
            for _ in 0..<level {
                let name = I20Probe.uniqueName("t")
                names.append(name)
                let client = FirebaseBootstrap.makeIsolatedEmulatorServices(name: name, endpoint: endpoint)
                try client.auth.signOut()
                // Preparación (fuera de la medida): sesión anónima antes de la transacción.
                let signIn = await I20Race.run(limit: I20Probe.operationLimit) { _ = try await client.auth.signInAnonymously(); return true }
                I20.emit("probe_txn_setup", ["level": .int(level), "signin_ms": .int(signIn.ms), "result": .tag(signIn.tag)])
                everyClient.append(client)
                if signIn.succeeded { clients.append(client) }
            }
            let inside = I20Counter()
            typealias Attempt = (outcome: I20Race.Outcome<Bool>, attempts: Int)
            let results = await withTaskGroup(of: Attempt.self) { group in
                for client in clients {
                    group.addTask {
                        let attempts = I20Counter()
                        inside.enter()
                        defer { inside.leave() }
                        let id = (try? QSymIDGenerator().next().rawValue) ?? ""
                        let outcome = await I20Race.run(limit: I20Probe.operationLimit) {
                            try await I20Probe.creationLikeTransaction(client, id: id, attempts: attempts)
                        }
                        return (outcome: outcome, attempts: attempts.count)
                    }
                }
                var all: [Attempt] = []
                for await value in group { all.append(value) }
                return all
            }
            for (result, attempts) in results {
                I20.emit("probe_txn_call", ["level": .int(level), "ms": .int(result.ms), "attempts": .int(attempts), "result": .tag(result.tag)])
            }
            var summary: [(StaticString, I20.Value)] = [
                ("level", .int(level)), ("clients", .int(clients.count)), ("effective_peak", .int(inside.peak)),
                ("ok", .int(results.filter { $0.outcome.value == true }.count)),
                ("limit_reached", .int(results.filter { !$0.outcome.finished }.count)),
                ("max_attempts", .int(results.map { $0.attempts }.max() ?? 0)),
            ]
            summary += I20Probe.stats(results.map { $0.outcome.ms })
            I20.emit("probe_txn", summary)
            for client in clients { try? client.auth.signOut() }
            #expect(clients.count == level, "Todas las sesiones de preparación deben existir")
        }
        let cleanup = await I20Probe.cleanUp(everyClient, appNames: names)
        I20Probe.emitCleanup("P-TXN", cleanup)
        #expect(cleanup.confirmed, "P-TXN: limpieza no confirmada")
    }

    @Test("P-CANCEL · cancelación efectiva y finalización tardía, con límite externo y limpieza", .timeLimit(.minutes(6)))
    func pCancel() async throws {
        for kind in I20Probe.CancelKind.allCases {
            let valid = await I20Probe.cancellation(kind)
            #expect(valid, "P-CANCEL \(kind.label): sin cancelación medida o sin limpieza confirmada")
        }
    }
}

/// Calibración de M1: 8 casos independientes de 1,5 s. Con `SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH=4`
/// el pico efectivo debe ser ≤ 4; sin la variable, > 4. El pico lo mide el rasgo `.i20`.
@Suite("I-20 · Calibración de M1 (ancho de paralelización de Swift Testing)", .enabled(if: I20Probe.widthEnabled), .i20)
struct I20WidthCalibrationTests {
    @Test("Casos independientes en paralelo: el pico efectivo los delata", arguments: 0..<8)
    func independentCase(_ index: Int) async throws {
        try await Task.sleep(for: .milliseconds(1500))
        #expect(index >= 0)
    }
}
#endif
