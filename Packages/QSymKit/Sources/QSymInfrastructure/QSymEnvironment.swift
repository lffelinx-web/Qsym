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
    public let conversations: any ConversationRepository
    public let messages: any MessageRepository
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
        connectivity: (any ConnectivityChecking)? = nil,
        diagnostics: any DiagnosticsProviding = LocalDiagnostics()
    ) {
        self.backend = backend
        self.backendDescription = backendDescription ?? backend.displayName
        self.identityRepository = identityRepository
        self.identity = identity
        self.conversations = conversations
        self.messages = messages
        self.connectivity = connectivity
        self.diagnostics = diagnostics
    }

    /// Entorno local: sin red, sin credenciales, sin persistencia.
    public static func local() -> QSymEnvironment {
        let store = InMemoryMessageStore()
        let identities = InMemoryIdentityRepository()
        return QSymEnvironment(
            backend: .local,
            identityRepository: identities,
            identity: IdentitySessionProvider(repository: identities),
            conversations: store,
            messages: store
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
            let unavailable = UnavailableMessageStore()
            let identities = ResilientIdentityRepository(base: FirebaseIdentityRepository(services: services))
            return QSymEnvironment(
                backend: .firebase,
                backendDescription: environment.displayName,
                identityRepository: identities,
                identity: IdentitySessionProvider(repository: identities),
                conversations: unavailable,
                messages: unavailable,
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
