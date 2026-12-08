@preconcurrency import FirebaseFirestore
import Foundation
import QSymIdentity

/// Esquema de Firestore de QSym Identity. Debe coincidir con firebase/firestore.rules.
///
/// | Colección | ID del documento | Campos | Lectura |
/// | --- | --- | --- | --- |
/// | `profiles` | QSym ID | `qsymId`, `username`, `displayName`, `createdAt` | Cualquier usuario autenticado (`get`, sin `list`) |
/// | `usernames` | nombre de usuario | `qsymId` | Cualquier usuario autenticado (`get`, sin `list`) |
/// | `accounts` | UID de Firebase | `qsymId`, `createdAt` | **Solo el propietario** (asociación privada) |
public enum FirestoreIdentitySchema {
    public static let profiles = "profiles"
    public static let usernames = "usernames"
    public static let accounts = "accounts"
    /// Candidatos de QSym ID que se prueban antes de desistir (80 bits: colisión prácticamente imposible).
    public static let maxIDAttempts = 5

    static func profile(from data: [String: Any]?, id: String) throws(IdentityError) -> IdentityProfile {
        guard let data,
              Set(data.keys) == ["qsymId", "username", "displayName", "createdAt"],
              let rawID = data["qsymId"] as? String, rawID == id, let qsymID = QSymID(rawID), qsymID.rawValue == rawID,
              let rawUsername = data["username"] as? String, let username = try? Username(rawUsername), username.rawValue == rawUsername,
              let rawName = data["displayName"] as? String, let displayName = try? DisplayName(rawName)
        else { throw .incompleteRecord }
        return IdentityProfile(qsymID: qsymID, username: username, displayName: displayName, createdAt: (data["createdAt"] as? Timestamp)?.dateValue())
    }
}
