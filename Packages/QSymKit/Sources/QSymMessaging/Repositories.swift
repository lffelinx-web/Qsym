import QSymCore

/// Contrato de acceso a conversaciones.
public protocol ConversationRepository: Sendable {
    /// Conversaciones en las que participa el usuario, de la más reciente a la más antigua.
    func conversations(for userID: UserID) async throws -> [Conversation]
}

/// Contrato de acceso a mensajes.
public protocol MessageRepository: Sendable {
    /// Mensajes de una conversación en orden cronológico ascendente.
    func messages(in conversationID: ConversationID) async throws -> [Message]

    /// Entrega un borrador validado y devuelve el mensaje resultante.
    func send(_ draft: MessageDraft, from senderID: UserID, in conversationID: ConversationID) async throws -> Message
}
