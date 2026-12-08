/// Estado de conectividad con el backend, obtenido de una comprobación real.
/// Nunca se presupone: si no se ha comprobado, no se informa como alcanzable.
public enum ConnectivityStatus: Equatable, Sendable {
    /// El backend actual no usa red (implementaciones locales).
    case notApplicable
    /// El servidor respondió.
    case reachable
    /// No se obtuvo respuesta del servidor.
    case unreachable(reason: String)
}

/// Comprobación de conectividad independiente del backend.
public protocol ConnectivityChecking: Sendable {
    func check() async -> ConnectivityStatus
}
