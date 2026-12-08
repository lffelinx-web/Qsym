import Foundation
import Testing
import QSymCore
@testable import QSymFeatures
@testable import QSymIdentity
import QSymMessaging

/// Repositorio de conversaciones de prueba con resultados programables.
actor StubConversationRepository: ConversationRepository {
    var openResult: Result<DirectConversation, MessagingError>
    private(set) var openCalls = 0
    nonisolated let lists: [Result<[DirectConversation], MessagingError>]

    init(open: Result<DirectConversation, MessagingError>, lists: [Result<[DirectConversation], MessagingError>] = []) {
        openResult = open
        self.lists = lists
    }

    func setOpen(_ result: Result<DirectConversation, MessagingError>) { openResult = result }

    func openDirectConversation(me: QSymID, with other: QSymID) async throws(MessagingError) -> DirectConversation {
        openCalls += 1
        return try openResult.get()
    }

    nonisolated func conversations(of me: QSymID) -> MessagingStream<[DirectConversation]> {
        let (stream, continuation) = MessagingStream<[DirectConversation]>.makeStream()
        for item in lists { continuation.yield(item) }
        continuation.finish()
        return stream
    }
}

private let me = sampleProfile()
private let other = IdentityProfile(qsymID: QSymID("BBBBBBBBBBBBBBBB")!, username: try! Username("bea"), displayName: try! DisplayName("Bea"), createdAt: nil)

private func conversation() -> DirectConversation {
    let id = try! DirectConversationID.make(me.qsymID, other.qsymID)
    let members = DirectConversationID.members(of: id)!
    return DirectConversation(id: id, members: [members.0, members.1], createdBy: me.qsymID, createdAt: Date(timeIntervalSince1970: 1))
}

@MainActor
@Suite("C1 · ConversationViewModel")
struct ConversationViewModelTests {
    private func context(_ repo: StubConversationRepository, identities: StubIdentityRepository = StubIdentityRepository(restore: [.success(.noSession)])) -> ConversationsContext {
        ConversationsContext(me: me, conversations: repo, messages: StubMessageRepository(), identities: identities)
    }

    @Test("Abre la conversación y conserva el perfil conocido")
    func opens() async {
        let vm = context(StubConversationRepository(open: .success(conversation()))).makeConversation(with: other)
        #expect(vm.phase == .opening)
        await vm.open()
        #expect(vm.phase == .ready(conversation().id))
        #expect(vm.otherProfile == other)
    }

    @Test("Un error definitivo no ofrece reintentar; uno transitorio sí")
    func failures() async {
        let repo = StubConversationRepository(open: .failure(.notAllowed))
        let vm = context(repo).makeConversation(with: other)
        await vm.open()
        #expect(vm.phase == .failed(message: MessagingError.notAllowed.errorDescription!, retryable: false))

        await repo.setOpen(.failure(.offline))
        await vm.open()
        #expect(vm.phase == .failed(message: MessagingError.offline.errorDescription!, retryable: true))

        await repo.setOpen(.success(conversation()))
        await vm.open()
        #expect(vm.phase == .ready(conversation().id))
        #expect(await repo.openCalls == 3)
    }

    @Test("Desde un QSym ID sin perfil, busca el perfil del otro participante")
    func looksUpProfile() async {
        let identities = StubIdentityRepository(restore: [.success(.noSession)])
        await identities.setLookup(.success(other))
        let vm = context(StubConversationRepository(open: .success(conversation())), identities: identities).makeConversation(with: other.qsymID)
        #expect(vm.otherProfile == nil)
        await vm.open()
        #expect(vm.otherProfile == other)
    }

    @Test("«Enviar mensaje» nunca se ofrece a la propia identidad")
    func canMessage() {
        let ctx = context(StubConversationRepository(open: .success(conversation())))
        #expect(ctx.canMessage(other))
        #expect(!ctx.canMessage(me))
    }
}

@MainActor
@Suite("C1 · ConversationListViewModel")
struct ConversationListViewModelTests {
    @Test("Muestra cada conversación con el otro participante y su perfil")
    func rows() async {
        let identities = StubIdentityRepository(restore: [.success(.noSession)])
        await identities.setLookup(.success(other))
        let repo = StubConversationRepository(open: .success(conversation()), lists: [.success([]), .success([conversation()])])
        let vm = ConversationsContext(me: me, conversations: repo, messages: StubMessageRepository(), identities: identities).makeList()
        await vm.observe()
        guard case .loaded(let rows) = vm.phase else { Issue.record("Estado: \(vm.phase)"); return }
        #expect(rows.count == 1)
        #expect(rows.first?.other == other.qsymID)
        #expect(rows.first?.profile == other)
    }

    @Test("Un error del flujo se muestra con su clasificación")
    func failure() async {
        let repo = StubConversationRepository(open: .success(conversation()), lists: [.failure(.offline)])
        let vm = ConversationsContext(me: me, conversations: repo, messages: StubMessageRepository(), identities: StubIdentityRepository(restore: [.success(.noSession)])).makeList()
        await vm.observe()
        #expect(vm.phase == .failed(message: MessagingError.offline.errorDescription!, retryable: true))
    }
}
