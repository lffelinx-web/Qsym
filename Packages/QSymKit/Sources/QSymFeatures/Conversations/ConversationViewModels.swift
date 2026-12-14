import Foundation
import Observation
import QSymCore
import QSymIdentity
import QSymMessaging

/// Dependencias de las conversaciones para la identidad activa (C1–C3).
/// La crea la raíz de composición; las pantallas solo ven protocolos y la sesión de mensajería.
@MainActor
public struct ConversationsContext {
    public let me: IdentityProfile
    let conversations: any ConversationRepository
    let messaging: MessagingSession
    let identities: any IdentityRepository
    let generator: ULIDGenerator

    public init(
        me: IdentityProfile,
        conversations: any ConversationRepository,
        messaging: MessagingSession,
        identities: any IdentityRepository,
        generator: ULIDGenerator = .shared
    ) {
        self.me = me
        self.conversations = conversations
        self.messaging = messaging
        self.identities = identities
        self.generator = generator
    }

    /// Sesión en memoria sobre un repositorio de mensajes (vistas previas y pruebas).
    public init(
        me: IdentityProfile,
        conversations: any ConversationRepository,
        messages: any MessageRepository,
        identities: any IdentityRepository,
        generator: ULIDGenerator = .shared
    ) {
        self.init(
            me: me, conversations: conversations,
            messaging: .inMemory(me: me.qsymID, repository: messages),
            identities: identities, generator: generator
        )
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
            repository: conversations, messaging: messaging, identities: identities, generator: generator
        )
    }

    /// «Enviar mensaje» solo se ofrece a otra identidad, nunca a la propia.
    public func canMessage(_ profile: IdentityProfile) -> Bool { profile.qsymID != me.qsymID }

    /// Reanuda los envíos pendientes (vuelta a primer plano).
    public func resumePending() { messaging.resume() }
}

/// Conversación directa (C1–C3).
///
/// - **Sin red:** si la conversación ya se abrió antes, se muestra al instante desde la caché
///   propia (nunca desde la del SDK), con los pendientes del outbox.
/// - **Envío:** el mensaje se guarda en el outbox **antes** de aparecer como pendiente. Si no se
///   puede guardar, no aparece y el texto se conserva en el campo, con el motivo.
/// - **«Enviado»** solo con el recibo del servidor. Lo envía el motor único de la identidad,
///   también tras cerrar y relanzar la app.
/// - **Recepción:** `ConversationSynchronizer` (puesta al día por páginas, en vivo e historial).
@MainActor
@Observable
public final class ConversationViewModel {
    public enum Phase: Equatable {
        case opening
        case ready(ConversationID)
        case failed(message: String, retryable: Bool)
    }

    public private(set) var phase: Phase = .opening
    public private(set) var otherProfile: IdentityProfile?
    public let other: QSymID
    public let me: QSymID

    /// Línea de tiempo en orden canónico (§2).
    public private(set) var items: [TimelineItem] = []
    public var draft: String = ""
    /// Motivo por el que el texto no se aceptó o no se pudo guardar (el texto sigue en el campo).
    public private(set) var composeError: String?
    /// Estado de la recepción (en vivo, poniéndose al día, sin conexión, almacenamiento).
    public private(set) var receiveStatus: ConversationSynchronizer.Status = .idle
    /// La conversación no se pudo confirmar con el servidor y se muestra desde la caché.
    public private(set) var isShowingCachedOnly = false
    public private(set) var hasOlder = false
    public private(set) var isLoadingOlder = false
    /// Avisos del almacenamiento local (archivos apartados a cuarentena).
    public private(set) var storageNotice: String?

    private let repository: any ConversationRepository
    private let messaging: MessagingSession
    private let identities: any IdentityRepository
    private let generator: ULIDGenerator
    private let now: () -> Date

    private var confirmed: [ServerMessage] = []
    private var outbox: [OutboxEntry] = []
    private var synchronizer: ConversationSynchronizer?

    init(
        me: QSymID, other: QSymID, knownProfile: IdentityProfile?,
        repository: any ConversationRepository, messaging: MessagingSession, identities: any IdentityRepository,
        generator: ULIDGenerator = .shared, now: @escaping () -> Date = { Date() }
    ) {
        self.me = me
        self.other = other
        self.otherProfile = knownProfile
        self.repository = repository
        self.messaging = messaging
        self.identities = identities
        self.generator = generator
        self.now = now
        // Sin almacenamiento persistente se avisa desde el principio (observación 1 de LF’AZ sobre C3).
        self.storageNotice = messaging.storageProblem?.errorDescription
    }

