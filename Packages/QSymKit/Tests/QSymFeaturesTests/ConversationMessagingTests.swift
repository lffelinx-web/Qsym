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
        var older: [ServerMessage] = []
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
    func setOlder(_ messages: [ServerMessage]) { state.withLock { $0.older = messages } }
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
        state.withLock { s in
            guard let before else { return MessagePage(messages: s.initialPage, isComplete: s.older.isEmpty) }
            return MessagePage(messages: s.older.filter { $0.cursor < before }.suffix(limit).map { $0 }, isComplete: true)
        }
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

private let fastRetry = MessageSyncEngine.Configuration(
    attemptTimeout: .seconds(5), overlapGrace: .seconds(1),
    retry: RetryPolicy(maxAttempts: 1, baseDelay: .milliseconds(20), maxDelay: .milliseconds(50), jitter: 0),
    offlinePoll: .milliseconds(20)
)

@MainActor
@Suite("C2–C3 · ConversationViewModel: envío, estados, caché y sin red")
struct ConversationMessagingTests {
    struct Fixture {
        let messages: StubMessageRepository
        let outbox = InMemoryOutboxStore()
        let cache = InMemoryMessageCache()
        let session: MessagingSession
        let conversations: StubConversationRepository

        init(messages: StubMessageRepository = StubMessageRepository(), open: Result<DirectConversation, MessagingError> = .success(readyConversation())) {
            self.messages = messages
            self.conversations = StubConversationRepository(open: open)
            self.session = MessagingSession(me: me.qsymID, repository: messages, outbox: outbox, cache: cache, engineConfiguration: fastRetry)
        }

        @MainActor
        func viewModel() -> ConversationViewModel {
            ConversationsContext(me: me, conversations: conversations, messaging: session, identities: StubIdentityRepository(restore: [.success(.noSession)]))
                .makeConversation(with: other)
        }
    }

    @Test("Persistir antes de mostrar: el pendiente aparece solo después de guardarse en el outbox")
    func persistsBeforeShowing() async {
        let fx = Fixture()
        fx.messages.hold()
        let vm = fx.viewModel()
        await vm.open()
        vm.draft = "Hola Bea"
        await vm.send()
        let stored = await fx.outbox.entries()
        #expect(stored.map(\.message.body.text) == ["Hola Bea"], "Ya está en el outbox cuando aparece")
        #expect(vm.items.map(\.status) == [.pending])
        #expect(vm.draft.isEmpty)
        await fx.messages.releaseOne()
        await fx.session.engine.stop()
    }

    @Test("Sin almacenamiento persistente (observación 1): aviso desde el principio, no se envía nada y el texto se conserva")
    func unavailableStorageNeverDegrades() async {
        let messages = StubMessageRepository()
        let session = MessagingSession.unavailable(me: me.qsymID, repository: messages, reason: .storageUnavailable)
        let vm = ConversationsContext(me: me, conversations: StubConversationRepository(open: .success(readyConversation())), messaging: session,
                                      identities: StubIdentityRepository(restore: [.success(.noSession)]))
            .makeConversation(with: other)
        #expect(vm.storageNotice == LocalStoreError.storageUnavailable.errorDescription, "Se avisa antes de escribir nada")
        await vm.open()
        vm.draft = "Sin carpeta"
        await vm.send()
        #expect(vm.items.isEmpty, "Nada aparece como pendiente sin estar en disco")
        #expect(vm.draft == "Sin carpeta")
        #expect(vm.composeError == LocalStoreError.storageUnavailable.errorDescription)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(messages.stored.isEmpty)
    }

    @Test("Si el outbox no puede guardar (sin espacio), no aparece, no se envía y el texto se conserva")
    func storageFailureKeepsDraft() async {
        let fx = Fixture()
        fx.outbox.setWriteFailure(.insufficientStorage)
        let vm = fx.viewModel()
        await vm.open()
        vm.draft = "No cabe"
        await vm.send()
        #expect(vm.items.isEmpty)
        #expect(vm.draft == "No cabe", "El texto no se descarta")
        #expect(vm.composeError == LocalStoreError.insufficientStorage.errorDescription)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(fx.messages.stored.isEmpty)
        #expect(await fx.outbox.entries().isEmpty)
    }

