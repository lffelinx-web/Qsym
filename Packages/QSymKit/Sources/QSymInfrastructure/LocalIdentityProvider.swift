import QSymCore
import QSymIdentity

/// Proveedor de identidad local para desarrollo y pruebas.
/// No autentica a nadie: solo conserva en memoria un estado inyectado.
public actor LocalIdentityProvider: IdentityProviding {
    private var state: AuthenticationState

    public init(initialState: AuthenticationState = .signedOut) {
        self.state = initialState
    }

    public func authenticationState() async -> AuthenticationState {
        state
    }

    public func signOut() async throws {
        state = .signedOut
    }
}
