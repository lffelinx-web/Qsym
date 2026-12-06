import Foundation
import QSymCore

/// Sesión de un usuario identificado.
public struct IdentitySession: Hashable, Sendable {
    public let user: UserProfile
    public let startedAt: Date

    public init(user: UserProfile, startedAt: Date) {
        self.user = user
        self.startedAt = startedAt
    }
}

/// Estado de autenticación observable por la interfaz.
public enum AuthenticationState: Hashable, Sendable {
    case signedOut
    case signedIn(IdentitySession)

    public var isSignedIn: Bool {
        if case .signedIn = self { return true }
        return false
    }

    public var session: IdentitySession? {
        if case .signedIn(let session) = self { return session }
        return nil
    }
}

/// Contrato de identidad. Cualquier proveedor (local, Firebase Auth u otro)
/// debe implementarlo sin exponer tipos de su SDK.
///
/// Sprint 001-A: solo consulta de estado y cierre de sesión.
/// El inicio de sesión real se definirá en un sprint posterior.
public protocol IdentityProviding: Sendable {
    /// Estado de autenticación actual.
    func authenticationState() async -> AuthenticationState
    /// Cierra la sesión actual, si existe.
    func signOut() async throws
}
