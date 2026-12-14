import Foundation
import Testing
import QSymCore
import QSymIdentity
import QSymMessaging
@testable import QSymInfrastructure

@Suite("Infrastructure")
struct InfrastructureTests {
    private let alice = UserID("alice")
    @Test("El entorno local usa backend local y Firebase requiere configuración")
    func localEnvironment() async {
        let env = QSymEnvironment.local()
        #expect(env.backend == .local)
        #expect(env.connectivity == nil)
        #expect(BackendKind.local.requiresConfiguration == false)
        #expect(BackendKind.firebase.requiresConfiguration)
        #expect(await env.identity.authenticationState() == .signedOut)
    }

    @Test("signOut deja la identidad sin sesión")
    func signOut() async throws {
        let session = IdentitySession(user: UserProfile(id: alice, displayName: "Alice"), startedAt: .now)
        let provider = LocalIdentityProvider(initialState: .signedIn(session))
        #expect(await provider.authenticationState().isSignedIn)
        try await provider.signOut()
        #expect(await provider.authenticationState() == .signedOut)
    }

}
