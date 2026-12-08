import Testing
import Synchronization

// C0 · Compilación temprana de los contratos de SPEC-001-C rev. 3 (§3 y §15 P7).
//
// Los contratos viven aquí, en el target de pruebas y dentro del espacio de nombres `FC`,
// hasta C1: así compilan en la CI con Swift 6 estricto sin tocar el código de producción ni
// los contratos provisionales de QSymMessaging. En C1 pasan al módulo y sustituyen a estos.
// Ningún tipo de Firebase.

enum FC {
    struct QSymID: Hashable, Sendable, Codable { let rawValue: String }

    struct ConversationID: Hashable, Sendable, Codable {
        let rawValue: String
        /// `dm1_<menor>_<mayor>`, ordenados por bytes ASCII (§2). Falla con dos ID iguales.
        static func direct(_ a: QSymID, _ b: QSymID) throws(MessagingError) -> ConversationID {
            guard a != b else { throw .invalidMessage }
            let (low, high) = a.rawValue.utf8.lexicographicallyPrecedes(b.rawValue.utf8) ? (a, b) : (b, a)
            return ConversationID(rawValue: "dm1_\(low.rawValue)_\(high.rawValue)")
        }
    }

    struct MessageID: Hashable, Comparable, Sendable, Codable {
        let rawValue: String
        static func < (l: MessageID, r: MessageID) -> Bool { l.rawValue.utf8.lexicographicallyPrecedes(r.rawValue.utf8) }
    }

    struct ServerTimestamp: Hashable, Comparable, Sendable, Codable {
        let seconds: Int64
        let nanos: Int32
        static func < (l: ServerTimestamp, r: ServerTimestamp) -> Bool { (l.seconds, l.nanos) < (r.seconds, r.nanos) }
    }

    /// Clasificación única (§6.4).
    enum MessagingError: Error, Equatable, Sendable {
        case offline, transient, outcomeUnknown, notAllowed, invalidMessage, idCollision, unauthenticated
    }

    struct Conversation: Hashable, Sendable {
        let id: ConversationID
        let members: [QSymID]
    }

    struct OutgoingMessage: Hashable, Sendable, Codable {
        let id: MessageID
        let conversationID: ConversationID
        let senderID: QSymID
        let body: String
    }

    struct ServerMessage: Hashable, Sendable {
        let id: MessageID
        let conversationID: ConversationID
        let senderID: QSymID
        let body: String
        let serverCreatedAt: ServerTimestamp
        var cursor: MessageCursor { MessageCursor(serverCreatedAt: serverCreatedAt, messageID: id) }
    }

    /// Posición exacta en el orden del servidor `(createdAt, __name__)`.
    struct MessageCursor: Hashable, Comparable, Sendable, Codable {
        let serverCreatedAt: ServerTimestamp
        let messageID: MessageID
        static func < (l: MessageCursor, r: MessageCursor) -> Bool {
            l.serverCreatedAt != r.serverCreatedAt ? l.serverCreatedAt < r.serverCreatedAt : l.messageID < r.messageID
        }
    }

    struct MessagePage: Sendable {
        let messages: [ServerMessage]
        let isComplete: Bool
    }

    struct StoreReceipt: Equatable, Sendable {
        enum Outcome: Equatable, Sendable { case stored, alreadyStored }
        let outcome: Outcome
        let serverCreatedAt: ServerTimestamp   // obligatoria: sin ella no hay recibo
    }

    /// Flujo asíncrono con error tipado (§15 P7). `AsyncThrowingStream` solo se puede construir con
    /// `Failure == any Error`; este tipo conserva `MessagingError` en la firma pública.
    struct MessagingStream<Element: Sendable>: AsyncSequence, Sendable {
        typealias Failure = MessagingError
        typealias Continuation = AsyncStream<Result<Element, MessagingError>>.Continuation

        private let base: AsyncStream<Result<Element, MessagingError>>

        static func makeStream() -> (stream: MessagingStream, continuation: Continuation) {
            let (stream, continuation) = AsyncStream<Result<Element, MessagingError>>.makeStream()
            return (MessagingStream(base: stream), continuation)
        }

        private init(base: AsyncStream<Result<Element, MessagingError>>) { self.base = base }

