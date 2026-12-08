import Foundation
import Synchronization
import Testing
import QSymCore
@testable import QSymFeatures
@testable import QSymIdentity
import QSymMessaging

/// Repositorio de mensajes de prueba: resultados de `store` programables, retenibles y
/// observables; `live` controlado desde la prueba.
final class StubMessageRepository: MessageRepository {
    struct State {
        var stored: [OutgoingMessage] = []
        var results: [Result<StoreReceipt, MessagingError>] = []
        var inFlight = 0
        var maxInFlight = 0
        var initialPage: [ServerMessage] = []
        var liveAfter: [MessageCursor?] = []
        var liveContinuation: MessagingStream<[ServerMessage]>.Continuation?
        var nextSecond: Int64 = 100
        var gate: CheckedContinuation<Void, Never>?
        var holdStores = false
    }

    let state = Mutex(State())

    init(initialPage: [ServerMessage] = []) {
        state.withLock { $0.initialPage = initialPage }
    }

    func enqueue(_ result: Result<StoreReceipt, MessagingError>) { state.withLock { $0.results.append(result) } }
    func hold() { state.withLock { $0.holdStores = true } }
    /// Libera el `store` retenido (espera a que llegue, hasta 2 s).
    func releaseOne() async {
        for _ in 0..<400 {
            let gate = state.withLock { s -> CheckedContinuation<Void, Never>? in defer { s.gate = nil }; return s.gate }
            if let gate { gate.resume(); return }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }
    var stored: [OutgoingMessage] { state.withLock { $0.stored } }
    var maxInFlight: Int { state.withLock { $0.maxInFlight } }
    var liveAfter: [MessageCursor?] { state.withLock { $0.liveAfter } }
    func emit(_ messages: [ServerMessage]) { _ = state.withLock { $0.liveContinuation }?.yield(.success(messages)) }
    func failLive(_ error: MessagingError) { state.withLock { $0.liveContinuation }?.yield(.failure(error)) }

    func store(_ message: OutgoingMessage) async throws(MessagingError) -> StoreReceipt {
        let mustWait = state.withLock { s in
            s.stored.append(message)
            s.inFlight += 1
            s.maxInFlight = max(s.maxInFlight, s.inFlight)
            return s.holdStores
        }
        if mustWait {
            await withCheckedContinuation { continuation in state.withLock { $0.gate = continuation } }
        }
        let result = state.withLock { s -> Result<StoreReceipt, MessagingError> in
            s.inFlight -= 1
            if !s.results.isEmpty { return s.results.removeFirst() }
            s.nextSecond += 1
            return .success(StoreReceipt(outcome: .stored, serverCreatedAt: ServerTimestamp(seconds: s.nextSecond, nanos: 0)))
        }
        return try result.get()
    }

    func page(in id: ConversationID, after: MessageCursor?, limit: Int) async throws(MessagingError) -> MessagePage {
        MessagePage(messages: [], isComplete: true)
    }

    func page(in id: ConversationID, before: MessageCursor?, limit: Int) async throws(MessagingError) -> MessagePage {
        MessagePage(messages: state.withLock { $0.initialPage }, isComplete: true)
    }

    func live(in id: ConversationID, after: MessageCursor?) -> MessagingStream<[ServerMessage]> {
        let (stream, continuation) = MessagingStream<[ServerMessage]>.makeStream()
        state.withLock { s in
            s.liveAfter.append(after)
            s.liveContinuation = continuation
        }
        return stream
    }
}

private let me = sampleProfile()
private let other = IdentityProfile(qsymID: QSymID("BBBBBBBBBBBBBBBB")!, username: try! Username("bea"), displayName: try! DisplayName("Bea"), createdAt: nil)
private let conversationID = try! DirectConversationID.make(me.qsymID, other.qsymID)

private func readyConversation() -> DirectConversation {
    let members = DirectConversationID.members(of: conversationID)!
    return DirectConversation(id: conversationID, members: [members.0, members.1], createdBy: me.qsymID, createdAt: Date(timeIntervalSince1970: 1))
}

private func incoming(_ text: String, second: Int64) -> ServerMessage {
    ServerMessage(id: ULIDGenerator.shared.next(), conversationID: conversationID, senderID: other.qsymID, body: text, serverCreatedAt: ServerTimestamp(seconds: second, nanos: 0))
}

/// Espera (hasta 5 s) a que se cumpla una condición en el actor principal; si no, registra un fallo.
@MainActor
private func waitUntil(sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool) async {
    for _ in 0..<500 {
        if condition() { return }
        try? await Task.sleep(for: .milliseconds(10))
    }
    if !condition() { Issue.record("La condición no se cumplió a tiempo", sourceLocation: sourceLocation) }
}

@MainActor
@Suite("C2 · ConversationViewModel: envío y recepción")
struct ConversationMessagingTests {
    private func ready(_ messages: StubMessageRepository) async -> ConversationViewModel {
        let ctx = ConversationsContext(
            me: me, conversations: StubConversationRepository(open: .success(readyConversation())),
            messages: messages, identities: StubIdentityRepository(restore: [.success(.noSession)])
        )
        let vm = ctx.makeConversation(with: other)
        await vm.open()
        return vm
    }

