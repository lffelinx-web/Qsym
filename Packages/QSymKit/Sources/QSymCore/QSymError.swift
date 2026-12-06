/// Errores de dominio independientes del backend.
public enum QSymError: Error, Equatable, Sendable {
    /// La funcionalidad está prevista pero aún no implementada en este sprint.
    case notImplemented(feature: String)
    /// El servicio no está disponible (sin red, backend no configurado…).
    case unavailable
    /// Entrada no válida, con un motivo legible.
    case invalidInput(reason: String)
    /// Recurso inexistente.
    case notFound
}
