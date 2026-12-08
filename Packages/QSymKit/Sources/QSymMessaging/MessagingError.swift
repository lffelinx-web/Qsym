import Foundation

/// Clasificación única de errores de mensajería (SPEC-001-C §6.4). Es el único tipo de error que
/// sale de Infrastructure hacia la interfaz; nunca expone tipos de Firebase.
///
/// C1 añade dos casos propios de la apertura de conversaciones: `selfConversation` y
/// `participantNotFound`. Los dos son definitivos.
public enum MessagingError: String, Error, Equatable, Sendable, Codable, LocalizedError {
    /// Sin conexión: se reintenta al recuperar la red.
    case offline
    /// Hay red, pero el servidor no respondió o no está disponible: se puede reintentar.
    case transient
    /// No se sabe si la operación se confirmó. El siguiente intento reconcilia.
    case outcomeUnknown
    /// Las reglas lo rechazan (403). Siempre definitivo.
    case notAllowed
    /// El cliente rechaza el contenido antes de enviarlo.
    case invalidMessage
    /// El ID ya existe con otro contenido. Definitivo.
    case idCollision
    /// No hay sesión de Auth.
    case unauthenticated
    /// Conversación consigo mismo: imposible por diseño (§4.2).
    case selfConversation
    /// La otra identidad no existe.
    case participantNotFound

    /// `true` si repetir la misma operación tiene sentido sin cambiar nada.
    public var isRetryable: Bool {
        switch self {
        case .offline, .transient, .outcomeUnknown, .unauthenticated: true
        case .notAllowed, .invalidMessage, .idCollision, .selfConversation, .participantNotFound: false
        }
    }

    public var errorDescription: String? {
        switch self {
        case .offline: "Sin conexión. Se reintentará al recuperar la red."
        case .transient: "El servidor no responde ahora mismo. Inténtalo de nuevo."
        case .outcomeUnknown: "No se pudo confirmar la operación. Se comprobará al reintentar."
        case .notAllowed: "No tienes permiso para acceder a esta conversación."
        case .invalidMessage: "El mensaje no es válido."
        case .idCollision: "Conflicto de identificador del mensaje."
        case .unauthenticated: "No hay una sesión activa."
        case .selfConversation: "No puedes abrir una conversación contigo mismo."
        case .participantNotFound: "Esa identidad no existe."
        }
    }
}