    @Test("Enviar: pendiente hasta el recibo; «Enviado» solo con la hora del servidor")
    func sentOnlyWithReceipt() async {
        let messages = StubMessageRepository()
        messages.hold()
        let vm = await ready(messages)
        vm.draft = "  Hola Bea  "
        vm.send()
        #expect(vm.draft.isEmpty)
        #expect(vm.items.map(\.status) == [.pending])
        #expect(vm.items.first?.body == "Hola Bea")
        #expect(vm.items.first?.serverCreatedAt == nil)
        await waitUntil { messages.stored.count == 1 }

        // El eco en vivo llega ANTES que el recibo: posición definitiva, pero sigue pendiente.
        let sentID = messages.stored[0].id
        let receiving = Task { await vm.receive() }
        await waitUntil { messages.liveAfter.count == 1 }
        messages.emit([ServerMessage(id: sentID, conversationID: conversationID, senderID: me.qsymID, body: "Hola Bea", serverCreatedAt: ServerTimestamp(seconds: 101, nanos: 0))])
        await waitUntil { vm.items.first?.serverCreatedAt != nil }
        #expect(vm.items.map(\.status) == [.pending])

        await messages.releaseOne()
        await waitUntil { vm.items.map(\.status) == [.sent] }
        #expect(vm.items.count == 1, "Sin duplicados")
        receiving.cancel()
    }

    @Test("Texto no válido: no se encola nada y se explica")
    func invalidNotQueued() async {
        let messages = StubMessageRepository()
        let vm = await ready(messages)
        for text in ["   ", "\u{200B}", String(repeating: "a", count: 4_097)] {
            vm.draft = text
            vm.send()
            #expect(vm.composeError != nil)
        }
        #expect(vm.items.isEmpty)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(messages.stored.isEmpty)
    }

    @Test("Envío en serie: nunca dos store a la vez y en el orden escrito")
    func serial() async {
        let messages = StubMessageRepository()
        let vm = await ready(messages)
        for i in 1...10 {
            vm.draft = "m\(i)"
            vm.send()
        }
        await waitUntil { vm.items.count == 10 && vm.items.allSatisfy { $0.status == .sent } }
        #expect(messages.maxInFlight == 1)
        #expect(messages.stored.map(\.body.text) == (1...10).map { "m\($0)" })
        #expect(vm.items.map(\.body) == (1...10).map { "m\($0)" })
    }

