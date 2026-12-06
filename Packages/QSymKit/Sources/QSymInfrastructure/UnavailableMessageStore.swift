import QSymCore
import QSymMessaging

/// Repositorio de mensajería para entornos Firebase mientras no exista mensajería real.
/// Falla de forma explícita en lugar de simular datos.
public struct UnavailableMessageStore: ConversationRepository, MessageRepository {
    public init() {}

    public func conversations(for userID: UserID) async throws -> [Conversation] {
        throw QSymError.notImplemented(feature: "Mensajería")
    }

    public func messages(in conversationID: ConversationID) async throws -> [Message] {
        throw QSymError.notImplemented(feature: "Mensajería")
    }

    public func send(_ draft: MessageDraft, from senderID: UserID, in conversationID: ConversationID) async throws -> Message {
        throw QSymError.notImplemented(feature: "Mensajería")
    }
}
