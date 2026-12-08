import Testing
import Synchronization
import QSymCore
import QSymIdentity
@testable import QSymMessaging

// Contratos de SPEC-001-C §3 en el módulo QSymMessaging (validados en C0, trasladados en C1).

private let a = QSymID("AAAAAAAAAAAAAAAA")!
private let b = QSymID("BBBBBBBBBBBBBBBB")!
private let d = QSymID("0000000000000009")!

@Suite("C1 · DirectConversationID")
struct DirectConversationIDTests {
    @Test("Canónico e independiente del orden de los participantes")
    func canonical() throws {
        #expect(try DirectConversationID.make(a, b) == DirectConversationID.make(b, a))
        #expect(try DirectConversationID.make(a, b).rawValue == "dm1_AAAAAAAAAAAAAAAA_BBBBBBBBBBBBBBBB")
        #expect(try DirectConversationID.make(a, b).rawValue.utf8.count == DirectConversationID.length)
    }

    @Test("Orden por bytes ASCII: un dígito va antes que una letra")
    func byteOrder() throws {
        #expect(try DirectConversationID.make(a, d).rawValue == "dm1_0000000000000009_AAAAAAAAAAAAAAAA")
        #expect(try DirectConversationID.ordered(a, d) == (d, a))
    }

    @Test("Consigo mismo es imposible")
    func selfConversation() {
        #expect(throws: MessagingError.selfConversation) { try DirectConversationID.make(a, a) }
    }

    @Test("Solo se descompone la forma canónica exacta", arguments: [
        "dm1_BBBBBBBBBBBBBBBB_AAAAAAAAAAAAAAAA",   // invertida
        "dm1_AAAAAAAAAAAAAAAA_AAAAAAAAAAAAAAAA",   // consigo mismo
        "dm2_AAAAAAAAAAAAAAAA_BBBBBBBBBBBBBBBB",   // prefijo
        "dm1_AAAAAAAAAAAAAAAA_BBBBBBBBBBBBBBBB_",  // sufijo
        "dm1_aaaaaaaaaaaaaaaa_BBBBBBBBBBBBBBBB",   // minúsculas
        "dm1_AAAAAAAAAAAAAAAI_BBBBBBBBBBBBBBBB",   // fuera del alfabeto
        "dm1_AAAAAAAAAAAAAAAA",
    ])
    func rejectsNonCanonical(_ raw: String) {
        #expect(DirectConversationID.members(of: ConversationID(raw)) == nil)
    }

    @Test("Descompone la forma canónica")
    func parses() throws {
        let members = try #require(DirectConversationID.members(of: DirectConversationID.make(b, a)))
        #expect(members == (a, b))
    }

    @Test("El otro participante se calcula desde cada lado")
    func participant() throws {
        let conversation = DirectConversation(id: try DirectConversationID.make(a, b), members: [a, b], createdBy: a, createdAt: nil)
        #expect(conversation.participant(otherThan: a) == b)
        #expect(conversation.participant(otherThan: b) == a)
        #expect(conversation.participant(otherThan: d) == nil)
    }
}

// MARK: - Errores tipados y MessagingStream (§15 P7)

/// Consume un flujo con error TIPADO: si el compilador infiriera `any Error`, no compilaría.
private func collect<E: Sendable>(_ stream: MessagingStream<E>) async throws(MessagingError) -> [E] {
    var out: [E] = []
    for try await element in stream { out.append(element) }
    return out
}

@Suite("C1 · MessagingStream con errores tipados")
struct MessagingStreamTests {
    @Test("Entrega y termina")
    func delivers() async throws {
        let (stream, continuation) = MessagingStream<Int>.makeStream()
        continuation.yield(.success(1))
        continuation.yield(.success(2))
        continuation.finish()
        #expect(try await collect(stream) == [1, 2])
    }

    @Test("Propaga el error tipado y después termina")
    func typedFailure() async {
        let (stream, continuation) = MessagingStream<Int>.makeStream()
        continuation.yield(.success(1))
        continuation.yield(.failure(.notAllowed))
        continuation.yield(.success(2))   // nunca se entrega
        continuation.finish()
        var received: [Int] = []
        do throws(MessagingError) {
            for try await value in stream { received.append(value) }
            Issue.record("Se esperaba notAllowed")
        } catch {
            // `error` es MessagingError: el switch es exhaustivo sin `default`.
            switch error {
            case .notAllowed: break
            case .offline, .transient, .outcomeUnknown, .invalidMessage, .idCollision, .unauthenticated,
                 .selfConversation, .participantNotFound:
                Issue.record("Error inesperado: \(error)")
            }
        }
        #expect(received == [1])
    }

    @Test("failing(_:) falla de inmediato")
    func failing() async {
        await #expect(throws: MessagingError.offline) { try await collect(MessagingStream<Int>.failing(.offline)) }
    }

    @Test("Reintentables frente a definitivos")
    func retryable() {
        let retryable: [MessagingError] = [.offline, .transient, .outcomeUnknown, .unauthenticated]
        let definitive: [MessagingError] = [.notAllowed, .invalidMessage, .idCollision, .selfConversation, .participantNotFound]
        let retryableFlags = retryable.map { $0.isRetryable }
        let definitiveFlags = definitive.map { $0.isRetryable }
        #expect(retryableFlags == [true, true, true, true])
        #expect(definitiveFlags == [false, false, false, false, false])
    }
}

