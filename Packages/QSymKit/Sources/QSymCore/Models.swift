import Foundation

/// Perfil público mínimo de un usuario.
public struct UserProfile: Identifiable, Hashable, Sendable, Codable {
    public let id: UserID
    public var displayName: String

    public init(id: UserID, displayName: String) {
        self.id = id
        self.displayName = displayName
    }
}

/// Conversación entre dos o más participantes.
public struct Conversation: Identifiable, Hashable, Sendable, Codable {
    public let id: ConversationID
    public var participantIDs: Set<UserID>
    public var title: String?
    public var updatedAt: Date

    public init(id: ConversationID, participantIDs: Set<UserID>, title: String? = nil, updatedAt: Date) {
        self.id = id
        self.participantIDs = participantIDs
        self.title = title
        self.updatedAt = updatedAt
    }
}

/// Estado de entrega de un mensaje.
public enum DeliveryStatus: String, Hashable, Sendable, Codable, CaseIterable {
    case pending
    case sent
    case delivered
    case read
    case failed
}

/// Mensaje de texto. El cuerpo se modela en claro en el dominio;
/// el cifrado será responsabilidad de una capa de infraestructura auditada (no de este módulo).
public struct Message: Identifiable, Hashable, Sendable, Codable {
    public let id: MessageID
    public let conversationID: ConversationID
    public let senderID: UserID
    public var body: String
    public var sentAt: Date
    public var status: DeliveryStatus

    public init(
        id: MessageID,
        conversationID: ConversationID,
        senderID: UserID,
        body: String,
        sentAt: Date,
        status: DeliveryStatus
    ) {
        self.id = id
        self.conversationID = conversationID
        self.senderID = senderID
        self.body = body
        self.sentAt = sentAt
        self.status = status
    }
}
