import Foundation
import Observation
import QSymCore
import QSymIdentity
import QSymMessaging

/// Dependencias de las conversaciones para la identidad activa (C1 y C2).
/// La crea la raíz de composición; las pantallas solo ven protocolos.
@MainActor
public struct ConversationsContext {
    public let me: IdentityProfile
    let conversations: any ConversationRepository
    let messages: any MessageRepository
    let identities: any IdentityRepository
    let generator: ULIDGenerator

    public init(
        me: IdentityProfile,
        conversations: any ConversationRepository,
        messages: any MessageRepository,
        identities: any IdentityRepository,
        generator: ULIDGenerator = .shared
    ) {
        self.me = me
        self.conversations = conversations
        self.messages = messages
        self.identities = identities
        self.generator = generator
    }

    public func makeList() -> ConversationListViewModel {
        ConversationListViewModel(me: me.qsymID, repository: conversations, identities: identities)
    }

    public func makeConversation(with other: IdentityProfile) -> ConversationViewModel {
        makeConversation(other.qsymID, knownProfile: other)
    }

    public func makeConversation(with other: QSymID) -> ConversationViewModel {
        makeConversation(other, knownProfile: nil)
    }

    private func makeConversation(_ other: QSymID, knownProfile: IdentityProfile?) -> ConversationViewModel {
        ConversationViewModel(
            me: me.qsymID, other: other, knownProfile: knownProfile,
            repository: conversations, messages: messages, identities: identities, generator: generator
        )
    }

    /// «Enviar mensaje» solo se ofrece a otra identidad, nunca a la propia.
    public func canMessage(_ profile: IdentityProfile) -> Bool { profile.qsymID != me.qsymID }
}

/// Conversación directa: apertura (C1), envío y recepción en tiempo real (C2).
///
/// - **Envío en serie:** un solo `store` en curso por conversación, en el orden en que se escribieron.
/// - **«Enviado» solo con recibo** del servidor (`StoreReceipt` con su hora). El eco en vivo de un
///   mensaje propio lo coloca en su posición, pero no lo marca como enviado (§6.5).
/// - **Recepción:** los 50 más recientes del servidor y después `live` desde el último cursor
///   recibido del servidor. El cursor nunca avanza con un recibo propio ni con datos de caché (§15 P3).
/// - C2 no persiste pendientes ni reintenta solo: «Reintentar» reenvía con el **mismo ID** (el
///   servidor responde `alreadyStored` si ya estaba). El outbox y el reintento automático son de C3.
@MainActor
@Observable
public final class ConversationViewModel {
    public enum Phase: Equatable {
        case opening
        case ready(DirectConversation)
        case failed(message: String, retryable: Bool)
    }

    public struct ReceiveFailure: Equatable {
        public let message: String
        public let retryable: Bool
    }

    /// Mensajes iniciales al abrir (§6.3, primera apertura).
    public static let initialPageSize = 50

    public private(set) var phase: Phase = .opening
    /// Perfil público del otro participante, si se conoce.
    public private(set) var otherProfile: IdentityProfile?
    public let other: QSymID
    public let me: QSymID

    /// Línea de tiempo en orden canónico (§2).
    public private(set) var items: [TimelineItem] = []
    /// Texto del campo de escritura.
    public var draft: String = ""
    /// Motivo por el que no se aceptó el texto (no se encola nada).
    public private(set) var composeError: String?
    /// Fallo de la recepción en vivo.
    public private(set) var receiveFailure: ReceiveFailure?
    /// `true` cuando la primera instantánea del servidor ya llegó.
    public private(set) var isSynchronized = false

    private let repository: any ConversationRepository
    private let messages: any MessageRepository
    private let identities: any IdentityRepository
    private let generator: ULIDGenerator
    private let now: () -> Date

    private var confirmed: [MessageID: ServerMessage] = [:]
    private var outgoing: [MessageID: MessageTimeline.Outgoing] = [:]
    /// Último cursor recibido del SERVIDOR (páginas y `live`), nunca de un recibo propio.
    private(set) var cursor: MessageCursor?
    private var isFlushing = false

    init(
        me: QSymID, other: QSymID, knownProfile: IdentityProfile?,
        repository: any ConversationRepository, messages: any MessageRepository, identities: any IdentityRepository,
        generator: ULIDGenerator = .shared, now: @escaping () -> Date = { Date() }
    ) {
        self.me = me
        self.other = other
        self.otherProfile = knownProfile
        self.repository = repository
        self.messages = messages
        self.identities = identities
        self.generator = generator
        self.now = now
    }

    /// Abre la conversación y, si está lista, escucha los mensajes hasta que se cancele la tarea.
    public func run() async {
        await open()
        if case .ready = phase { await receive() }
    }

    public func open() async {
        phase = .opening
        do throws(MessagingError) {
            let conversation = try await repository.openDirectConversation(me: me, with: other)
            phase = .ready(conversation)
        } catch {
            phase = .failed(message: error.errorDescription ?? "No se pudo abrir la conversación.", retryable: error.isRetryable)
        }
        if otherProfile == nil {
            otherProfile = try? await identities.lookup(.qsymID(other))
        }
    }

    // MARK: Recepción