// MARK: - MessageRepository (C2): el contrato se puede implementar (doble mínimo de C0)

private final class InMemoryMessages: MessageRepository {
    private struct State {
        var messages: [MessageID: ServerMessage] = [:]
        var clock: Int64 = 1_765_152_000
    }
    private let state = Mutex(State())
    private let members: Set<QSymID>

    init(members: Set<QSymID>) { self.members = members }

    func store(_ message: OutgoingMessage) async throws(MessagingError) -> StoreReceipt {
        try state.withLock { (s) throws(MessagingError) -> StoreReceipt in
            guard members.contains(message.senderID) else { throw .notAllowed }
            if let existing = s.messages[message.id] {
                // §15 P4: igualdad EXACTA de bytes UTF-8, nunca `==` entre String.
                guard existing.senderID == message.senderID, Array(existing.body.utf8) == Array(message.body.utf8) else { throw .idCollision }
                return StoreReceipt(outcome: .alreadyStored, serverCreatedAt: existing.serverCreatedAt)
            }
            s.clock += 1
            let stamp = ServerTimestamp(seconds: s.clock, nanos: 0)
            s.messages[message.id] = ServerMessage(id: message.id, conversationID: message.conversationID,
                                                   senderID: message.senderID, body: message.body, serverCreatedAt: stamp)
            return StoreReceipt(outcome: .stored, serverCreatedAt: stamp)
        }
    }

    private func ordered(_ id: ConversationID) -> [ServerMessage] {
        state.withLock { s in s.messages.values.filter { $0.conversationID == id }.sorted { $0.cursor < $1.cursor } }
    }

    func page(in id: ConversationID, after: MessageCursor?, limit: Int) async throws(MessagingError) -> MessagePage {
        let all = ordered(id).filter { after == nil || after! < $0.cursor }
        return MessagePage(messages: Array(all.prefix(limit)), isComplete: all.count <= limit)
    }

    func page(in id: ConversationID, before: MessageCursor, limit: Int) async throws(MessagingError) -> MessagePage {
        let all = ordered(id).filter { $0.cursor < before }
        return MessagePage(messages: Array(all.suffix(limit)), isComplete: all.count <= limit)
    }

    func live(in id: ConversationID, after: MessageCursor?) -> MessagingStream<[ServerMessage]> {
        let (stream, continuation) = MessagingStream<[ServerMessage]>.makeStream()
        continuation.yield(.success(ordered(id).filter { after == nil || after! < $0.cursor }))
        continuation.finish()
        return stream
    }
}

@Suite("C1 · Contrato MessageRepository (doble mínimo; la implementación real es C2)")
struct MessageRepositoryContractTests {
    private func send(_ repo: InMemoryMessages, _ id: String, _ body: String, from s: QSymID) async throws(MessagingError) -> StoreReceipt {
        try await repo.store(OutgoingMessage(id: MessageID(id), conversationID: ConversationID("c"), senderID: s, body: body))
    }

    @Test("Recibo con hora del servidor; reenvío idéntico → alreadyStored con la misma hora")
    func receipt() async throws {
        let repo = InMemoryMessages(members: [a, b])
        let first = try await send(repo, "01JF0000000000000000000001", "Hola", from: a)
        let again = try await send(repo, "01JF0000000000000000000001", "Hola", from: a)
        #expect(first.outcome == .stored)
        #expect(again == StoreReceipt(outcome: .alreadyStored, serverCreatedAt: first.serverCreatedAt))
    }

    @Test("§15 P4: NFC y NFD son iguales para String, pero se comparan por bytes → idCollision")
    func exactBytes() async throws {
        let nfc = "Caf\u{E9}", nfd = "Cafe\u{301}"
        #expect(nfc == nfd)
        #expect(Array(nfc.utf8) != Array(nfd.utf8))
        let repo = InMemoryMessages(members: [a, b])
        _ = try await send(repo, "01JF0000000000000000000002", nfc, from: a)
        await #expect(throws: MessagingError.idCollision) { try await send(repo, "01JF0000000000000000000002", nfd, from: a) }
    }

    @Test("Páginas por cursor sin huecos ni repetidos")
    func paging() async throws {
        let repo = InMemoryMessages(members: [a, b])
        for i in 1...7 { _ = try await send(repo, "01JF000000000000000000001\(i)", "m\(i)", from: i.isMultiple(of: 2) ? a : b) }
        var forward: [ServerMessage] = []
        var cursor: MessageCursor?
        while true {
            let page = try await repo.page(in: ConversationID("c"), after: cursor, limit: 3)
            forward += page.messages
            cursor = page.messages.last?.cursor ?? cursor
            if page.isComplete { break }
        }
        #expect(forward.map(\.body) == (1...7).map { "m\($0)" })
        let older = try await repo.page(in: ConversationID("c"), before: forward[5].cursor, limit: 2)
        #expect(older.messages.map(\.body) == ["m4", "m5"])
        #expect(try await collect(repo.live(in: ConversationID("c"), after: forward[4].cursor)).first?.count == 2)
    }

    @Test("ServerTimestamp ida y vuelta con Date")
    func timestamp() {
        let stamp = ServerTimestamp(seconds: 1_765_152_000, nanos: 500_000_000)
        #expect(ServerTimestamp(stamp.date) == stamp)
        #expect(ServerTimestamp(seconds: 1, nanos: 0) < ServerTimestamp(seconds: 1, nanos: 1))
    }
}
