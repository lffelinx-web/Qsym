@preconcurrency import FirebaseAuth
import Foundation

/// Primitiva de infraestructura sobre Firebase Anonymous Authentication.
///
/// Expone solo el UID de Firebase, que es un dato **interno** de Infrastructure:
/// nunca se usa como QSym ID ni sale hacia Features. El modelo de identidad QSym
/// (QSym ID, perfil, asociación privada) se construye encima en el Sprint 001-B2.
public final class FirebaseAnonymousAuthGateway: @unchecked Sendable {
    private let auth: Auth

    public init(services: FirebaseServices) {
        self.auth = services.auth
    }

    /// UID de la sesión de Firebase persistida, si existe.
    public func currentFirebaseUID() -> String? {
        auth.currentUser?.uid
    }

    /// Inicia una sesión anónima y devuelve el UID de Firebase.
    public func signInAnonymously() async throws -> String {
        let result = try await auth.signInAnonymously()
        return result.user.uid
    }

    /// Cierra la sesión local de Firebase. En una cuenta anónima esto es irreversible:
    /// la app no debe exponerlo sin advertencia (Sprint 001-B2).
    public func signOut() throws {
        try auth.signOut()
    }
}
