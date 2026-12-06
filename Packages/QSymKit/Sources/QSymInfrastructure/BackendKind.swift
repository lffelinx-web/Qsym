/// Backend que respalda los contratos de la aplicación.
public enum BackendKind: String, Sendable, CaseIterable {
    /// Implementaciones locales en memoria. No persisten ni transmiten datos.
    case local
    /// Firebase. Previsto; no integrado en el Sprint 001-A.
    case firebase

    public var displayName: String {
        switch self {
        case .local: "Local (en memoria)"
        case .firebase: "Firebase"
        }
    }

    /// Indica si este backend está disponible en la compilación actual.
    public var isAvailable: Bool {
        switch self {
        case .local: true
        case .firebase: false
        }
    }
}
