import FirebaseFirestore
import Foundation
import Testing
import QSymCore
import QSymIdentity
import QSymMessaging
@testable import QSymInfrastructure

private let alice = QSymID("AAAAAAAAAAAAAAAA")!
private let bob = QSymID("BBBBBBBBBBBBBBBB")!
private let carl = QSymID("CCCCCCCCCCCCCCCC")!
private let cid = ConversationID("dm1_AAAAAAAAAAAAAAAA_BBBBBBBBBBBBBBBB")

private func outgoing(_ text: String, from sender: QSymID = alice, id: MessageID = ULIDGenerator.shared.next(), in conversation: ConversationID = cid) -> OutgoingMessage {
    OutgoingMessage(id: id, conversationID: conversation, senderID: sender, body: try! MessageBody(text))
}

@Suite("C2 · Repositorio de mensajes en memoria")
struct InMemoryMessageRepositoryTests {
    @Test("Recibo con hora del servidor; reenvío idéntico → alreadyStored con la misma hora")
    func receipt() async throws {
        let repo = InMemoryMessageRepository()
        let message = outgoing("Hola")
        let first = try await repo.store(message)
        let again = try await repo.store(message)
        #expect(first.outcome == .stored)
        #expect(again == StoreReceipt(outcome: .alreadyStored, serverCreatedAt: first.serverCreatedAt))
        #expect(try await repo.page(in: cid, after: nil, limit: 10).messages.count == 1)
    }

    @Test("Mismo ID con otro contenido (o NFC frente a NFD, o con otro remitente) → idCollision")
    func collision() async throws {
        let repo = InMemoryMessageRepository()
        let id = ULIDGenerator.shared.next()
        _ = try await repo.store(outgoing("Caf\u{E9}", id: id))
        await #expect(throws: MessagingError.idCollision) { try await repo.store(outgoing("Cafe\u{301}", id: id)) }
        await #expect(throws: MessagingError.idCollision) { try await repo.store(outgoing("Otro", id: id)) }
        await #expect(throws: MessagingError.idCollision) { try await repo.store(outgoing("Caf\u{E9}", from: bob, id: id)) }
        let stored = try await repo.page(in: cid, after: nil, limit: 10).messages
        #expect(stored.count == 1 && stored[0].body.hasSameUTF8Bytes(as: "Caf\u{E9}"))
    }

    @Test("Un tercero o una conversación inexistente → notAllowed")
    func notAllowed() async {
        let repo = InMemoryMessageRepository(conversationExists: { $0 == cid })
        await #expect(throws: MessagingError.notAllowed) { try await repo.store(outgoing("x", from: carl)) }
        let other = ConversationID("dm1_AAAAAAAAAAAAAAAA_CCCCCCCCCCCCCCCC")
        await #expect(throws: MessagingError.notAllowed) { try await repo.store(outgoing("x", in: other)) }
        await #expect(throws: MessagingError.notAllowed) { try await repo.store(outgoing("x", in: ConversationID("no-canonica"))) }
    }

    @Test("Horas estrictamente crecientes aunque el reloj se repita; páginas sin huecos ni repetidos")
    func paging() async throws {
        let repo = InMemoryMessageRepository(now: { Date(timeIntervalSince1970: 1_765_152_000) })
        for i in 1...7 { _ = try await repo.store(outgoing("m\(i)", from: i.isMultiple(of: 2) ? alice : bob)) }
        var forward: [ServerMessage] = []
        var cursor: MessageCursor?
        while true {
            let page = try await repo.page(in: cid, after: cursor, limit: 3)
            forward += page.messages
            cursor = page.messages.last?.cursor ?? cursor
            if page.isComplete { break }
        }
        #expect(forward.map(\.body) == (1...7).map { "m\($0)" })
        let increasing = zip(forward, forward.dropFirst()).allSatisfy { $0.serverCreatedAt < $1.serverCreatedAt }
        #expect(increasing)
        let older = try await repo.page(in: cid, before: forward[5].cursor, limit: 2)
        #expect(older.messages.map(\.body) == ["m4", "m5"])
        let latest = try await repo.page(in: cid, before: nil, limit: 2)
        #expect(latest.messages.map(\.body) == ["m6", "m7"] && !latest.isComplete)
    }

