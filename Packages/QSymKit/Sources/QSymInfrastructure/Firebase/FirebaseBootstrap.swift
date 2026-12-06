@preconcurrency import FirebaseAuth
@preconcurrency import FirebaseCore
@preconcurrency import FirebaseFirestore
import Foundation
import Synchronization

/// Servicios de Firebase ya configurados. No sale de QSymInfrastructure.
///
/// `@unchecked Sendable`: `Auth` y `Firestore` son seguros entre hilos según la
/// documentación de Firebase, y esta clase es inmutable tras su creación.
public final class FirebaseServices: @unchecked Sendable {
    public let environment: BackendEnvironment
    let auth: Auth
    let firestore: Firestore

    init(environment: BackendEnvironment, auth: Auth, firestore: Firestore) {
        self.environment = environment
        self.auth = auth
        self.firestore = firestore
    }
}

/// Configura Firebase exactamente una vez por proceso.
public enum FirebaseBootstrap {
    /// Opciones sintéticas para el Emulator Suite. No son credenciales:
    /// el emulador no las valida y el proyecto `demo-*` no existe fuera de él.
    static let emulatorGoogleAppID = "1:000000000000:ios:0000000000000000"
    static let emulatorSenderID = "000000000000"
    static let emulatorAPIKey = "emulator-only-not-a-credential"

    private static let state = Mutex<FirebaseServices?>(nil)

    /// - Throws: `BackendConfigurationError` si el entorno no es de Firebase, si la
    ///   configuración es inválida o si Firebase ya se configuró con otro entorno.
    public static func configure(_ environment: BackendEnvironment) throws(BackendConfigurationError) -> FirebaseServices {
        let result: Result<FirebaseServices, BackendConfigurationError> = state.withLock { current in
            if let current {
                return current.environment == environment ? .success(current) : .failure(.conflictingConfiguration)
            }
            switch makeServices(environment) {
            case .success(let services):
                current = services
                return .success(services)
            case .failure(let error):
                return .failure(error)
            }
        }
        return try result.get()
    }

    private static func makeServices(_ environment: BackendEnvironment) -> Result<FirebaseServices, BackendConfigurationError> {
        switch environment {
        case .local:
            return .failure(.unknownBackend("local"))

        case .emulator(let endpoint):
            let options = FirebaseOptions(googleAppID: emulatorGoogleAppID, gcmSenderID: emulatorSenderID)
            options.projectID = endpoint.projectID
            options.apiKey = emulatorAPIKey
            FirebaseApp.configure(options: options)

            let auth = Auth.auth()
            auth.useEmulator(withHost: endpoint.host, port: endpoint.authPort)

            let firestore = Firestore.firestore()
            let settings = firestore.settings
            settings.host = "\(endpoint.host):\(endpoint.firestorePort)"
            settings.isSSLEnabled = false
            // Caché persistente, como en producción: permite restaurar la identidad sin conexión.
            settings.cacheSettings = PersistentCacheSettings()
            firestore.settings = settings
            return .success(FirebaseServices(environment: environment, auth: auth, firestore: firestore))

        case .remote(let path, _):
            guard let options = FirebaseOptions(contentsOfFile: path) else {
                return .failure(.unreadableGoogleServiceInfo)
            }
            FirebaseApp.configure(options: options)
            return .success(FirebaseServices(environment: environment, auth: Auth.auth(), firestore: Firestore.firestore()))
        }
    }
}

extension FirebaseBootstrap {
    /// Crea servicios Firebase **aislados** (app con nombre propio) contra el emulador.
    /// Solo para pruebas de integración que necesitan varios clientes simultáneos con
    /// sesiones distintas. No se usa en la app.
    private static let isolated = Mutex<[String: FirebaseServices]>([:])

    static func makeIsolatedEmulatorServices(name: String, endpoint: EmulatorEndpoint, persistentCache: Bool = false) -> FirebaseServices {
        isolated.withLock { cache in
            if let existing = cache[name] { return existing }
            let services = createIsolated(name: name, endpoint: endpoint, persistentCache: persistentCache)
            cache[name] = services
            return services
        }
    }

    private static func createIsolated(name: String, endpoint: EmulatorEndpoint, persistentCache: Bool) -> FirebaseServices {
        let app: FirebaseApp
        do {
            let options = FirebaseOptions(googleAppID: emulatorGoogleAppID, gcmSenderID: emulatorSenderID)
            options.projectID = endpoint.projectID
            options.apiKey = emulatorAPIKey
            FirebaseApp.configure(name: name, options: options)
            app = FirebaseApp.app(name: name)!
        }
        let auth = Auth.auth(app: app)
        auth.useEmulator(withHost: endpoint.host, port: endpoint.authPort)
        let firestore = Firestore.firestore(app: app)
        let settings = firestore.settings
        settings.host = "\(endpoint.host):\(endpoint.firestorePort)"
        settings.isSSLEnabled = false
        settings.cacheSettings = persistentCache ? PersistentCacheSettings() : MemoryCacheSettings()
        firestore.settings = settings
        return FirebaseServices(environment: .emulator(endpoint), auth: auth, firestore: firestore)
    }
}
