import Observation
import QSymCore
import QSymIdentity

/// ViewModel de la pantalla inicial provisional.
/// Depende únicamente del contrato `IdentityProviding`.
@MainActor
@Observable
public final class WelcomeViewModel {
    public enum State: Equatable {
        case idle
        case loading
        case ready(sessionDescription: String)
    }

    public private(set) var state: State = .idle
    public let backendName: String
    public let title = QSymBrand.name
    public let subtitle = QSymBrand.fullName
    public let motto = QSymBrand.motto

    private let identity: any IdentityProviding

    public init(identity: any IdentityProviding, backendName: String) {
        self.identity = identity
        self.backendName = backendName
    }

    /// Consulta el estado de identidad. Idempotente.
    public func load() async {
        guard state != .loading else { return }
        state = .loading
        let auth = await identity.authenticationState()
        switch auth {
        case .signedOut:
            state = .ready(sessionDescription: "Sin sesión")
        case .signedIn(let session):
            state = .ready(sessionDescription: session.user.displayName)
        }
    }
}
