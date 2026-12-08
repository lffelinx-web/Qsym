import Foundation
import QSymCore
import QSymIdentity
import QSymMessaging
import Synchronization

/// `MessageRepository` en memoria para el entorno local, las vistas previas y las pruebas.
/// Aplica la misma semántica que `FirestoreMessageRepository`: lectura antes de crear,
/// `alreadyStored` con bytes idénticos, `idCollision` si difieren, hora del servidor estrictamente
/// creciente y orden `(createdAt, ID)`. No transmite nada fuera del proceso.
public final class InMemoryMessageRepository: MessageRepository {
    private struct State {
        var messages: [ConversationID: [MessageID: ServerMessage]] = [:]
        var lastStamp = ServerTimestamp(seconds: 0, nanos: 0)
        var subscribers: [UUID: (id: ConversationID, after: MessageCursor?, continuation: MessagingStream<[ServerMessage]>.Continuation)] = [:]
    }

    private let state = Mutex(State())
    private let conversationExists: @Sendable (ConversationID) async -> Bool
    private let now: @Sendable () -> Date

    /// - Parameter conversationExists: si la conversación existe (en el entorno local, la consulta
    ///   al repositorio de conversaciones). El remitente debe ser además uno de sus dos miembros.
    public init(
        conversationExists: @escaping @Sendable (ConversationID) async -> Bool = { _ in true },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.conversationExists = conversationExists
        self.now = now
    }

    public func store(_ message: OutgoingMessage) async throws(MessagingError) -> StoreReceipt {
        guard let members = DirectConversationID.members(of: message.conversationID),
              message.senderID == members.0 || message.senderID == members.1,
              await conversationExists(message.conversationID)
        else { throw .notAllowed }
        let date = now()
        let (receipt, notify) = try state.withLock { (s) throws(MessagingError) -> (StoreReceipt, [(MessagingStream<[ServerMessage]>.Continuation, [ServerMessage])]) in
            if let existing = s.messages[message.conversationID]?[message.id] {
                // §15 P4: igualdad EXACTA de bytes UTF-8.
                guard existing.senderID == message.senderID, existing.body.hasSameUTF8Bytes(as: message.body.text) else { throw .idCollision }
                return (StoreReceipt(outcome: .alreadyStored, serverCreatedAt: existing.serverCreatedAt), [])
            }
            var stamp = ServerTimestamp(date)
            if stamp <= s.lastStamp { stamp = Self.nextMicrosecond(after: s.lastStamp) }
            s.lastStamp = stamp
            let stored = ServerMessage(id: message.id, conversationID: message.conversationID, senderID: message.senderID, body: message.body.text, serverCreatedAt: stamp)
            s.messages[message.conversationID, default: [:]][message.id] = stored
            let notify = s.subscribers.values
                .filter { $0.id == message.conversationID }
                .map { ($0.continuation, Self.ordered(s.messages[$0.id] ?? [:], after: $0.after)) }
            return (StoreReceipt(outcome: .stored, serverCreatedAt: stamp), notify)
        }
        for (continuation, messages) in notify { continuation.yield(.success(messages)) }
        return receipt
    }

    public func page(in id: ConversationID, after: MessageCursor?, limit: Int) async throws(MessagingError) -> MessagePage {
        let all = state.withLock { Self.ordered($0.messages[id] ?? [:], after: after) }
        return MessagePage(messages: Array(all.prefix(limit)), isComplete: all.count <= limit)
    }

    public func page(in id: ConversationID, before: MessageCursor?, limit: Int) async throws(MessagingError) -> MessagePage {
        let all = state.withLock { s in Self.ordered(s.messages[id] ?? [:], after: nil).filter { before == nil || $0.cursor < before! } }
        return MessagePage(messages: Array(all.suffix(limit)), isComplete: all.count <= limit)
    }

    public func live(in id: ConversationID, after: MessageCursor?) -> MessagingStream<[ServerMessage]> {
        let (stream, continuation) = MessagingStream<[ServerMessage]>.makeStream()
        let token = UUID()
        let initial = state.withLock { s in
            s.subscribers[token] = (id, after, continuation)
            return Self.ordered(s.messages[id] ?? [:], after: after)
        }
        continuation.onTermination = { [weak self] _ in
            self?.state.withLock { _ = $0.subscribers.removeValue(forKey: token) }
        }
        continuation.yield(.success(initial))
        return stream
    }

    private static func ordered(_ messages: [MessageID: ServerMessage], after: MessageCursor?) -> [ServerMessage] {
        messages.values.filter { after == nil || after! < $0.cursor }.sorted { $0.cursor < $1.cursor }
    }

    private static func nextMicrosecond(after stamp: ServerTimestamp) -> ServerTimestamp {
        let nanos = stamp.nanos + 1_000
        return nanos >= 1_000_000_000 ? ServerTimestamp(seconds: stamp.seconds + 1, nanos: nanos - 1_000_000_000) : ServerTimestamp(seconds: stamp.seconds, nanos: nanos)
    }
}
