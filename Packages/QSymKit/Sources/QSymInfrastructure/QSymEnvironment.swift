import QSymIdentity
import QSymMessaging

/// Contenedor de dependencias que la app inyecta en las pantallas.
/// Las pantallas reciben protocolos; nunca tipos concretos de un backend.
public struct QSymEnvironment: Sendable {
    public let backend: BackendKind
    public let identity: any IdentityProviding
    public let conversations: any ConversationRepository
    public let messages: any MessageRepository

    public init(
        backend: BackendKind,
        identity: any IdentityProviding,
        conversations: any ConversationRepository,
        messages: any MessageRepository
    ) {
        self.backend = backend
        self.identity = identity
        self.conversations = conversations
        self.messages = messages
    }

    /// Entorno local: sin red, sin credenciales, sin persistencia.
    public static func local() -> QSymEnvironment {
        let store = InMemoryMessageStore()
        return QSymEnvironment(
            backend: .local,
            identity: LocalIdentityProvider(),
            conversations: store,
            messages: store
        )
    }
}
