import QSymCore
import QSymIdentity

/// Proveedor de identidad para los entornos Firebase durante el Sprint 001-B1.
///
/// Todavía no existen identidades QSym (llegan en 001-B2), así que el estado es
/// `.signedOut`, que es exacto: no hay sesión QSym. El cierre de sesión no está
/// disponible para no ofrecer una operación irreversible sin advertencia.
public struct PendingIdentityProvider: IdentityProviding {
    public init() {}

    public func authenticationState() async -> AuthenticationState {
        .signedOut
    }

    public func signOut() async throws {
        throw QSymError.notImplemented(feature: "Identidad QSym (Sprint 001-B2)")
    }
}
