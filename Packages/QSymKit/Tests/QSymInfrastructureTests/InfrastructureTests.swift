import Foundation
import Testing
import QSymCore
import QSymIdentity
import QSymMessaging
@testable import QSymInfrastructure

@Suite("Infrastructure")
struct InfrastructureTests {
    private let alice = UserID("alice")
    private let bob = UserID("bob")
    private let mallory = UserID("mallory")
    private let chat = ConversationID("c1")

    private func makeStore() -> InMemoryMessageStore {
        let counter = Counter()
        return InMemoryMessageStore(
            conversations: [
                Conversation(id: chat, participantIDs: [alice, bob], updatedAt: Date(timeIntervalSince1970: 0)),
                Conversation(id: ConversationID("c2"), participantIDs: [bob], updatedAt: Date(timeIntervalSince1970: 10)),
            ],
            now: { Date(timeIntervalSince1970: 100) },
            makeID: { MessageID("m\(counter.next())") }
        )
    }

    @Test("El entorno local usa backend local y Firebase requiere configuración")
    func localEnvironment() async {
        let env = QSymEnvironment.local()
        #expect(env.backend == .local)
        #expect(env.connectivity == nil)
        #expect(BackendKind.local.requiresConfiguration == false)
        #expect(BackendKind.firebase.requiresConfiguration)
        #expect(await env.identity.authenticationState() == .signedOut)
    }

    @Test("signOut deja la identidad sin sesión")
    func signOut() async throws {
        let session = IdentitySession(user: UserProfile(id: alice, displayName: "Alice"), startedAt: .now)
        let provider = LocalIdentityProvider(initialState: .signedIn(session))
        #expect(await provider.authenticationState().isSignedIn)
        try await provider.signOut()
        #expect(await provider.authenticationState() == .signedOut)
    }

    @Test("send añade mensajes en orden y actualiza la conversación")
    func sendAndList() async throws {
        let store = makeStore()
        let first = try await store.send(MessageDraft(body: "Hola"), from: alice, in: chat)
        let second = try await store.send(MessageDraft(body: "¿Qué tal?"), from: bob, in: chat)

        let messages = try await store.messages(in: chat)
        #expect(messages.map(\.id) == [first.id, second.id])
        #expect(messages.allSatisfy { $0.status == .sent })

        let bobs = try await store.conversations(for: bob)
        #expect(bobs.first?.id == chat, "La conversación con actividad reciente va primero")
    }

    @Test("Un no participante no puede enviar")
    func rejectsOutsider() async throws {
        let store = makeStore()
        await #expect(throws: QSymError.self) {
            try await store.send(MessageDraft(body: "Hola"), from: mallory, in: chat)
        }
    }

    @Test("Conversación inexistente devuelve notFound")
    func unknownConversation() async {
        let store = makeStore()
        await #expect(throws: QSymError.notFound) {
            try await store.messages(in: ConversationID("nope"))
        }
    }
}

/// Contador seguro entre hilos para generar identificadores deterministas.
private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func next() -> Int {
        lock.withLock {
            value += 1
            return value
        }
    }
}
