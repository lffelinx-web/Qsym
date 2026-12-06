import CryptoKit
import Foundation

/// Resultado de un diagnóstico de conectividad y sesión (compilaciones internas, fase F0).
///
/// Distingue tres capas que pueden fallar por separado:
/// - la **red** del dispositivo,
/// - la **sesión anónima de Firebase Authentication** (una cuenta de Auth, no datos),
/// - el **acceso a Firestore** (una lectura de sondeo; el diagnóstico nunca escribe).
public struct DiagnosticsSnapshot: Equatable, Sendable {
    public enum Network: Equatable, Sendable {
        case available
        case unavailable
        case notApplicable
    }

    public enum Session: Equatable, Sendable {
        /// No hay sesión en el llavero.
        case absent
        /// Sesión encontrada al arrancar (persistida en el llavero de iOS).
        case restored(SessionIdentifier)
        /// Sesión creada en este arranque con «Iniciar sesión anónima».
        case createdThisLaunch(SessionIdentifier)
        case failed(reason: String)
        case notApplicable
    }

    public enum FirestoreAccess: Equatable, Sendable {
        /// El servidor respondió y la lectura de sondeo está permitida.
        case readAllowed
        /// El servidor respondió y las reglas denegaron la lectura (esperado con denegación total).
        case deniedByRules
        /// Sin respuesta del servidor.
        case unreachable(reason: String)
        case notApplicable
    }

    public var backend: String
    public var network: Network
    public var session: Session
    public var firestore: FirestoreAccess
    public var checkedAt: Date

    public init(backend: String, network: Network, session: Session, firestore: FirestoreAccess, checkedAt: Date) {
        self.backend = backend
        self.network = network
        self.session = session
        self.firestore = firestore
        self.checkedAt = checkedAt
    }
}

/// Identificador de sesión **parcialmente oculto**. Nunca contiene el UID completo ni tokens.
/// - `masked`: primeros 3 y últimos 2 caracteres del UID (`Ab3…9x`).
/// - `fingerprint`: 8 caracteres hexadecimales de SHA-256 del UID, para comparar
///   entre arranques (persistencia) sin mostrar el identificador.
public struct SessionIdentifier: Equatable, Sendable {
    public let masked: String
    public let fingerprint: String

    public init(uid: String) {
        let chars = Array(uid)
        masked = chars.count > 6 ? "\(String(chars.prefix(3)))…\(String(chars.suffix(2)))" : "…"
        let digest = SHA256.hash(data: Data(("qsym-diagnostics-v1:" + uid).utf8))
        let hex = digest.prefix(4).map { String(format: "%02x", $0) }.joined()
        fingerprint = "\(hex.prefix(4))·\(hex.suffix(4))"
    }
}

/// Contrato del diagnóstico. Las implementaciones **no escriben en Firestore** y no
/// exponen tokens: solo leen el estado y, a petición, crean una sesión anónima de Auth.
public protocol DiagnosticsProviding: Sendable {
    func snapshot() async -> DiagnosticsSnapshot
    /// Crea una cuenta anónima en Firebase Authentication. No escribe en Firestore.
    func startAnonymousSession() async throws
}
