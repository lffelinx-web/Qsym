import FirebaseFirestore
import Foundation
import Testing
import QSymCore
import QSymIdentity
import QSymMessaging
@testable import QSymInfrastructure

private let alice = QSymID("AAAAAAAAAAAAAAAA")!
private let bob = QSymID("BBBBBBBBBBBBBBBB")!
private let dora = QSymID("0000000000000009")!
private let ghost = QSymID("ZZZZZZZZZZZZZZZZ")!

private func makeRepository() -> InMemoryConversationRepository {
    InMemoryConversationRepository { $0 != ghost }
}

@Suite("C1 · Repositorio de conversaciones en memoria")
struct InMemoryConversationRepositoryTests {
    @Test("Abrir desde los dos lados da la misma conversación, canónica")
    func symmetric() async throws {
        let repo = makeRepository()
        let fromA = try await repo.openDirectConversation(me: alice, with: bob)
        let fromB = try await repo.openDirectConversation(me: bob, with: alice)
        #expect(fromA == fromB)
        #expect(fromA.id == ConversationID("dm1_AAAAAAAAAAAAAAAA_BBBBBBBBBBBBBBBB"))
        #expect(fromA.members == [alice, bob])
        #expect(fromA.createdBy == alice)
    }

    @Test("Consigo mismo → selfConversation; identidad inexistente → participantNotFound")
    func rejected() async {
        let repo = makeRepository()
        await #expect(throws: MessagingError.selfConversation) { try await repo.openDirectConversation(me: alice, with: alice) }
        await #expect(throws: MessagingError.participantNotFound) { try await repo.openDirectConversation(me: alice, with: ghost) }
    }

    @Test("10 aperturas concurrentes → 10 éxitos y una sola conversación")
    func concurrentOpens() async throws {
        let repo = makeRepository()
        let results = try await withThrowingTaskGroup(of: DirectConversation.self) { group in
            for i in 0..<10 {
                group.addTask { try await repo.openDirectConversation(me: i.isMultiple(of: 2) ? alice : bob, with: i.isMultiple(of: 2) ? bob : alice) }
            }
            return try await group.reduce(into: [DirectConversation]()) { $0.append($1) }
        }
        #expect(results.count == 10)
        #expect(Set(results).count == 1)
    }

    @Test("La lista se actualiza al abrir y solo muestra las propias")
    func listUpdates() async throws {
        let repo = makeRepository()
        var iterator = repo.conversations(of: alice).makeAsyncIterator()
        #expect(try await iterator.next() == [])
        _ = try await repo.openDirectConversation(me: alice, with: bob)
        #expect(try await iterator.next()?.map(\.id) == [ConversationID("dm1_AAAAAAAAAAAAAAAA_BBBBBBBBBBBBBBBB")])
        _ = try await repo.openDirectConversation(me: bob, with: dora)   // ajena a Alice
        var bobs = repo.conversations(of: bob).makeAsyncIterator()
        #expect(try await bobs.next()?.count == 2)
        var doras = repo.conversations(of: dora).makeAsyncIterator()
        #expect(try await doras.next()?.map(\.id) == [ConversationID("dm1_0000000000000009_BBBBBBBBBBBBBBBB")])
    }
}

@Suite("C1 · Repositorio de conversaciones de Firestore (sin red)")
struct FirestoreConversationMappingTests {
    @Test("Clasificación de errores (§6.4): 403 siempre definitivo")
    func errorMapping() {
        func firestore(_ code: FirestoreErrorCode.Code) -> NSError { NSError(domain: FirestoreErrorDomain, code: code.rawValue) }
        #expect(FirestoreConversationRepository.map(firestore(.permissionDenied)) == .notAllowed)
        #expect(FirestoreConversationRepository.map(firestore(.unauthenticated)) == .unauthenticated)
        #expect(FirestoreConversationRepository.map(firestore(.unavailable), networkAvailable: true) == .transient)
        #expect(FirestoreConversationRepository.map(firestore(.unavailable), networkAvailable: false) == .offline)
        #expect(FirestoreConversationRepository.map(firestore(.aborted)) == .transient)
        #expect(FirestoreConversationRepository.map(firestore(.resourceExhausted)) == .transient)
        #expect(FirestoreConversationRepository.map(NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)) == .offline)
        #expect(FirestoreConversationRepository.map(ConversationTransactionFailure.participantNotFound.nsError) == .participantNotFound)
        #expect(FirestoreConversationRepository.map(MessagingError.selfConversation) == .selfConversation)
        #expect(!MessagingError.notAllowed.isRetryable && MessagingError.transient.isRetryable)
    }

    @Test("Esquema: acepta solo el documento canónico exacto")
    func schema() throws {
        let id = "dm1_AAAAAAAAAAAAAAAA_BBBBBBBBBBBBBBBB"
        let good: [String: Any] = ["members": ["AAAAAAAAAAAAAAAA", "BBBBBBBBBBBBBBBB"], "createdBy": "BBBBBBBBBBBBBBBB", "createdAt": Timestamp(seconds: 10, nanoseconds: 0)]
        let parsed = try FirestoreConversationSchema.conversation(id: id, data: good)
        #expect(parsed.members == [alice, bob] && parsed.createdBy == bob && parsed.createdAt == Date(timeIntervalSince1970: 10))

        var reversed = good; reversed["members"] = ["BBBBBBBBBBBBBBBB", "AAAAAAAAAAAAAAAA"]
        var stranger = good; stranger["createdBy"] = "CCCCCCCCCCCCCCCC"
        var extra = good; extra["title"] = "x"
        for bad in [reversed, stranger, extra] {
            #expect(throws: MessagingError.notAllowed) { try FirestoreConversationSchema.conversation(id: id, data: bad) }
        }
        #expect(throws: MessagingError.notAllowed) {
            try FirestoreConversationSchema.conversation(id: "dm1_BBBBBBBBBBBBBBBB_AAAAAAAAAAAAAAAA", data: good)
        }
    }

    @Test("El entorno local ofrece conversaciones sin Firebase")
    func localEnvironmentHasConversations() async throws {
        let env = QSymEnvironment.local()
        await #expect(throws: MessagingError.participantNotFound) {
            try await env.conversations.openDirectConversation(me: alice, with: bob)
        }
    }
}
