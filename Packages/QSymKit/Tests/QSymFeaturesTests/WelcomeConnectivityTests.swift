import Testing
import QSymCore
import QSymIdentity
@testable import QSymFeatures

private struct SignedOut: IdentityProviding {
    func authenticationState() async -> AuthenticationState { .signedOut }
    func signOut() async throws {}
}

private struct FixedConnectivity: ConnectivityChecking {
    let status: ConnectivityStatus
    func check() async -> ConnectivityStatus { status }
}

@MainActor
@Suite("WelcomeViewModel · conectividad")
struct WelcomeConnectivityTests {
    @Test("Sin comprobador, la conexión no aplica")
    func noChecker() async {
        let vm = WelcomeViewModel(identity: SignedOut(), backendName: "Local")
        #expect(vm.connection == .notApplicable)
        await vm.load()
        #expect(vm.connection == .notApplicable)
    }

    @Test("Con comprobador, el estado inicial es 'comprobando', nunca 'accesible'")
    func initialIsChecking() {
        let vm = WelcomeViewModel(identity: SignedOut(), backendName: "Firebase", connectivity: FixedConnectivity(status: .reachable))
        #expect(vm.connection == .checking)
    }

    @Test("Refleja el resultado real de la comprobación")
    func reflectsCheck() async {
        let up = WelcomeViewModel(identity: SignedOut(), backendName: "F", connectivity: FixedConnectivity(status: .reachable))
        await up.load()
        #expect(up.connection == .reachable)

        let down = WelcomeViewModel(identity: SignedOut(), backendName: "F", connectivity: FixedConnectivity(status: .unreachable(reason: "sin red")))
        await down.load()
        #expect(down.connection == .unreachable(reason: "sin red"))
    }
}
