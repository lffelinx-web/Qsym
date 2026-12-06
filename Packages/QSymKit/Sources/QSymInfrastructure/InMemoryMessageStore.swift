import Foundation
import QSymCore
import QSymMessaging

/// Almacén en memoria que implementa los contratos de mensajería.
/// Sirve para pruebas y vistas previas; no transmite nada fuera del proceso.
public actor InMemoryMessageStore: ConversationRepository, MessageRepository {
    private var conversationsByID: [ConversationID: Conversation]
    private var messagesByConversation: [ConversationID: [Message]] = [:]
    private let now: @Sendable () -> Date
    private let makeID: @Sendable () -> MessageID

    public init(
        conversations: [Conversation] = [],
        now: @escaping @Sendable () -> Date = { Date() },
        makeID: @escaping @Sendable () -> MessageID = { MessageID(UUID().uuidString) }
    ) {
        self.conversationsByID = Dictionary(uniqueKeysWithValues: conversations.map { ($0.id, $0) })
        self.now = now
        self.makeID = makeID
    }

    public func conversations(for userID: UserID) async throws -> [Conversation] {
        conversationsByID.values
            .filter { $0.participantIDs.contains(userID) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    public func messages(in conversationID: ConversationID) async throws -> [Message] {
        guard conversationsByID[conversationID] != nil else { throw QSymError.notFound }
        return messagesByConversation[conversationID, default: []]
    }

    public func send(
        _ draft: MessageDraft,
        from senderID: UserID,
        in conversationID: ConversationID
    ) async throws -> Message {
        guard var conversation = conversationsByID[conversationID] else { throw QSymError.notFound }
        guard conversation.participantIDs.contains(senderID) else {
            throw QSymError.invalidInput(reason: "El remitente no participa en la conversación.")
        }
        let timestamp = now()
        let message = Message(
            id: makeID(),
            conversationID: conversationID,
            senderID: senderID,
            body: draft.body,
            sentAt: timestamp,
            status: .sent
        )
        messagesByConversation[conversationID, default: []].append(message)
        conversation.updatedAt = timestamp
        conversationsByID[conversationID] = conversation
        return message
    }
}
