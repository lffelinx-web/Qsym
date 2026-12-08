import QSymCore
import QSymIdentity

/// Adapta un `IdentityRepository` al contrato `IdentityProviding` del 001-A.
/// El cierre de sesión no se ofrece: sin recuperación de cuentas sería irreversible.
public struct IdentitySessionProvider: IdentityProviding {
    private let repository: any IdentityRepository

    public init(repository: any IdentityRepository) {
        self.repository = repository
    }

    public func authenticationState() async -> AuthenticationState {
        guard case .identity(let profile)? = try? await repository.restoreSession() else { return .signedOut }
        return .signedIn(IdentitySession(user: profile.userProfile, startedAt: profile.createdAt ?? .distantPast))
    }

    public func signOut() async throws {
        throw QSymError.notImplemented(feature: "Cierre de sesión (sin recuperación de cuentas)")
    }
}
