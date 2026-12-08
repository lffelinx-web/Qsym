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

// MARK: - Hora del servidor y cursores
// El doble mínimo de C0 para MessageRepository se retiró en C2: lo sustituyen
// InMemoryMessageRepository (QSymInfrastructure) y FirestoreMessageRepository.

@Suite("ServerTimestamp y MessageCursor")
struct ServerTimestampTests {
    @Test("ServerTimestamp ida y vuelta con Date")
    func timestamp() {
        let stamp = ServerTimestamp(seconds: 1_765_152_000, nanos: 500_000_000)
        #expect(ServerTimestamp(stamp.date) == stamp)
        #expect(ServerTimestamp(seconds: 1, nanos: 0) < ServerTimestamp(seconds: 1, nanos: 1))
    }

    @Test("El cursor ordena por hora y, a igual hora, por ID")
    func cursorOrder() throws {
        let t = ServerTimestamp(seconds: 10, nanos: 0)
        let low = try #require(MessageID("01JF0000000000000000000001")), high = try #require(MessageID("01JF0000000000000000000002"))
        #expect(MessageCursor(serverCreatedAt: t, messageID: low) < MessageCursor(serverCreatedAt: t, messageID: high))
        #expect(MessageCursor(serverCreatedAt: t, messageID: high) < MessageCursor(serverCreatedAt: ServerTimestamp(seconds: 10, nanos: 1), messageID: low))
    }
}
