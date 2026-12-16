import Foundation
import QSymCore
import Testing
@testable import QSymIdentity
@testable import QSymInfrastructure

/// Interrupciones reales de la comunicación con el emulador mediante `TCPToggleProxy`.
@Suite("Interrupción y recuperación de red (emulador, proxy TCP real)", .serialized, .enabled(if: Integration.isEnabled), .i20)
struct NetworkInterruptionTests {
    struct ProxiedClient {
        let services: FirebaseServices
        let auth: TCPToggleProxy
        let firestore: TCPToggleProxy
        func set(_ mode: TCPToggleProxy.Mode) async throws { try await auth.setMode(mode); try await firestore.setMode(mode) }
    }

    private func proxied(_ name: String) async throws -> ProxiedClient {
        let authProxy = try await TCPToggleProxy.start(targetPort: 9099)
        let firestoreProxy = try await TCPToggleProxy.start(targetPort: 8080)
        let endpoint = EmulatorEndpoint(host: "127.0.0.1", authPort: Int(authProxy.port), firestorePort: Int(firestoreProxy.port), projectID: "demo-qsym")
        let services = I20.measureSync("factory.makeIsolated.total") { FirebaseBootstrap.makeIsolatedEmulatorServices(name: name, endpoint: endpoint) }
        try I20.measureSync("factory.signOut") { try services.auth.signOut() }
        return ProxiedClient(services: services, auth: authProxy, firestore: firestoreProxy)
    }

    private let patient = RetryPolicy(maxAttempts: 12, baseDelay: .seconds(1), multiplier: 2, maxDelay: .seconds(6), jitter: 0.1)

