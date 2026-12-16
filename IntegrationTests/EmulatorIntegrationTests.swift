import FirebaseCore
import FirebaseFirestore
import Foundation
import Testing
import QSymCore
@testable import QSymInfrastructure

/// Pruebas de integración contra Firebase Emulator Suite.
/// Se activan con `QSYM_INTEGRATION=1` (en CI: `TEST_RUNNER_QSYM_INTEGRATION=1`).
/// En CI, una prueba omitida hace fallar el job (ver scripts/ci/summarize-tests.sh).
/// Se ejecutan alojadas en QSymIntegrationHost: Firebase Auth necesita el llavero.
enum Integration {
    static var isEnabled: Bool {
        ProcessInfo.processInfo.environment["QSYM_INTEGRATION"] == "1"
    }

    static func services() throws -> FirebaseServices {
        let env = try BackendConfigurationResolver.resolve(
            environment: ["QSYM_BACKEND": "emulator"].merging(ProcessInfo.processInfo.environment) { own, _ in own },
            googleServiceInfoURL: nil
        )
        return try FirebaseBootstrap.configure(env)
    }

    /// Espera a que el cliente por defecto llegue al emulador (hasta 90 s, sondeando cada 2 s).
    /// En CI, la primera conexión puede coincidir con el arranque en frío de otros paquetes
    /// de pruebas contra el mismo emulador (informe 001-B3, error 5). Un sondeo aislado de 8 s
    /// dejaba el cliente «sin conexión» y la siguiente lectura fallaba con `unavailable`.
    static func awaitFirestoreReachable() async -> ConnectivityStatus {
        guard let services = try? services() else { return .unreachable(reason: "sin configuración del emulador") }
        let probe = FirestoreConnectivityProbe(services: services, timeout: .seconds(8))
        var status = await probe.check()
        let deadline = ContinuousClock.now + .seconds(90)
        while status != .reachable, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .seconds(2))
            status = await probe.check()
        }
        return status
    }
}

@Suite("Firebase Emulator (integración)", .serialized, .enabled(if: Integration.isEnabled), .i20)
struct EmulatorIntegrationTests {
    @Test("Configurar dos veces con el mismo entorno devuelve la misma instancia")
    func idempotentBootstrap() throws {
        let a = try Integration.services()
        let b = try Integration.services()
        #expect(a === b)
        #expect(throws: BackendConfigurationError.conflictingConfiguration) {
            try FirebaseBootstrap.configure(.emulator(EmulatorEndpoint(projectID: "demo-other")))
        }
    }

    @Test("Auth emulator: sesión anónima, persistencia en proceso y cierre")
    func anonymousAuthRoundTrip() async throws {
        let gateway = FirebaseAnonymousAuthGateway(services: try Integration.services())
        try gateway.signOut()
        #expect(gateway.currentFirebaseUID() == nil)

        let uid = try await gateway.signInAnonymously()
        #expect(!uid.isEmpty)
        #expect(gateway.currentFirebaseUID() == uid)

        try gateway.signOut()
        #expect(gateway.currentFirebaseUID() == nil)
    }

    @Test("La sonda de conectividad obtiene respuesta real del emulador")
    func probeReachable() async throws {
        #expect(await Integration.awaitFirestoreReachable() == .reachable)
    }

    @Test("La sonda informa sin conexión ante un puerto sin servidor")
    func probeUnreachable() async throws {
        // Instancia de Firestore independiente apuntando a un puerto cerrado.
        let services = try Integration.services()
        let app = try #require(FirebaseApp.app())
        let isolated = Firestore.firestore(app: app, database: "qsym-unreachable-probe")
        let settings = isolated.settings
        settings.host = "127.0.0.1:1"
        settings.isSSLEnabled = false
        settings.cacheSettings = MemoryCacheSettings()
        isolated.settings = settings
        let probe = FirestoreConnectivityProbe(
            services: FirebaseServices(environment: services.environment, auth: services.auth, firestore: isolated),
            timeout: .seconds(5)
        )
        guard case .unreachable = await probe.check() else {
            Issue.record("Un servidor inexistente no puede considerarse accesible")
            return
        }
    }

    @Test("Reglas: lectura sin autenticar denegada")
    func unauthenticatedReadDenied() async throws {
        #expect(await Integration.awaitFirestoreReachable() == .reachable, "El emulador debe estar accesible antes de comprobar reglas")
        let services = try Integration.services()
        try FirebaseAnonymousAuthGateway(services: services).signOut()
        await expectPermissionDenied {
            _ = try await services.firestore.collection("profiles").document("anyone").getDocument(source: .server)
        }
    }

    @Test("Reglas: escritura sin autenticar denegada")
    func unauthenticatedWriteDenied() async throws {
        let services = try Integration.services()
        try FirebaseAnonymousAuthGateway(services: services).signOut()
        await expectPermissionDenied {
            try await services.firestore.collection("profiles").document("anyone").setData(["displayName": "x"])
        }
    }

    @Test("Reglas: un usuario autenticado no puede escribir datos arbitrarios ni leer colecciones no autorizadas")
    func authenticatedWriteDenied() async throws {
        #expect(await Integration.awaitFirestoreReachable() == .reachable, "El emulador debe estar accesible antes de comprobar reglas")
        let services = try Integration.services()
        let gateway = FirebaseAnonymousAuthGateway(services: services)
        let uid = try await gateway.signInAnonymously()
        defer { try? gateway.signOut() }
        await expectPermissionDenied {
            try await services.firestore.collection("profiles").document(uid).setData(["displayName": "x"])
        }
        // 001-B2: profiles/ es legible con sesión por diseño; la denegación por defecto se comprueba en otra colección.
        await expectPermissionDenied {
            _ = try await services.firestore.collection("private").document(uid).getDocument(source: .server)
        }
    }

    private func expectPermissionDenied(_ operation: () async throws -> Void) async {
        do {
            try await operation()
            Issue.record("La operación debía ser rechazada por las reglas")
        } catch {
            let nsError = error as NSError
            #expect(nsError.domain == FirestoreErrorDomain)
            #expect(nsError.code == FirestoreErrorCode.Code.permissionDenied.rawValue, "\(nsError)")
        }
    }
}
