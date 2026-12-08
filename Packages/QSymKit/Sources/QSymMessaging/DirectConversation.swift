import Foundation
import QSymCore
import QSymIdentity

/// Identificador canónico de una conversación directa (SPEC-001-C §2 y §4.2):
/// `dm1_<menor>_<mayor>`, con los dos QSym ID ordenados por **bytes ASCII**.
///
/// Con las mismas dos identidades solo existe un identificador posible, sea quien sea quien la
/// abra. Las reglas del servidor exigen exactamente la misma forma.
public enum DirectConversationID {
    public static let prefix = "dm1_"
    /// `dm1_` + 16 + `_` + 16.
    public static let length = 37

    /// - Throws: `.selfConversation` si los dos ID son iguales.
    public static func make(_ a: QSymID, _ b: QSymID) throws(MessagingError) -> ConversationID {
        let (low, high) = try ordered(a, b)
        return ConversationID("\(prefix)\(low.rawValue)_\(high.rawValue)")
    }

    /// Los dos miembros en orden canónico.
    public static func ordered(_ a: QSymID, _ b: QSymID) throws(MessagingError) -> (QSymID, QSymID) {
        guard a != b else { throw .selfConversation }
        return precedes(a, b) ? (a, b) : (b, a)
    }

    /// Descompone un identificador. Devuelve `nil` si no tiene la forma canónica exacta.
    public static func members(of id: ConversationID) -> (QSymID, QSymID)? {
        let raw = id.rawValue
        guard raw.utf8.count == length, raw.hasPrefix(prefix) else { return nil }
        let parts = raw.dropFirst(prefix.count).split(separator: "_", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let low = QSymID(String(parts[0])), low.rawValue == parts[0],
              let high = QSymID(String(parts[1])), high.rawValue == parts[1],
              precedes(low, high)
        else { return nil }
        return (low, high)
    }

    /// Orden estricto por bytes UTF-8 (igual que `<` entre cadenas en las reglas).
    static func precedes(_ a: QSymID, _ b: QSymID) -> Bool {
        a.rawValue.utf8.lexicographicallyPrecedes(b.rawValue.utf8)
    }
}

/// Conversación directa entre dos identidades.
public struct DirectConversation: Identifiable, Hashable, Sendable {
    public let id: ConversationID
    /// Los dos miembros en orden canónico.
    public let members: [QSymID]
    public let createdBy: QSymID
    /// Hora del servidor. `nil` solo si todavía no se ha confirmado.
    public let createdAt: Date?

    public init(id: ConversationID, members: [QSymID], createdBy: QSymID, createdAt: Date?) {
        self.id = id
        self.members = members
        self.createdBy = createdBy
        self.createdAt = createdAt
    }

    /// El otro participante, visto desde `me`. `nil` si `me` no es miembro.
    public func participant(otherThan me: QSymID) -> QSymID? {
        guard members.contains(me) else { return nil }
        return members.first { $0 != me }
    }
}