    @Test("Error definitivo → «No enviado» sin reintento automático; «Reintentar» reutiliza el ID")
    func definitiveFailureAndRetry() async {
        let messages = StubMessageRepository()
        messages.enqueue(.failure(.notAllowed))
        let vm = await ready(messages)
        vm.draft = "hola"
        vm.send()
        await waitUntil { vm.items.first?.status == .failed(.notAllowed) }
        let id = vm.items[0].id
        vm.retry(id)
        await waitUntil { vm.items.first?.status == .sent }
        #expect(messages.stored.map(\.id) == [id, id], "Mismo ID en el reintento")
    }

    @Test("Colisión de ID → «Reintentar» genera un ID nuevo con el mismo texto")
    func collisionRetryNewID() async {
        let messages = StubMessageRepository()
        messages.enqueue(.failure(.idCollision))
        let vm = await ready(messages)
        vm.draft = "hola"
        vm.send()
        await waitUntil { vm.items.first?.status == .failed(.idCollision) }
        let firstID = vm.items[0].id
        vm.retry(firstID)
        await waitUntil { vm.items.first?.status == .sent }
        let ids = messages.stored.map(\.id)
        #expect(ids.count == 2 && ids[0] == firstID && ids[1] != firstID)
        #expect(messages.stored.map(\.body.text) == ["hola", "hola"])
        #expect(vm.items.count == 1)
    }

    @Test("Error reintentable detiene la cola para no adelantar mensajes posteriores")
    func retryableStopsQueue() async {
        let messages = StubMessageRepository()
        messages.enqueue(.failure(.offline))
        let vm = await ready(messages)
        vm.draft = "primero"; vm.send()
        await waitUntil { vm.items.first?.status == .failed(.offline) }
        vm.draft = "segundo"; vm.send()
        try? await Task.sleep(for: .milliseconds(50))
        // «segundo» se envía (cola nueva), pero «primero» no se reenvía solo.
        #expect(messages.stored.map(\.body.text).filter { $0 == "primero" }.count == 1)
        vm.retry(vm.items.first { $0.body == "primero" }!.id)
        await waitUntil { vm.items.allSatisfy { $0.status == .sent } }
    }

    @Test("Recepción: página inicial, después en vivo desde el último cursor del servidor; sin duplicados")
    func receive() async {
        let first = incoming("uno", second: 10), second = incoming("dos", second: 11)
        let messages = StubMessageRepository(initialPage: [first, second])
        let vm = await ready(messages)
        let receiving = Task { await vm.receive() }
        await waitUntil { messages.liveAfter.count == 1 }
        #expect(messages.liveAfter == [second.cursor])
        #expect(vm.items.map(\.body) == ["uno", "dos"])
        let allReceived = vm.items.allSatisfy { $0.status == .received }
        #expect(allReceived)

        let third = incoming("tres", second: 12)
        messages.emit([third])
        messages.emit([third, second]) // repetidos: se fusionan por ID
        await waitUntil { vm.items.count == 3 }
        try? await Task.sleep(for: .milliseconds(30))
        #expect(vm.items.map(\.body) == ["uno", "dos", "tres"])
        #expect(vm.cursor == third.cursor)
        receiving.cancel()
    }

    @Test("Un recibo propio no mueve el cursor; al reconectar, live sigue desde el último dato del servidor")
    func receiptDoesNotMoveCursor() async {
        let first = incoming("uno", second: 10)
        let messages = StubMessageRepository(initialPage: [first])
        let vm = await ready(messages)
        let receiving = Task { await vm.receive() }
        await waitUntil { messages.liveAfter.count == 1 }
        vm.draft = "mío"; vm.send()
        await waitUntil { vm.items.last?.status == .sent }
        #expect(vm.cursor == first.cursor)

        messages.failLive(.transient)
        await waitUntil { vm.receiveFailure?.retryable == true }
        await receiving.value
        let again = Task { await vm.receive() }
        await waitUntil { messages.liveAfter.count == 2 }
        #expect(messages.liveAfter.last == first.cursor)
        again.cancel()
    }
}
