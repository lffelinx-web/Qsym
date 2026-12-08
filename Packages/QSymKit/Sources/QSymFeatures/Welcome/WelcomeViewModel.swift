import Observation
import QSymCore
import QSymIdentity

/// ViewModel de la pantalla inicial provisional.
/// Depende únicamente de contratos (`IdentityProviding`, `ConnectivityChecking`).
@MainActor
@Observable
public final class WelcomeViewModel {
    public enum State: Equatable {
        case idle
        case loading
        case ready(sessionDescription: String)
    }

    public enum ConnectionState: Equatable {
        case notApplicable
        case checking
        case reachable
        case unreachable(reason: String)
    }

    public private(set) var state: State = .idle
    public private(set) var connection: ConnectionState
    public let backendName: String
    public let title = QSymBrand.name
    public let subtitle = QSymBrand.fullName
    public let motto = QSymBrand.motto

    private let identity: any IdentityProviding
    private let connectivity: (any ConnectivityChecking)?

    public init(
        identity: any IdentityProviding,
        backendName: String,
        connectivity: (any ConnectivityChecking)? = nil
    ) {
        self.identity = identity
        self.backendName = backendName
        self.connectivity = connectivity
        self.connection = connectivity == nil ? .notApplicable : .checking
    }

    /// Consulta la identidad y, si procede, la conectividad real. Idempotente.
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
        await refreshConnectivity()
    }

    /// Repite la comprobación de conectividad.
    public func refreshConnectivity() async {
        guard let connectivity else {
            connection = .notApplicable
            return
        }
        connection = .checking
        switch await connectivity.check() {
        case .notApplicable: connection = .notApplicable
        case .reachable: connection = .reachable
        case .unreachable(let reason): connection = .unreachable(reason: reason)
        }
    }
}