        func makeAsyncIterator() -> Iterator { Iterator(base: base.makeAsyncIterator()) }

        struct Iterator: AsyncIteratorProtocol {
            typealias Failure = MessagingError
            fileprivate var base: AsyncStream<Result<Element, MessagingError>>.Iterator
            private var finished = false

            fileprivate init(base: AsyncStream<Result<Element, MessagingError>>.Iterator) { self.base = base }

            mutating func next() async throws(MessagingError) -> Element? {
                try await next(isolation: nil)
            }

            mutating func next(isolation actor: isolated (any Actor)?) async throws(MessagingError) -> Element? {
                guard !finished else { return nil }
                switch await base.next(isolation: actor) {
                case nil:
                    finished = true
                    return nil
                case .success(let element)?:
                    return element
                case .failure(let error)?:
                    finished = true
                    throw error
                }
            }
        }
    }

    protocol ConversationRepository: Sendable {
        /// Devuelve la conversación A–B; la crea si no existe. Idempotente (§4.3).
        func openDirectConversation(me: QSymID, with other: QSymID) async throws(MessagingError) -> Conversation
        func conversations(of me: QSymID) -> MessagingStream<[Conversation]>
    }

    protocol MessageRepository: Sendable {
        /// Transacción del servidor; devuelve la hora confirmada (§6.1).
        func store(_ message: OutgoingMessage) async throws(MessagingError) -> StoreReceipt
        func page(in id: ConversationID, after: MessageCursor?, limit: Int) async throws(MessagingError) -> MessagePage
        func page(in id: ConversationID, before: MessageCursor, limit: Int) async throws(MessagingError) -> MessagePage
        func live(in id: ConversationID, after: MessageCursor?) -> MessagingStream<[ServerMessage]>
    }

    protocol OutboxStore: Sendable {
        func enqueue(_ message: OutgoingMessage) async throws
        func next() async throws -> OutgoingMessage?
        func markSent(_ id: MessageID, receipt: StoreReceipt) async throws
        func markFailed(_ id: MessageID, _ error: MessagingError) async throws
        func retry(_ id: MessageID) async throws
    }

    protocol MessageCache: Sendable {
        func timeline(_ id: ConversationID, limit: Int) async throws -> [ServerMessage]
        func merge(_ messages: [ServerMessage], in id: ConversationID) async throws
        func syncedThrough(_ id: ConversationID) async throws -> MessageCursor?
        func setSyncedThrough(_ cursor: MessageCursor, in id: ConversationID) async throws
    }
}

// MARK: - Doble mínimo (solo demuestra que los contratos se pueden implementar)

private final class InMemoryMessaging: FC.ConversationRepository, FC.MessageRepository {
    private struct State {
        var conversations: [FC.ConversationID: FC.Conversation] = [:]
        var messages: [FC.MessageID: FC.ServerMessage] = [:]
        var clock: Int64 = 1_765_152_000
    }
    private let state = Mutex(State())
    /// Error que `live` emite tras la primera entrega (para probar el error tipado).
    private let liveFailure: FC.MessagingError?

    init(liveFailure: FC.MessagingError? = nil) { self.liveFailure = liveFailure }

    func openDirectConversation(me: FC.QSymID, with other: FC.QSymID) async throws(FC.MessagingError) -> FC.Conversation {
        let id = try FC.ConversationID.direct(me, other)
        return state.withLock { s in
            if let existing = s.conversations[id] { return existing }
            let members = [me, other].sorted { $0.rawValue.utf8.lexicographicallyPrecedes($1.rawValue.utf8) }
            let created = FC.Conversation(id: id, members: members)
            s.conversations[id] = created
            return created
        }
    }

    func conversations(of me: FC.QSymID) -> FC.MessagingStream<[FC.Conversation]> {
        let (stream, continuation) = FC.MessagingStream<[FC.Conversation]>.makeStream()
        let mine = state.withLock { s in s.conversations.values.filter { $0.members.contains(me) } }
        continuation.yield(.success(mine))
        continuation.finish()
        return stream
    }