    /// Muestra la caché, abre la conversación en el servidor y recibe hasta que se cancele la tarea.
    public func run() async {
        await showCachedIfKnown()
        await open()
        guard case .ready(let id) = phase else { return }
        let synchronizer = messaging.synchronizer(for: id)
        self.synchronizer = synchronizer
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.observeCache(synchronizer) }
            group.addTask { await self.observeStatus(synchronizer) }
            group.addTask { await self.observeOutbox() }
            group.addTask { await synchronizer.run() }
            await group.waitForAll()
        }
    }

    /// Sin red: si la conversación ya se abrió antes con esta identidad, se muestra desde la caché propia.
    func showCachedIfKnown() async {
        guard let id = try? DirectConversationID.make(me, other), await messaging.cache.knows(id) else { return }
        phase = .ready(id)
        confirmed = await messaging.cache.all(id)
        outbox = await messaging.outbox.entries()
        hasOlder = await messaging.cache.hasOlderOnServer(id)
        rebuild()
        let issues = await messaging.outbox.issues() + messaging.cache.issues()
        if issues.contains(where: { $0.kind == .quarantined }) {
            storageNotice = messaging.storageProblem?.errorDescription ?? "Algún dato guardado en el dispositivo no se pudo leer. Se conservó aparte; no se borró."
        }
    }

    public func open() async {
        let knownFromCache: Bool
        if case .ready = phase { knownFromCache = true } else { knownFromCache = false; phase = .opening }
        do throws(MessagingError) {
            let conversation = try await repository.openDirectConversation(me: me, with: other)
            phase = .ready(conversation.id)
            isShowingCachedOnly = false
        } catch {
            if knownFromCache, error.isRetryable {
                isShowingCachedOnly = true // se sigue mostrando la caché; los envíos esperan a la red
            } else {
                phase = .failed(message: error.errorDescription ?? "No se pudo abrir la conversación.", retryable: error.isRetryable)
            }
        }
        if otherProfile == nil {
            otherProfile = try? await identities.lookup(.qsymID(other))
        }
    }

    private func observeCache(_ synchronizer: ConversationSynchronizer) async {
        confirmed = await synchronizer.cached()
        hasOlder = await synchronizer.hasOlder()
        rebuild()
        for await messages in await synchronizer.updates() {
            confirmed = messages
            hasOlder = await synchronizer.hasOlder()
            rebuild()
        }
    }

    private func observeStatus(_ synchronizer: ConversationSynchronizer) async {
        for await status in await synchronizer.statusUpdates() {
            receiveStatus = status
            if case .live = status { isShowingCachedOnly = false }
        }
    }

    private func observeOutbox() async {
        for await entries in await messaging.engine.updates() {
            outbox = entries
            rebuild()
        }
    }

    // MARK: Envío

    /// Valida el texto, lo **guarda** en el outbox y solo entonces lo muestra como pendiente.
    public func send() async {
        guard case .ready(let conversation) = phase else { return }
        let body: MessageBody
        do throws(MessagingError) {
            body = try MessageBody(draft)
        } catch {
            composeError = "Escribe un mensaje de hasta \(MessageBody.maximumGraphemes) caracteres."
            return
        }
        let message = OutgoingMessage(id: generator.next(), conversationID: conversation, senderID: me, body: body, clientCreatedAt: now())
        do throws(LocalStoreError) {
            let entry = try await messaging.engine.send(message)
            composeError = nil
            draft = ""
            if !outbox.contains(where: { $0.id == entry.id }) { outbox.append(entry) }
            rebuild()
        } catch {
            // No se guardó: no se muestra como pendiente y el texto sigue en el campo.
            composeError = error.errorDescription
        }
    }

    /// «Reintentar»: mismo ID, salvo tras una colisión (§6.4).
    public func retry(_ id: MessageID) async {
        guard let entry = outbox.first(where: { $0.id == id }), case .failed(let error) = entry.state else { return }
        let newID = error == .idCollision ? generator.next() : nil
        do throws(LocalStoreError) {
            try await messaging.engine.retry(id, newID: newID)
        } catch {
            composeError = error.errorDescription
        }
    }

    // MARK: Historial antiguo

    public func loadOlder() async {
        guard let synchronizer, !isLoadingOlder else { return }
        isLoadingOlder = true
        defer { isLoadingOlder = false }
        do throws(MessagingError) {
            hasOlder = try await synchronizer.loadOlder()
            confirmed = await synchronizer.cached()
            rebuild()
        } catch {
            receiveStatus = .offline(error)
        }
    }

    private func rebuild() {
        guard case .ready(let id) = phase else { return }
        let mine = outbox.filter { $0.message.conversationID == id }.map { MessageTimeline.Outgoing($0) }
        items = MessageTimeline.items(confirmed: confirmed, outgoing: mine, me: me)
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