    @Test("Se distinguen servidor caído, tiempo agotado y permisos denegados")
    func errorTaxonomy() async throws {
        let c = try await proxied("netTaxonomy")
        // Creación con el tiempo máximo por defecto (arranque en frío); las consultas cortadas tienen su propio límite.
        let me = try await I20.measure("createIdentity.total") {
            try await FirebaseIdentityRepository(services: c.services).createIdentity(username: Clients.username("tax"), displayName: DisplayName("Tax"))
        }

        // Servidor «mudo»: un cliente nuevo cuya conexión se acepta pero nunca recibe respuesta.
        // (Si se corta una conexión ya establecida, Firestore detecta la caída al instante y la
        // clasifica como servidor no disponible; ese caso se prueba a continuación.)
        let mute = try await proxied("netTaxonomyMute")
        try await mute.set(.blackhole)
        await #expect(throws: IdentityError.timedOut, "El servidor acepta pero no responde") {
            try await FirebaseIdentityRepository(services: mute.services, operationTimeout: .seconds(4)).lookup(.qsymID(me.qsymID))
        }
        // Conexión establecida que se rechaza, con la red local disponible.
        try await c.set(.refuse)
        await #expect(throws: IdentityError.temporarilyUnavailable, "Conexión rechazada con red local disponible") {
            try await FirebaseIdentityRepository(services: c.services, operationTimeout: .seconds(20)).lookup(.qsymID(me.qsymID))
        }
        try await c.set(.forward)
        let anon = try Clients.make("netTaxonomyAnon")
        await #expect(throws: IdentityError.permissionDenied) {
            try await FirebaseIdentityRepository(services: anon).lookup(.qsymID(me.qsymID))
        }
        print("EVIDENCIA taxonomía: refuse→temporarilyUnavailable, blackhole→timedOut, sin sesión→permissionDenied")
    }

    @Test("Restauración durante un corte: nunca «sin sesión» ni formulario; recuperación al volver el servicio")
    func restoreDuringOutage() async throws {
        let c = try await proxied("netRestore")
        let created = try await FirebaseIdentityRepository(services: c.services).createIdentity(username: Clients.username("outage"), displayName: DisplayName("Outage"))
        let uid = c.services.auth.currentUser?.uid

        try await c.set(.refuse)
        let duringOutage: SessionRestoration?
        do {
            duringOutage = try await FirebaseIdentityRepository(services: c.services, operationTimeout: .seconds(4)).restoreSession()
        } catch {
            #expect([.offline, .timedOut, .temporarilyUnavailable].contains(error), "\(error)")
            duringOutage = nil
        }
        if let duringOutage {
            #expect(duringOutage == .cachedIdentity(created), "Solo se admite la identidad en caché")
        }
        #expect(c.services.auth.currentUser?.uid == uid, "La sesión no se cierra por errores de red")

        // El servicio vuelve 3 s después; la restauración resiliente lo espera.
        Task { try? await Task.sleep(for: .seconds(3)); await infraStep { try await c.set(.forward) } }
        // Mientras no haya servidor, la restauración puede devolver la caché; se repite hasta confirmar.
        let resilient = ResilientIdentityRepository(base: FirebaseIdentityRepository(services: c.services, operationTimeout: .seconds(4)), policy: patient)
        var recovered = try await resilient.restoreSession()
        for _ in 0..<25 where recovered != .identity(created) {
            try await Task.sleep(for: .seconds(2))
            recovered = try await resilient.restoreSession()
        }
        #expect(recovered == .identity(created))
        print("EVIDENCIA restauración: durante el corte=\(duringOutage.map { "\($0)" } ?? "error de conectividad"), tras recuperar=identity \(created.qsymID.formatted)")
    }

    @Test("Registro interrumpido en distintos momentos: siempre una sola identidad y una sola reserva")
    func interruptedRegistration() async throws {
        for (round, cutAfterMs) in [0, 60, 250].enumerated() {
            let c = try await proxied("netRegister\(round)")
            // Sesión anónima previa (como en un primer intento que sí llegó a autenticarse).
            _ = try await c.services.auth.signInAnonymously()
            let name = try Clients.username("cut")
            let repo = ResilientIdentityRepository(base: FirebaseIdentityRepository(services: c.services, operationTimeout: .seconds(5)), policy: patient)

            Task {
                try? await Task.sleep(for: .milliseconds(cutAfterMs))
                await infraStep { try await c.set(.refuse) }
                try? await Task.sleep(for: .seconds(3))
                await infraStep { try await c.set(.forward) }
            }
            let profile = try await repo.createIdentity(username: name, displayName: DisplayName("Cut \(round)"))
            let counts = try await EmulatorAdmin.counts(qsymId: profile.qsymID.rawValue, username: name.rawValue)
            #expect(counts.accounts == 1 && counts.profilesWithUsername == 1 && counts.reservations == 1, "Ronda \(round): \(counts)")
            print("EVIDENCIA registro cortado a \(cutAfterMs) ms: \(profile.qsymID.formatted) · asociaciones=\(counts.accounts) perfiles=\(counts.profilesWithUsername) reservas=\(counts.reservations)")
        }
    }

    @Test("Respuesta perdida tras confirmar: el reintento recupera la identidad sin duplicar")
    func lostResponseRecovered() async throws {
        let c = try await proxied("netLost")
        let name = try Clients.username("lost")
        let base = FirebaseIdentityRepository(services: c.services)
        // Primer intento: se confirma en el servidor, pero el cliente «no recibe» la respuesta.
        let original = try await base.createIdentity(username: name, displayName: DisplayName("Lost"))
        // El cliente, sin saber el resultado, reintenta el mismo registro.
        let retried = try await ResilientIdentityRepository(base: base, policy: patient).createIdentity(username: name, displayName: DisplayName("Lost"))
        #expect(retried == original)
        let counts = try await EmulatorAdmin.counts(qsymId: original.qsymID.rawValue, username: name.rawValue)
        #expect(counts.accounts == 1 && counts.profilesWithUsername == 1 && counts.reservations == 1, "\(counts)")
    }

    @Test("Sin acceso a Auth antes de tener sesión: no se crea nada y luego se recupera")
    func authOutageBeforeSession() async throws {
        let c = try await proxied("netAuthDown")
        try await c.set(.refuse)
        let name = try Clients.username("authdown")
        let short = RetryPolicy(maxAttempts: 3, baseDelay: .milliseconds(200), maxDelay: .milliseconds(400), jitter: 0)
        let repo = ResilientIdentityRepository(base: FirebaseIdentityRepository(services: c.services, operationTimeout: .seconds(4)), policy: short)
        do {
            _ = try await repo.createIdentity(username: name, displayName: DisplayName("Down"))
            Issue.record("No debía crearse con Auth caído")
        } catch {
            #expect([.temporarilyUnavailable, .timedOut, .offline].contains(error), "\(error)")
        }
        #expect(c.services.auth.currentUser == nil)
        let reservations = try await EmulatorAdmin.documents("usernames").filter { $0.id == name.rawValue }
        #expect(reservations.isEmpty)

        try await c.set(.forward)
        let profile = try await ResilientIdentityRepository(base: FirebaseIdentityRepository(services: c.services), policy: patient)
            .createIdentity(username: name, displayName: DisplayName("Down"))
        #expect(profile.username == name)
    }
}