    @Test("«Enviado» solo con el recibo; el eco en vivo antes del recibo sigue pendiente")
    func sentOnlyWithReceipt() async {
        let fx = Fixture()
        fx.messages.hold()
        let vm = fx.viewModel()
        let running = Task { await vm.run() }
        await waitUntil { fx.messages.liveAfter.count == 1 }
        vm.draft = "Hola"
        await vm.send()
        await waitUntil { fx.messages.stored.count == 1 }
        let id = fx.messages.stored[0].id
        fx.messages.emit([ServerMessage(id: id, conversationID: conversationID, senderID: me.qsymID, body: "Hola", serverCreatedAt: ServerTimestamp(seconds: 101, nanos: 0))])
        await waitUntil { vm.items.first?.serverCreatedAt != nil }
        #expect(vm.items.map(\.status) == [.pending])
        await fx.messages.releaseOne()
        await waitUntil { vm.items.map(\.status) == [.sent] }
        #expect(vm.items.count == 1)
        running.cancel()
        await fx.session.engine.stop()
    }

    @Test("Texto no válido: no se encola nada")
    func invalidNotQueued() async {
        let fx = Fixture()
        let vm = fx.viewModel()
        await vm.open()
        for text in ["   ", "\u{200B}", String(repeating: "a", count: 4_097)] {
            vm.draft = text
            await vm.send()
            #expect(vm.composeError != nil)
        }
        #expect(await fx.outbox.entries().isEmpty)
    }

    @Test("Sin red: una conversación ya abierta se muestra desde la caché propia, con sus pendientes")
    func offlineFromOwnCache() async throws {
        let fx = Fixture(open: .failure(.offline))
        let history = [incoming("uno", second: 10), incoming("dos", second: 11)]
        try await fx.cache.merge(history, in: conversationID)
        let pending = OutgoingMessage(id: ULIDGenerator.shared.next(), conversationID: conversationID, senderID: me.qsymID, body: try MessageBody("pendiente"))
        _ = try await fx.outbox.enqueue(pending)
        let vm = fx.viewModel()
        await vm.showCachedIfKnown()
        await vm.open()
        #expect(vm.phase == .ready(conversationID))
        #expect(vm.isShowingCachedOnly)
        #expect(vm.items.map(\.body) == ["uno", "dos", "pendiente"])
        #expect(vm.items.last?.status == .pending)
    }

    @Test("Sin red y sin caché: no se puede abrir (reintentable)")
    func offlineUnknown() async {
        let fx = Fixture(open: .failure(.offline))
        let vm = fx.viewModel()
        await vm.showCachedIfKnown()
        await vm.open()
        #expect(vm.phase == .failed(message: MessagingError.offline.errorDescription!, retryable: true))
    }

    @Test("Error definitivo → «No enviado»; «Reintentar» reutiliza el ID; tras colisión, ID nuevo")
    func failuresAndRetry() async {
        let fx = Fixture()
        fx.messages.enqueue(.failure(.notAllowed))
        fx.messages.enqueue(.failure(.idCollision))
        let vm = fx.viewModel()
        let running = Task { await vm.run() }
        await waitUntil { fx.messages.liveAfter.count == 1 }
        vm.draft = "hola"
        await vm.send()
        await waitUntil { vm.items.first?.status == .failed(.notAllowed) }
        let first = vm.items[0].id
        await vm.retry(first)
        await waitUntil { vm.items.first?.status == .failed(.idCollision) }
        await vm.retry(first)
        await waitUntil { vm.items.first?.status == .sent }
        let ids = fx.messages.stored.map(\.id)
        #expect(ids.count == 3 && ids[0] == first && ids[1] == first && ids[2] != first)
        #expect(vm.items.count == 1)
        running.cancel()
        await fx.session.engine.stop()
    }

    @Test("Recepción: caché + en vivo; repetidos fusionados por ID; historial antiguo bajo demanda")
    func receptionAndHistory() async {
        let older = (0..<3).map { incoming("viejo \($0)", second: Int64($0)) }
        let recent = [incoming("uno", second: 10), incoming("dos", second: 11)]
        let messages = StubMessageRepository(initialPage: recent)
        messages.setOlder(older)
        let fx = Fixture(messages: messages)
        let vm = fx.viewModel()
        let running = Task { await vm.run() }
        await waitUntil { messages.liveAfter.count == 1 }
        #expect(messages.liveAfter == [recent[1].cursor])
        // La escucha empieza antes de que la publicación de la caché llegue al view model (tareas paralelas).
        await waitUntil { vm.items.count == 2 }
        #expect(vm.items.map(\.body) == ["uno", "dos"])
        let third = incoming("tres", second: 12)
        messages.emit([third])
        messages.emit([third, recent[1]])
        await waitUntil { vm.items.count == 3 }
        #expect(await fx.cache.syncedThrough(conversationID) == third.cursor)
        #expect(vm.hasOlder)
        await vm.loadOlder()
        #expect(vm.items.map(\.body) == ["viejo 0", "viejo 1", "viejo 2", "uno", "dos", "tres"])
        #expect(await fx.cache.syncedThrough(conversationID) == third.cursor, "El historial antiguo no mueve el cursor")
        running.cancel()
    }
}
