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
    /// Una compilación distribuida (sin anulación por entorno) solo admite el modo remoto.
    case distributionRequiresRemote(String)
    case unexpectedFirebaseProject(expected: String, found: String)
    case bundleIdentifierMismatch(expected: String, found: String)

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
        case .distributionRequiresRemote(let value):
            "Esta compilación distribuida solo admite el backend remoto (configurado: «\(value)»)."
        case .unexpectedFirebaseProject(let expected, let found):
            "GoogleService-Info.plist pertenece al proyecto «\(found)», pero esta compilación espera «\(expected)»."
        case .bundleIdentifierMismatch(let expected, let found):
            "GoogleService-Info.plist es para «\(found)», pero la app es «\(expected)»."
        }
    }
}

/// Política de backend fijada **en la compilación**, leída del `Info.plist` de la app.
///
/// Las claves salen de ajustes de compilación (`Config/QSym-Info.plist`):
/// - `QSymBackend` ← `QSYM_DEFAULT_BACKEND`: backend por defecto (`local`, `emulator`, `remote`).
/// - `QSymBackendOverridable` ← `QSYM_BACKEND_OVERRIDABLE`: si `QSYM_BACKEND` del entorno
///   puede cambiarlo. Debug: `YES` (esquema local, pruebas). Release: `NO`.
/// - `QSymExpectedFirebaseProject` ← `QSYM_EXPECTED_FIREBASE_PROJECT`: proyecto que debe
///   figurar en `GoogleService-Info.plist` (`lfaz-qsym-dev`).
///
/// Así, una compilación distribuida (TestFlight) usa el proyecto remoto correcto sin
/// depender de variables del esquema de Xcode, que no existen fuera de Xcode.
public struct BuildBackendPolicy: Equatable, Sendable {
    public static let backendKey = "QSymBackend"
    public static let overridableKey = "QSymBackendOverridable"
    public static let expectedProjectKey = "QSymExpectedFirebaseProject"

    public var defaultBackend: String
    public var allowsEnvironmentOverride: Bool
    public var expectedFirebaseProject: String?
    public var bundleIdentifier: String?

    public init(defaultBackend: String, allowsEnvironmentOverride: Bool, expectedFirebaseProject: String? = nil, bundleIdentifier: String? = nil) {
        self.defaultBackend = defaultBackend
        self.allowsEnvironmentOverride = allowsEnvironmentOverride
        self.expectedFirebaseProject = expectedFirebaseProject
        self.bundleIdentifier = bundleIdentifier
    }

    /// Sin claves de compilación (paquetes, app anfitriona de pruebas): local y anulable.
    public static let development = BuildBackendPolicy(defaultBackend: "", allowsEnvironmentOverride: true)

    /// Lee la política del `Info.plist`. Si existe la clave de anulación y no es un «sí»
    /// inequívoco, la anulación queda **desactivada** (falla de forma segura).
    public init(infoDictionary info: [String: Any]?) {
        let info = info ?? [:]
        func string(_ key: String) -> String? {
            let value = (info[key] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
            return value.isEmpty || value.hasPrefix("$(") ? nil : value
        }
        let overridable: Bool
        switch info[Self.overridableKey] {
        case nil: overridable = true
        case let flag as Bool: overridable = flag
        case let text as String: overridable = ["yes", "true", "1"].contains(text.lowercased())
        default: overridable = false
        }
        self.init(
            defaultBackend: string(Self.backendKey) ?? "",
            allowsEnvironmentOverride: overridable,
            expectedFirebaseProject: string(Self.expectedProjectKey),
            bundleIdentifier: string("CFBundleIdentifier")
        )
    }
}

/// Resuelve el entorno de backend a partir de la política de compilación, las variables
/// de entorno (solo si la política lo permite) y el bundle.
///
/// Variables (solo con `allowsEnvironmentOverride`):
/// - `QSYM_BACKEND`: `local`, `emulator` o `remote`.
/// - `QSYM_EMULATOR_HOST`, `QSYM_AUTH_EMULATOR_PORT`, `QSYM_FIRESTORE_EMULATOR_PORT`,
///   `QSYM_FIREBASE_PROJECT_ID` (solo emulador; el proyecto debe empezar por `demo-`).
public enum BackendConfigurationResolver {
    public static let requiredGoogleServiceKeys = ["GOOGLE_APP_ID", "GCM_SENDER_ID", "API_KEY", "PROJECT_ID", "BUNDLE_ID"]

    /// Resolución de desarrollo (sin política de compilación): equivale a `.development`.
    public static func resolve(
        environment: [String: String],
        googleServiceInfoURL: URL?
    ) throws(BackendConfigurationError) -> BackendEnvironment {
        try resolve(environment: environment, policy: .development, googleServiceInfoURL: googleServiceInfoURL)
    }

    public static func resolve(
        environment: [String: String],
        policy: BuildBackendPolicy,
        googleServiceInfoURL: URL?
    ) throws(BackendConfigurationError) -> BackendEnvironment {
        let override = policy.allowsEnvironmentOverride ? environment["QSYM_BACKEND"] : nil
        let raw = (override ?? policy.defaultBackend).trimmingCharacters(in: .whitespaces).lowercased()
        if !policy.allowsEnvironmentOverride && raw != "remote" {
            throw .distributionRequiresRemote(raw.isEmpty ? "local" : raw)
        }
        switch raw {
        case "", "local":
            return .local
        case "emulator":
            return .emulator(try emulatorEndpoint(from: environment))
        case "remote":
            return try remote(googleServiceInfoURL, policy: policy)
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

    static func remote(_ url: URL?, policy: BuildBackendPolicy = .development) throws(BackendConfigurationError) -> BackendEnvironment {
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
        if let expected = policy.expectedFirebaseProject, expected != projectID {
            throw .unexpectedFirebaseProject(expected: expected, found: projectID)
        }
        if let bundle = policy.bundleIdentifier, let plistBundle = plist["BUNDLE_ID"] as? String, plistBundle != bundle {
            throw .bundleIdentifierMismatch(expected: bundle, found: plistBundle)
        }
        return .remote(googleServiceInfoPath: url.path, projectID: projectID)
    }
}
