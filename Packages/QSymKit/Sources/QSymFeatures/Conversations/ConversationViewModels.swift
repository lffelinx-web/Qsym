import Observation
import QSymCore
import QSymIdentity
import QSymMessaging

/// Dependencias de las conversaciones para la identidad activa (C1).
/// La crea la raíz de composición; las pantallas solo ven protocolos.
@MainActor
public struct ConversationsContext {
    public let me: IdentityProfile
    let conversations: any ConversationRepository
    let identities: any IdentityRepository

    public init(me: IdentityProfile, conversations: any ConversationRepository, identities: any IdentityRepository) {
        self.me = me
        self.conversations = conversations
        self.identities = identities
    }

    public func makeList() -> ConversationListViewModel {
        ConversationListViewModel(me: me.qsymID, repository: conversations, identities: identities)
    }

    public func makeConversation(with other: IdentityProfile) -> ConversationViewModel {
        ConversationViewModel(me: me.qsymID, other: other.qsymID, knownProfile: other, repository: conversations, identities: identities)
    }

    public func makeConversation(with other: QSymID) -> ConversationViewModel {
        ConversationViewModel(me: me.qsymID, other: other, knownProfile: nil, repository: conversations, identities: identities)
    }

    /// «Enviar mensaje» solo se ofrece a otra identidad, nunca a la propia.
    public func canMessage(_ profile: IdentityProfile) -> Bool { profile.qsymID != me.qsymID }
}

/// Apertura de una conversación directa (C1: sin envío de mensajes todavía).
@MainActor
@Observable
public final class ConversationViewModel {
    public enum Phase: Equatable {
        case opening
        case ready(DirectConversation)
        case failed(message: String, retryable: Bool)
    }

    public private(set) var phase: Phase = .opening
    /// Perfil público del otro participante, si se conoce.
    public private(set) var otherProfile: IdentityProfile?
    public let other: QSymID

    private let me: QSymID
    private let repository: any ConversationRepository
    private let identities: any IdentityRepository

    init(me: QSymID, other: QSymID, knownProfile: IdentityProfile?, repository: any ConversationRepository, identities: any IdentityRepository) {
        self.me = me
        self.other = other
        self.otherProfile = knownProfile
        self.repository = repository
        self.identities = identities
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
