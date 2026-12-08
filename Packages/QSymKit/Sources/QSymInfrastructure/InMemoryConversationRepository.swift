import Foundation
import QSymCore
import QSymIdentity
import QSymMessaging
import Synchronization

/// `ConversationRepository` en memoria para el entorno local, las vistas previas y las pruebas.
/// Aplica las mismas reglas que el servidor: cid canónico, sin conversaciones consigo mismo y
/// solo con identidades existentes. No transmite nada fuera del proceso.
public final class InMemoryConversationRepository: ConversationRepository {
    private struct State {
        var conversations: [ConversationID: DirectConversation] = [:]
        var subscribers: [UUID: (me: QSymID, continuation: MessagingStream<[DirectConversation]>.Continuation)] = [:]
    }

    private let state = Mutex(State())
    private let profileExists: @Sendable (QSymID) async -> Bool
    private let now: @Sendable () -> Date

    /// - Parameter profileExists: si la identidad existe (en el entorno local, el repositorio de identidades).
    public init(
        profileExists: @escaping @Sendable (QSymID) async -> Bool,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.profileExists = profileExists
        self.now = now
    }

    public func openDirectConversation(me: QSymID, with other: QSymID) async throws(MessagingError) -> DirectConversation {
        let id = try DirectConversationID.make(me, other)
        if let existing = state.withLock({ $0.conversations[id] }) { return existing }
        guard await profileExists(other) else { throw .participantNotFound }
        let (low, high) = try DirectConversationID.ordered(me, other)
        let candidate = DirectConversation(id: id, members: [low, high], createdBy: me, createdAt: now())
        let (result, notify) = state.withLock { s -> (DirectConversation, [(QSymID, MessagingStream<[DirectConversation]>.Continuation)]) in
            if let existing = s.conversations[id] { return (existing, []) }
            s.conversations[id] = candidate
            return (candidate, s.subscribers.values.filter { candidate.members.contains($0.me) }.map { ($0.me, $0.continuation) })
        }
        for (subscriber, continuation) in notify { continuation.yield(.success(list(of: subscriber))) }
        return result
    }

    public func conversations(of me: QSymID) -> MessagingStream<[DirectConversation]> {
        let (stream, continuation) = MessagingStream<[DirectConversation]>.makeStream()
        let token = UUID()
        state.withLock { $0.subscribers[token] = (me, continuation) }
        continuation.onTermination = { [weak self] _ in
            self?.state.withLock { _ = $0.subscribers.removeValue(forKey: token) }
        }
        continuation.yield(.success(list(of: me)))
        return stream
    }

    /// Si la conversación existe (la usa el repositorio local de mensajes).
    public func exists(_ id: ConversationID) -> Bool { state.withLock { $0.conversations[id] != nil } }

    private func list(of me: QSymID) -> [DirectConversation] {
        state.withLock { s in
            s.conversations.values
                .filter { $0.members.contains(me) }
                .sorted { ($0.createdAt ?? .distantPast, $0.id.rawValue) > ($1.createdAt ?? .distantPast, $1.id.rawValue) }
        }
    }
}