    /// Página inicial (si aún no hay nada) y después `live` desde el cursor del servidor.
    /// Termina al cancelarse la tarea o al fallar el flujo.
    public func receive() async {
        guard case .ready(let conversation) = phase else { return }
        receiveFailure = nil
        do throws(MessagingError) {
            if cursor == nil {
                let page = try await messages.page(in: conversation.id, before: nil, limit: Self.initialPageSize)
                mergeFromServer(page.messages)
            }
            for try await batch in messages.live(in: conversation.id, after: cursor) {
                mergeFromServer(batch)
                isSynchronized = true
            }
        } catch {
            receiveFailure = ReceiveFailure(message: error.errorDescription ?? "No se pudieron recibir los mensajes.", retryable: error.isRetryable)
        }
    }

    private func mergeFromServer(_ batch: [ServerMessage]) {
        for message in batch {
            confirmed[message.id] = message
            if cursor.map({ $0 < message.cursor }) ?? true { cursor = message.cursor }
        }
        rebuild()
    }

    // MARK: Envío

    /// Valida el texto, lo añade como pendiente y lo envía.
    public func send() {
        guard case .ready(let conversation) = phase else { return }
        let body: MessageBody
        do throws(MessagingError) {
            body = try MessageBody(draft)
        } catch {
            composeError = "Escribe un mensaje de hasta \(MessageBody.maximumGraphemes) caracteres."
            return
        }
        composeError = nil
        draft = ""
        let message = OutgoingMessage(id: generator.next(), conversationID: conversation.id, senderID: me, body: body, clientCreatedAt: now())
        outgoing[message.id] = MessageTimeline.Outgoing(message: message, state: .pending)
        rebuild()
        Task { await flush() }
    }

    /// Reintenta un mensaje propio no enviado. Con el mismo ID, salvo tras una colisión (§6.4).
    public func retry(_ id: MessageID) {
        guard let item = outgoing[id], case .failed(let error) = item.state else { return }
        if error == .idCollision {
            outgoing[id] = nil
            let fresh = OutgoingMessage(id: generator.next(), conversationID: item.message.conversationID, senderID: me, body: item.message.body, clientCreatedAt: item.message.clientCreatedAt)
            outgoing[fresh.id] = MessageTimeline.Outgoing(message: fresh, state: .pending)
        } else {
            outgoing[id]?.state = .pending
        }
        rebuild()
        Task { await flush() }
    }

    /// Envía los pendientes de uno en uno, del más antiguo al más reciente. Si ya hay un envío en
    /// curso, solo lo despierta (no abre otro).
    func flush() async {
        guard !isFlushing else { return }
        isFlushing = true
        defer { isFlushing = false }
        while let next = nextPending() {
            do throws(MessagingError) {
                let receipt = try await messages.store(next.message)
                apply(receipt, to: next.message)
            } catch {
                outgoing[next.message.id]?.state = next.state.applying(error)
                rebuild()
                // Un fallo reintentable detiene la cola para no adelantar mensajes posteriores.
                if error.isRetryable { return }
            }
        }
    }

    private func nextPending() -> MessageTimeline.Outgoing? {
        outgoing.values
            .filter { $0.state == .pending }
            .min { ($0.message.clientCreatedAt, $0.message.id) < ($1.message.clientCreatedAt, $1.message.id) }
    }

    private func apply(_ receipt: StoreReceipt, to message: OutgoingMessage) {
        guard let current = outgoing[message.id] else { return }
        outgoing[message.id]?.state = current.state.applying(receipt)
        // Posición definitiva con la hora del servidor, aunque el eco en vivo aún no haya llegado.
        // No mueve el cursor: solo los datos recibidos del servidor lo hacen.
        if confirmed[message.id] == nil {
            confirmed[message.id] = ServerMessage(
                id: message.id, conversationID: message.conversationID, senderID: message.senderID,
                body: message.body.text, serverCreatedAt: receipt.serverCreatedAt
            )
        }
        rebuild()
    }

    private func rebuild() {
        items = MessageTimeline.items(confirmed: confirmed.values, outgoing: outgoing.values, me: me)
    }
}

/// Lista de conversaciones de la identidad activa.
@MainActor
@Observable
public final class ConversationListViewModel {
    public struct Row: Identifiable, Equatable {
        public let conversation: DirectConversation
        public let other: QSymID
        public let profile: IdentityProfile?
        public var id: ConversationID { conversation.id }
    }

    public enum Phase: Equatable {
        case loading
        case loaded([Row])
        case failed(message: String, retryable: Bool)
    }

    public private(set) var phase: Phase = .loading

    private let me: QSymID
    private let repository: any ConversationRepository
    private let identities: any IdentityRepository
    private var profiles: [QSymID: IdentityProfile] = [:]

    init(me: QSymID, repository: any ConversationRepository, identities: any IdentityRepository) {
        self.me = me
        self.repository = repository
        self.identities = identities
    }

    /// Escucha la lista hasta que se cancele la tarea (al salir de la pantalla) o falle.
    public func observe() async {
        phase = .loading
        do throws(MessagingError) {
            for try await conversations in repository.conversations(of: me) {
                var rows: [Row] = []
                for conversation in conversations {
                    guard let other = conversation.participant(otherThan: me) else { continue }
                    if profiles[other] == nil, let profile = try? await identities.lookup(.qsymID(other)) {
                        profiles[other] = profile
                    }
                    rows.append(Row(conversation: conversation, other: other, profile: profiles[other]))
                }
                phase = .loaded(rows)
            }
        } catch {
            phase = .failed(message: error.errorDescription ?? "No se pudo cargar la lista.", retryable: error.isRetryable)
        }
    }
}
