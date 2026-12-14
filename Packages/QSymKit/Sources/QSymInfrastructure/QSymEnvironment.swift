import Foundation
import QSymCore
import QSymIdentity
import QSymMessaging

/// Contenedor de dependencias que la app inyecta en las pantallas.
/// Las pantallas reciben protocolos; nunca tipos concretos de un backend.
public struct QSymEnvironment: Sendable {
    public let backend: BackendKind
    public let backendDescription: String
    public let identityRepository: any IdentityRepository
    public let identity: any IdentityProviding
    /// Conversaciones directas (SPEC-001-C, C1).
    public let conversations: any ConversationRepository
    /// Mensajes en tiempo real (SPEC-001-C, C2).
    public let messages: any MessageRepository
    /// Outbox, caché propia y motor de envío, uno por identidad (SPEC-001-C, C3).
    public let messaging: MessagingSessions
    /// `nil` en el entorno local (no hay red que comprobar).
    public let connectivity: (any ConnectivityChecking)?
    /// Diagnóstico interno (F0). Nunca escribe en Firestore.
    public let diagnostics: any DiagnosticsProviding

    public init(
        backend: BackendKind,
        backendDescription: String? = nil,
        identityRepository: any IdentityRepository,
        identity: any IdentityProviding,
        conversations: any ConversationRepository,
        messages: any MessageRepository,
        messaging: MessagingSessions? = nil,
        connectivity: (any ConnectivityChecking)? = nil,
        diagnostics: any DiagnosticsProviding = LocalDiagnostics()
    ) {
        self.backend = backend
        self.backendDescription = backendDescription ?? backend.displayName
        self.identityRepository = identityRepository
        self.identity = identity
        self.conversations = conversations
        self.messages = messages
        self.messaging = messaging ?? .inMemory(repository: messages)
        self.connectivity = connectivity
        self.diagnostics = diagnostics
    }

    /// Entorno local: sin red, sin credenciales, sin persistencia.
    public static func local() -> QSymEnvironment {
        let identities = InMemoryIdentityRepository()
        let conversations = InMemoryConversationRepository { id in
            (try? await identities.lookup(.qsymID(id))) != nil
        }
        return QSymEnvironment(
            backend: .local,
            identityRepository: identities,
            identity: IdentitySessionProvider(repository: identities),
            conversations: conversations,
            messages: InMemoryMessageRepository(conversationExists: { [conversations] id in conversations.exists(id) })
        )
    }

    /// Construye el entorno indicado. Para Firebase configura el SDK; si falta
    /// configuración lanza un error explícito y no devuelve un entorno simulado.
    public static func make(_ environment: BackendEnvironment) throws(BackendConfigurationError) -> QSymEnvironment {
        switch environment {
        case .local:
            return local()
        case .emulator, .remote:
            let services = try FirebaseBootstrap.configure(environment)
            let identities = ResilientIdentityRepository(base: FirebaseIdentityRepository(services: services))
            let messageRepository = FirestoreMessageRepository(services: services)
            return QSymEnvironment(
                backend: .firebase,
                backendDescription: environment.displayName,
                identityRepository: identities,
                identity: IdentitySessionProvider(repository: identities),
                conversations: FirestoreConversationRepository(services: services),
                messages: messageRepository,
                messaging: .onDisk(repository: messageRepository),
                connectivity: FirestoreConnectivityProbe(services: services),
                diagnostics: FirebaseDiagnostics(services: services, backend: environment.displayName)
            )
        }
    }

    /// Resuelve el entorno desde el proceso y el bundle principal, y lo construye.
    public static func fromProcess(
        _ processInfo: ProcessInfo = .processInfo,
        bundle: Bundle = .main
    ) throws(BackendConfigurationError) -> QSymEnvironment {
        let resolved = try BackendConfigurationResolver.resolve(
            environment: processInfo.environment,
            policy: BuildBackendPolicy(infoDictionary: bundle.infoDictionary),
            googleServiceInfoURL: bundle.url(forResource: "GoogleService-Info", withExtension: "plist")
        )
        return try make(resolved)
    }
}
