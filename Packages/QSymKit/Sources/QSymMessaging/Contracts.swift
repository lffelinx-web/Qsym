import Foundation
import QSymCore
import QSymIdentity

// Contratos de mensajería de SPEC-001-C rev. 3 (§3), validados en C0. Ningún tipo de Firebase.
//
// En C1 solo se implementa `ConversationRepository`. `MessageRepository`, `OutboxStore` y
// `MessageCache` quedan definidos para C2 y C3.

/// Conversaciones directas.
public protocol ConversationRepository: Sendable {
    /// Devuelve la conversación entre `me` y `other`; la crea si no existe.
    /// Idempotente y segura ante aperturas concurrentes desde los dos lados (§4.3).
    /// - Throws: `.selfConversation`, `.participantNotFound`, `.notAllowed` (definitivos) o
    ///   `.offline` / `.transient` (reintentables).
    func openDirectConversation(me: QSymID, with other: QSymID) async throws(MessagingError) -> DirectConversation

    /// Conversaciones en las que participa `me`, de la más reciente a la más antigua.
    /// Emite la lista completa en cada cambio.
    func conversations(of me: QSymID) -> MessagingStream<[DirectConversation]>
}

/// Hora confirmada por el servidor (segundos y nanosegundos desde 1970).
public struct ServerTimestamp: Hashable, Comparable, Sendable, Codable {
    public let seconds: Int64
    public let nanos: Int32

    public init(seconds: Int64, nanos: Int32) {
        self.seconds = seconds
        self.nanos = nanos
    }

    public init(_ date: Date) {
        let interval = date.timeIntervalSince1970
        var seconds = Int64(interval.rounded(.down))
        var nanos = Int32(((interval - Double(seconds)) * 1_000_000_000).rounded())
        if nanos >= 1_000_000_000 { seconds += 1; nanos -= 1_000_000_000 }
        self.init(seconds: seconds, nanos: nanos)
    }

    public var date: Date { Date(timeIntervalSince1970: Double(seconds) + Double(nanos) / 1_000_000_000) }

    public static func < (l: ServerTimestamp, r: ServerTimestamp) -> Bool { (l.seconds, l.nanos) < (r.seconds, r.nanos) }
}

/// Posición exacta en el orden del servidor `(createdAt, __name__)` (§6.3).
public struct MessageCursor: Hashable, Comparable, Sendable, Codable {
    public let serverCreatedAt: ServerTimestamp
    public let messageID: MessageID

    public init(serverCreatedAt: ServerTimestamp, messageID: MessageID) {
        self.serverCreatedAt = serverCreatedAt
        self.messageID = messageID
    }

    public static func < (l: MessageCursor, r: MessageCursor) -> Bool {
        if l.serverCreatedAt != r.serverCreatedAt { return l.serverCreatedAt < r.serverCreatedAt }
        return l.messageID.rawValue.utf8.lexicographicallyPrecedes(r.messageID.rawValue.utf8)
    }
}

/// Mensaje pendiente de enviar.
public struct OutgoingMessage: Hashable, Sendable, Codable {
    public let id: MessageID
    public let conversationID: ConversationID
    public let senderID: QSymID
    public let body: String

    public init(id: MessageID, conversationID: ConversationID, senderID: QSymID, body: String) {
        self.id = id
        self.conversationID = conversationID
        self.senderID = senderID
        self.body = body
    }
}

/// Mensaje confirmado por el servidor.
public struct ServerMessage: Hashable, Sendable {
    public let id: MessageID
    public let conversationID: ConversationID
    public let senderID: QSymID
    public let body: String
    public let serverCreatedAt: ServerTimestamp

    public init(id: MessageID, conversationID: ConversationID, senderID: QSymID, body: String, serverCreatedAt: ServerTimestamp) {
        self.id = id
        self.conversationID = conversationID
        self.senderID = senderID
        self.body = body
        self.serverCreatedAt = serverCreatedAt
    }

    public var cursor: MessageCursor { MessageCursor(serverCreatedAt: serverCreatedAt, messageID: id) }
}

public struct MessagePage: Sendable {
    public let messages: [ServerMessage]
    public let isComplete: Bool

    public init(messages: [ServerMessage], isComplete: Bool) {
        self.messages = messages
        self.isComplete = isComplete
    }
}

/// Recibo de `store`: sin hora del servidor no hay recibo (§6.5).
public struct StoreReceipt: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable { case stored, alreadyStored }
    public let outcome: Outcome
    public let serverCreatedAt: ServerTimestamp

    public init(outcome: Outcome, serverCreatedAt: ServerTimestamp) {
        self.outcome = outcome
        self.serverCreatedAt = serverCreatedAt
    }
}

/// Mensajes de una conversación (C2).
public protocol MessageRepository: Sendable {
    /// Transacción del servidor; nunca se encola sin conexión. Devuelve la hora confirmada (§6.1).
    func store(_ message: OutgoingMessage) async throws(MessagingError) -> StoreReceipt
    func page(in id: ConversationID, after: MessageCursor?, limit: Int) async throws(MessagingError) -> MessagePage
    func page(in id: ConversationID, before: MessageCursor, limit: Int) async throws(MessagingError) -> MessagePage
    func live(in id: ConversationID, after: MessageCursor?) -> MessagingStream<[ServerMessage]>
}

/// Outbox persistente por identidad (C3).
public protocol OutboxStore: Sendable {
    func enqueue(_ message: OutgoingMessage) async throws
    func next() async throws -> OutgoingMessage?
    func markSent(_ id: MessageID, receipt: StoreReceipt) async throws
    func markFailed(_ id: MessageID, _ error: MessagingError) async throws
    func retry(_ id: MessageID) async throws
}

/// Historial confirmado y cursor de continuidad (C3).
public protocol MessageCache: Sendable {
    func timeline(_ id: ConversationID, limit: Int) async throws -> [ServerMessage]
    func merge(_ messages: [ServerMessage], in id: ConversationID) async throws
    func syncedThrough(_ id: ConversationID) async throws -> MessageCursor?
    func setSyncedThrough(_ cursor: MessageCursor, in id: ConversationID) async throws
}