    func store(_ message: FC.OutgoingMessage) async throws(FC.MessagingError) -> FC.StoreReceipt {
        try state.withLock { (s) throws(FC.MessagingError) -> FC.StoreReceipt in
            guard let conversation = s.conversations[message.conversationID],
                  conversation.members.contains(message.senderID) else { throw .notAllowed }
            if let existing = s.messages[message.id] {
                // §15 P4: igualdad EXACTA de bytes UTF-8, nunca `==` entre String.
                guard existing.senderID == message.senderID,
                      Array(existing.body.utf8) == Array(message.body.utf8) else { throw .idCollision }
                return FC.StoreReceipt(outcome: .alreadyStored, serverCreatedAt: existing.serverCreatedAt)
            }
            s.clock += 1
            let stamp = FC.ServerTimestamp(seconds: s.clock, nanos: 0)
            s.messages[message.id] = FC.ServerMessage(id: message.id, conversationID: message.conversationID,
                                                      senderID: message.senderID, body: message.body, serverCreatedAt: stamp)
            return FC.StoreReceipt(outcome: .stored, serverCreatedAt: stamp)
        }
    }

    private func ordered(_ id: FC.ConversationID) -> [FC.ServerMessage] {
        state.withLock { s in s.messages.values.filter { $0.conversationID == id }.sorted { $0.cursor < $1.cursor } }
    }

    func page(in id: FC.ConversationID, after: FC.MessageCursor?, limit: Int) async throws(FC.MessagingError) -> FC.MessagePage {
        let all = ordered(id).filter { after == nil || after! < $0.cursor }
        return FC.MessagePage(messages: Array(all.prefix(limit)), isComplete: all.count <= limit)
    }

    func page(in id: FC.ConversationID, before: FC.MessageCursor, limit: Int) async throws(FC.MessagingError) -> FC.MessagePage {
        let all = ordered(id).filter { $0.cursor < before }
        return FC.MessagePage(messages: Array(all.suffix(limit)), isComplete: all.count <= limit)
    }

    func live(in id: FC.ConversationID, after: FC.MessageCursor?) -> FC.MessagingStream<[FC.ServerMessage]> {
        let (stream, continuation) = FC.MessagingStream<[FC.ServerMessage]>.makeStream()
        continuation.yield(.success(ordered(id).filter { after == nil || after! < $0.cursor }))
        if let liveFailure { continuation.yield(.failure(liveFailure)) }
        continuation.finish()
        return stream
    }
}

/// Consume un flujo con error TIPADO: si el compilador infiriera `any Error`, esto no compilaría.
private func collect<E: Sendable>(_ stream: FC.MessagingStream<E>) async throws(FC.MessagingError) -> [E] {
    var out: [E] = []
    for try await element in stream { out.append(element) }
    return out
}

// MARK: - Pruebas

@Suite("C0 · Contratos de First Connection (errores tipados)")
struct FirstConnectionContractProbeTests {
    let a = FC.QSymID(rawValue: "AAAAAAAAAAAAAAAA")
    let b = FC.QSymID(rawValue: "BBBBBBBBBBBBBBBB")
    let d = FC.QSymID(rawValue: "0000000000000009")

    private func send(_ repo: InMemoryMessaging, _ id: String, _ body: String, in cid: FC.ConversationID, from s: FC.QSymID)
        async throws(FC.MessagingError) -> FC.StoreReceipt {
        try await repo.store(FC.OutgoingMessage(id: FC.MessageID(rawValue: id), conversationID: cid, senderID: s, body: body))
    }

    @Test("El cid es canónico y simétrico, y ordena por bytes (dígito antes que letra)")
    func canonicalConversationID() throws {
        #expect(try FC.ConversationID.direct(a, b) == FC.ConversationID.direct(b, a))
        #expect(try FC.ConversationID.direct(a, b).rawValue == "dm1_AAAAAAAAAAAAAAAA_BBBBBBBBBBBBBBBB")
        #expect(try FC.ConversationID.direct(a, d).rawValue == "dm1_0000000000000009_AAAAAAAAAAAAAAAA")
        #expect(throws: FC.MessagingError.invalidMessage) { try FC.ConversationID.direct(a, a) }
    }