    @Test("En vivo: emite lo posterior al cursor y cada mensaje nuevo")
    func live() async throws {
        let repo = InMemoryMessageRepository()
        let first = try await repo.store(outgoing("uno"))
        let firstMessage = try await repo.page(in: cid, after: nil, limit: 1).messages[0]
        #expect(firstMessage.serverCreatedAt == first.serverCreatedAt)
        var iterator = repo.live(in: cid, after: firstMessage.cursor).makeAsyncIterator()
        #expect(try await iterator.next() == [])
        _ = try await repo.store(outgoing("dos", from: bob))
        #expect(try await iterator.next()?.map(\.body) == ["dos"])
    }

    @Test("El entorno local envía mensajes solo en conversaciones abiertas")
    func localEnvironment() async throws {
        let env = QSymEnvironment.local()
        await #expect(throws: MessagingError.notAllowed) { try await env.messages.store(outgoing("hola")) }
    }
}

@Suite("C2 · Repositorio de mensajes de Firestore (sin red)")
struct FirestoreMessageMappingTests {
    private var good: [String: Any] { [
        "senderId": "AAAAAAAAAAAAAAAA", "body": "Hola", "clientCreatedAt": Timestamp(seconds: 9, nanoseconds: 0),
        "createdAt": Timestamp(seconds: 10, nanoseconds: 500),
    ] }
    private let mid = "01JF0000000000000000000001"

    @Test("Esquema: acepta el documento exacto y conserva hora y bytes")
    func schema() throws {
        let message = try #require(FirestoreMessageSchema.message(id: mid, conversationID: cid, data: good))
        #expect(message.senderID == alice && message.body == "Hola")
        #expect(message.serverCreatedAt == QSymMessaging.ServerTimestamp(seconds: 10, nanos: 500))
        #expect(message.id.rawValue == mid)
    }

    @Test("Esquema: rechaza ID no válido, remitente ajeno, campos de más o de menos, cuerpo no válido y sin hora")
    func schemaRejects() {
        #expect(FirestoreMessageSchema.message(id: "80000000000000000000000000", conversationID: cid, data: good) == nil)
        #expect(FirestoreMessageSchema.message(id: mid, conversationID: ConversationID("dm1_x"), data: good) == nil)
        var stranger = good; stranger["senderId"] = "CCCCCCCCCCCCCCCC"
        var extra = good; extra["edited"] = true
        var missing = good; missing["clientCreatedAt"] = nil
        var empty = good; empty["body"] = ""
        var nul = good; nul["body"] = "a\u{0}"
        var pending = good; pending["createdAt"] = NSNull()
        for bad in [stranger, extra, missing, empty, nul, pending] {
            #expect(FirestoreMessageSchema.message(id: mid, conversationID: cid, data: bad) == nil)
        }
    }

    @Test("§16.2: una única función decide qué instantáneas se emiten")
    func snapshotDisposition() {
        #expect(FirestoreMessageSchema.disposition(isFromCache: false, hasPendingWrites: false) == .accept)
        #expect(FirestoreMessageSchema.disposition(isFromCache: true, hasPendingWrites: false) == .ignoreFromCache)
        #expect(FirestoreMessageSchema.disposition(isFromCache: false, hasPendingWrites: true) == .ignorePendingWrites)
        #expect(FirestoreMessageSchema.disposition(isFromCache: true, hasPendingWrites: true) == .ignorePendingWrites)
    }

    @Test("La colisión dentro de la transacción se clasifica como idCollision (definitiva)")
    func collisionMapping() {
        #expect(FirestoreConversationRepository.map(ConversationTransactionFailure.idCollision.nsError) == .idCollision)
        #expect(!MessagingError.idCollision.isRetryable)
    }

    @Test("ServerTimestamp ↔ Timestamp sin pérdida")
    func timestamps() {
        let stamp = QSymMessaging.ServerTimestamp(seconds: 1_765_152_000, nanos: 123_456_000)
        #expect(QSymMessaging.ServerTimestamp(stamp.firestoreTimestamp) == stamp)
    }
}
