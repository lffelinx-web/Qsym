import Testing
import QSymCore
import QSymMessaging
@testable import QSymInfrastructure

@Suite("Entornos Firebase sin servidor")
struct FirebaseEnvironmentTests {
    @Test("La identidad pendiente no simula sesión ni permite cerrar sesión")
    func pendingIdentity() async {
        let provider = PendingIdentityProvider()
        #expect(await provider.authenticationState() == .signedOut)
        await #expect(throws: QSymError.self) { try await provider.signOut() }
    }

    @Test("La mensajería no disponible falla explícitamente")
    func unavailableMessaging() async {
        let store = UnavailableMessageStore()
        await #expect(throws: QSymError.notImplemented(feature: "Mensajería")) {
            try await store.conversations(for: UserID("u"))
        }
    }

    @Test("El entorno local no configura Firebase")
    func localDoesNotUseFirebase() throws {
        let env = try QSymEnvironment.make(.local)
        #expect(env.backend == .local)
        #expect(env.connectivity == nil)
        #expect(throws: BackendConfigurationError.self) { try FirebaseBootstrap.configure(.local) }
    }
}