    @Test("Abrir la conversación es idempotente desde los dos lados")
    func openIsIdempotent() async throws {
        let repo = InMemoryMessaging()
        let fromA = try await repo.openDirectConversation(me: a, with: b)
        let fromB = try await repo.openDirectConversation(me: b, with: a)
        #expect(fromA == fromB)
        #expect(try await collect(repo.conversations(of: a)).first?.count == 1)
    }

    @Test("store: recibo con hora del servidor; el reenvío idéntico da alreadyStored con la misma hora")
    func storeReceipt() async throws {
        let repo = InMemoryMessaging()
        let cid = try await repo.openDirectConversation(me: a, with: b).id
        let first = try await send(repo, "01JF0000000000000000000001", "Hola", in: cid, from: a)
        let again = try await send(repo, "01JF0000000000000000000001", "Hola", in: cid, from: a)
        #expect(first.outcome == .stored)
        #expect(again == FC.StoreReceipt(outcome: .alreadyStored, serverCreatedAt: first.serverCreatedAt))
    }

    @Test("§15 P4: NFC y NFD son iguales para String, pero la reconciliación compara bytes → idCollision")
    func exactUTF8Bytes() async throws {
        let nfc = "Caf\u{E9}", nfd = "Cafe\u{301}"
        #expect(nfc == nfd)                                   // equivalencia canónica de Swift
        #expect(Array(nfc.utf8) != Array(nfd.utf8))           // bytes distintos
        let repo = InMemoryMessaging()
        let cid = try await repo.openDirectConversation(me: a, with: b).id
        _ = try await send(repo, "01JF0000000000000000000002", nfc, in: cid, from: a)
        await #expect(throws: FC.MessagingError.idCollision) {
            try await send(repo, "01JF0000000000000000000002", nfd, in: cid, from: a)
        }
    }

    @Test("Un no miembro recibe notAllowed, con el error tipado en la firma")
    func typedErrorFromStore() async throws {
        let repo = InMemoryMessaging()
        let cid = try await repo.openDirectConversation(me: a, with: b).id
        do throws(FC.MessagingError) {
            _ = try await send(repo, "01JF0000000000000000000003", "x", in: cid, from: d)
            Issue.record("Se esperaba notAllowed")
        } catch {
            // `error` es FC.MessagingError (no `any Error`): el switch es exhaustivo sin `default`.
            switch error {
            case .notAllowed: break
            case .offline, .transient, .outcomeUnknown, .invalidMessage, .idCollision, .unauthenticated:
                Issue.record("Error inesperado: \(error)")
            }
        }
    }

    @Test("live: entrega y después propaga el error TIPADO del flujo")
    func typedErrorFromStream() async throws {
        let repo = InMemoryMessaging(liveFailure: .notAllowed)
        let cid = try await repo.openDirectConversation(me: a, with: b).id
        _ = try await send(repo, "01JF0000000000000000000004", "x", in: cid, from: a)
        var batches: [[FC.ServerMessage]] = []
        do throws(FC.MessagingError) {
            for try await batch in repo.live(in: cid, after: nil) { batches.append(batch) }
            Issue.record("Se esperaba notAllowed")
        } catch {
            #expect(error == .notAllowed)
        }
        #expect(batches.count == 1 && batches[0].count == 1)
    }

    @Test("Páginas por cursor hacia delante y hacia atrás, sin huecos ni repetidos")
    func cursorPaging() async throws {
        let repo = InMemoryMessaging()
        let cid = try await repo.openDirectConversation(me: a, with: b).id
        for i in 1...7 { _ = try await send(repo, "01JF000000000000000000001\(i)", "m\(i)", in: cid, from: i.isMultiple(of: 2) ? a : b) }
        var forward: [FC.ServerMessage] = []
        var cursor: FC.MessageCursor?
        while true {
            let page = try await repo.page(in: cid, after: cursor, limit: 3)
            forward += page.messages
            cursor = page.messages.last?.cursor ?? cursor
            if page.isComplete { break }
        }
        #expect(forward.map(\.body) == (1...7).map { "m\($0)" })
        let older = try await repo.page(in: cid, before: forward[5].cursor, limit: 2)
        #expect(older.messages.map(\.body) == ["m4", "m5"])
    }
}
