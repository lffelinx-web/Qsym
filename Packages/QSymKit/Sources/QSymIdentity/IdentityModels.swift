import Foundation
import QSymCore

/// Perfil público de una identidad QSym. No contiene datos de autenticación.
public struct IdentityProfile: Hashable, Sendable, Codable, Identifiable {
    public let qsymID: QSymID
    public let username: Username
    public var displayName: DisplayName
    public let createdAt: Date?

    public var id: QSymID { qsymID }

    public init(qsymID: QSymID, username: Username, displayName: DisplayName, createdAt: Date?) {
        self.qsymID = qsymID
        self.username = username
        self.displayName = displayName
        self.createdAt = createdAt
    }

    public var userProfile: UserProfile {
        UserProfile(id: qsymID.userID, displayName: displayName.rawValue)
    }
}

/// Resultado de restaurar la sesión al arrancar.
public enum SessionRestoration: Equatable, Sendable {
    /// No hay sesión de autenticación en el dispositivo.
    case noSession
    /// Hay sesión de autenticación, pero todavía no existe una identidad QSym asociada.
    case authenticatedWithoutIdentity
    /// La identidad está restaurada y confirmada con el servidor.
    case identity(IdentityProfile)
    /// Sin conexión con el servidor: la identidad se restauró desde la caché local
    /// persistente (misma sesión y misma asociación). Se debe volver a confirmar al reconectar.
    case cachedIdentity(IdentityProfile)
}

/// Consulta de búsqueda exacta.
public enum IdentityLookup: Hashable, Sendable {
    case username(Username)
    case qsymID(QSymID)

    /// Interpreta la entrada: si es un QSym ID válido se busca por ID; si no, por nombre de usuario.
    public static func parse(_ input: String) throws(IdentityError) -> IdentityLookup {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.hasPrefix("@"), let id = QSymID(trimmed) { return .qsymID(id) }
        return .username(try Username(trimmed))
    }
}

public enum UsernameProblem: String, Equatable, Sendable {
    case empty, nonASCII, tooShort, tooLong, mustStartWithLetter, invalidCharacters, reserved
}

public enum DisplayNameProblem: String, Equatable, Sendable {
    case empty, tooLong, tooManyBytes, invalidCharacters
}

/// Errores de identidad, independientes del backend.
public enum IdentityError: Error, Equatable, Sendable, LocalizedError {
    case invalidUsername(UsernameProblem)
    case invalidDisplayName(DisplayNameProblem)
    case usernameTaken
    /// Esta sesión ya tiene una identidad: nunca se crea una segunda.
    case alreadyHasIdentity
    /// El servidor no está disponible o no responde correctamente (hay red local).
    /// El estado no se ha resuelto: no se debe crear nada.
    case temporarilyUnavailable
    /// El dispositivo no tiene conexión de red.
    case offline
    /// La operación superó su tiempo máximo de espera.
    case timedOut
    /// Se intentó registrar una identidad, pero no se pudo confirmar si quedó guardada.
    /// Hay que volver a restaurar antes de cualquier otra acción; nunca se crea otra a ciegas.
    case outcomeUnknown
    /// La operación se canceló (por ejemplo, al salir de la pantalla).
    case cancelled
    /// Registro de identidad incompleto o con formato inesperado.
    case incompleteRecord
    case permissionDenied
    case randomGenerationFailed
    case idCollisionExhausted
    case notSupported(String)
    case unexpected(String)

    public var errorDescription: String? {
        switch self {
        case .invalidUsername(let p):
            switch p {
            case .empty: "Escribe un nombre de usuario."
            case .nonASCII: "Usa solo letras sin acentos, números y guion bajo."
            case .tooShort: "El nombre de usuario necesita al menos \(Username.minLength) caracteres."
            case .tooLong: "El nombre de usuario admite como máximo \(Username.maxLength) caracteres."
            case .mustStartWithLetter: "El nombre de usuario debe empezar por una letra."
            case .invalidCharacters: "Usa solo letras, números y guion bajo."
            case .reserved: "Ese nombre de usuario está reservado."
            }
        case .invalidDisplayName(let p):
            switch p {
            case .empty: "Escribe un nombre visible."
            case .tooLong: "El nombre visible admite como máximo \(DisplayName.maxLength) caracteres."
            case .tooManyBytes: "El nombre visible es demasiado largo (máximo \(DisplayName.maxUTF8Bytes) bytes)."
            case .invalidCharacters: "El nombre visible contiene caracteres no permitidos."
            }
        case .usernameTaken: "Ese nombre de usuario ya está en uso."
        case .alreadyHasIdentity: "Esta sesión ya tiene una identidad QSym."
        case .temporarilyUnavailable: "El servidor de QSym no está disponible en este momento. Tu identidad no se ha modificado."
        case .offline: "No hay conexión a internet. Tu identidad no se ha modificado."
        case .timedOut: "El servidor tardó demasiado en responder. Tu identidad no se ha modificado."
        case .outcomeUnknown: "No se pudo confirmar si tu identidad se creó. Hay que comprobarlo antes de continuar."
        case .cancelled: "Operación cancelada."
        case .incompleteRecord: "Tu registro de identidad está incompleto. No se creará otro automáticamente."
        case .permissionDenied: "El servidor rechazó la operación."
        case .randomGenerationFailed: "No se pudo generar un identificador seguro."
        case .idCollisionExhausted: "No se pudo asignar un QSym ID único. Vuelve a intentarlo."
        case .notSupported(let what): "\(what) todavía no está disponible."
        case .unexpected(let detail): "Error inesperado: \(detail)"
        }
    }

    /// Si la operación puede reintentarse sin riesgo.
    public var isRetryable: Bool {
        switch self {
        case .temporarilyUnavailable, .offline, .timedOut, .outcomeUnknown, .idCollisionExhausted: true
        default: false
        }
    }
}

/// Enlace de contacto codificado en el QR personal: solo el QSym ID público.
/// Nunca contiene tokens, UID de Firebase ni credenciales.
public struct QSymContactCode: Hashable, Sendable {
    public static let scheme = "qsym"
    public static let host = "id"
    public let qsymID: QSymID

    public init(qsymID: QSymID) { self.qsymID = qsymID }

    /// `qsym://id/<QSYMID>`
    public var payload: String { "\(Self.scheme)://\(Self.host)/\(qsymID.rawValue)" }

    public init?(payload: String) {
        guard let url = URL(string: payload), url.scheme == Self.scheme, url.host == Self.host,
              url.query == nil, url.fragment == nil, url.user == nil, url.password == nil,
              url.pathComponents.count == 2, let id = QSymID(url.pathComponents[1]) else { return nil }
        qsymID = id
    }
}
