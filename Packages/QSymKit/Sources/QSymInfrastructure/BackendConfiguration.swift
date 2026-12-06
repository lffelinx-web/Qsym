import Foundation

/// Extremo del Firebase Emulator Suite.
public struct EmulatorEndpoint: Equatable, Sendable {
    public static let defaultHost = "127.0.0.1"
    public static let defaultAuthPort = 9099
    public static let defaultFirestorePort = 8080
    public static let defaultProjectID = "demo-qsym"

    public let host: String
    public let authPort: Int
    public let firestorePort: Int
    /// Identificador de proyecto. Siempre empieza por `demo-`: el emulador nunca
    /// contacta con un proyecto real y no hacen falta credenciales.
    public let projectID: String

    public init(
        host: String = defaultHost,
        authPort: Int = defaultAuthPort,
        firestorePort: Int = defaultFirestorePort,
        projectID: String = defaultProjectID
    ) {
        self.host = host
        self.authPort = authPort
        self.firestorePort = firestorePort
        self.projectID = projectID
    }
}

/// Entorno de backend seleccionado.
public enum BackendEnvironment: Equatable, Sendable {
    /// Implementaciones locales en memoria.
    case local
    /// Firebase Emulator Suite (Authentication + Firestore).
    case emulator(EmulatorEndpoint)
    /// Proyecto Firebase remoto, configurado con un `GoogleService-Info.plist` validado.
    case remote(googleServiceInfoPath: String, projectID: String)

    public var kind: BackendKind {
        switch self {
        case .local: .local
        case .emulator, .remote: .firebase
        }
    }

    public var displayName: String {
        switch self {
        case .local: "Local (en memoria)"
        case .emulator(let endpoint): "Firebase Emulator (\(endpoint.projectID))"
        case .remote(_, let projectID): "Firebase (\(projectID))"
        }
    }
}

/// Errores de configuración. Siempre se muestran al usuario; nunca se sustituyen
/// por una conexión simulada.
public enum BackendConfigurationError: Error, Equatable, Sendable, LocalizedError {
    case unknownBackend(String)
    case invalidEmulatorPort(variable: String, value: String)
    case invalidEmulatorHost(String)
    case nonDemoEmulatorProject(String)
    case missingGoogleServiceInfo
    case unreadableGoogleServiceInfo
    case incompleteGoogleServiceInfo(missingKeys: [String])
    case conflictingConfiguration

    public var errorDescription: String? {
        switch self {
        case .unknownBackend(let value):
            "Backend desconocido «\(value)». Valores admitidos: local, emulator, remote."
        case .invalidEmulatorPort(let variable, let value):
            "Puerto de emulador no válido en \(variable): «\(value)»."
        case .invalidEmulatorHost(let host):
            "Host de emulador no válido: «\(host)»."
        case .nonDemoEmulatorProject(let id):
            "El proyecto del emulador debe empezar por «demo-» (recibido «\(id)»)."
        case .missingGoogleServiceInfo:
            "Falta GoogleService-Info.plist. El modo remoto necesita la configuración del proyecto Firebase (ver docs/FIREBASE-SETUP.md)."
        case .unreadableGoogleServiceInfo:
            "GoogleService-Info.plist no se puede leer o no es un plist válido."
        case .incompleteGoogleServiceInfo(let keys):
            "A GoogleService-Info.plist le faltan claves obligatorias: \(keys.joined(separator: ", "))."
        case .conflictingConfiguration:
            "Firebase ya estaba configurado con otro entorno en este proceso."
        }
    }
}

/// Resuelve el entorno de backend a partir de variables de entorno y del bundle.
///
/// Variables:
/// - `QSYM_BACKEND`: `local` (por defecto), `emulator` o `remote`.
/// - `QSYM_EMULATOR_HOST`, `QSYM_AUTH_EMULATOR_PORT`, `QSYM_FIRESTORE_EMULATOR_PORT`,
///   `QSYM_FIREBASE_PROJECT_ID` (solo emulador; el proyecto debe empezar por `demo-`).
public enum BackendConfigurationResolver {
    public static let requiredGoogleServiceKeys = ["GOOGLE_APP_ID", "GCM_SENDER_ID", "API_KEY", "PROJECT_ID", "BUNDLE_ID"]

    public static func resolve(
        environment: [String: String],
        googleServiceInfoURL: URL?
    ) throws(BackendConfigurationError) -> BackendEnvironment {
        let raw = environment["QSYM_BACKEND"]?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
        switch raw {
        case "", "local":
            return .local
        case "emulator":
            return .emulator(try emulatorEndpoint(from: environment))
        case "remote":
            return try remote(googleServiceInfoURL)
        default:
            throw .unknownBackend(raw)
        }
    }

    static func emulatorEndpoint(from env: [String: String]) throws(BackendConfigurationError) -> EmulatorEndpoint {
        let host = env["QSYM_EMULATOR_HOST"] ?? EmulatorEndpoint.defaultHost
        guard !host.isEmpty, host.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == ":" }) else {
            throw .invalidEmulatorHost(host)
        }
        let auth = try port("QSYM_AUTH_EMULATOR_PORT", env, default: EmulatorEndpoint.defaultAuthPort)
        let firestore = try port("QSYM_FIRESTORE_EMULATOR_PORT", env, default: EmulatorEndpoint.defaultFirestorePort)
        let projectID = env["QSYM_FIREBASE_PROJECT_ID"] ?? EmulatorEndpoint.defaultProjectID
        guard projectID.hasPrefix("demo-") else { throw .nonDemoEmulatorProject(projectID) }
        return EmulatorEndpoint(host: host, authPort: auth, firestorePort: firestore, projectID: projectID)
    }

    private static func port(_ key: String, _ env: [String: String], default value: Int) throws(BackendConfigurationError) -> Int {
        guard let raw = env[key] else { return value }
        guard let port = Int(raw), (1...65_535).contains(port) else {
            throw .invalidEmulatorPort(variable: key, value: raw)
        }
        return port
    }

    static func remote(_ url: URL?) throws(BackendConfigurationError) -> BackendEnvironment {
        guard let url, FileManager.default.fileExists(atPath: url.path) else { throw .missingGoogleServiceInfo }
        guard
            let data = try? Data(contentsOf: url),
            let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { throw .unreadableGoogleServiceInfo }
        let missing = requiredGoogleServiceKeys.filter { key in
            ((plist[key] as? String) ?? "").trimmingCharacters(in: .whitespaces).isEmpty
        }
        guard missing.isEmpty, let projectID = plist["PROJECT_ID"] as? String else {
            throw .incompleteGoogleServiceInfo(missingKeys: missing)
        }
        return .remote(googleServiceInfoPath: url.path, projectID: projectID)
    }
}
