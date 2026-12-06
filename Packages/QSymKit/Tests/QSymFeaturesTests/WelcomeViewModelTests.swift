import Foundation
import Testing
import QSymCore
import QSymIdentity
@testable import QSymFeatures

private struct StubIdentity: IdentityProviding {
    let state: AuthenticationState
    func authenticationState() async -> AuthenticationState { state }
    func signOut() async throws {}
}

@MainActor
@Suite("WelcomeViewModel")
struct WelcomeViewModelTests {
    @Test("Estado inicial y textos de marca")
    func initial() {
        let vm = WelcomeViewModel(identity: StubIdentity(state: .signedOut), backendName: "Local")
        #expect(vm.state == .idle)
        #expect(vm.title == "QSym")
        #expect(vm.motto == "Connected by Design")
        #expect(vm.backendName == "Local")
    }

    @Test("Sin sesión muestra 'Sin sesión'")
    func signedOut() async {
        let vm = WelcomeViewModel(identity: StubIdentity(state: .signedOut), backendName: "Local")
        await vm.load()
        #expect(vm.state == .ready(sessionDescription: "Sin sesión"))
    }

    @Test("Con sesión muestra el nombre del usuario")
    func signedIn() async {
        let session = IdentitySession(user: UserProfile(id: UserID("u1"), displayName: "Ada"), startedAt: .now)
        let vm = WelcomeViewModel(identity: StubIdentity(state: .signedIn(session)), backendName: "Local")
        await vm.load()
        #expect(vm.state == .ready(sessionDescription: "Ada"))
    }
}
