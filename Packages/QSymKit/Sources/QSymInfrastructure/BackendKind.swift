/// Backend que respalda los contratos de la aplicación.
public enum BackendKind: String, Sendable, CaseIterable {
    /// Implementaciones locales en memoria. No persisten ni transmiten datos.
    case local
    /// Firebase: Emulator Suite (`.emulator`) o proyecto remoto (`.remote`).
    case firebase

    public var displayName: String {
        switch self {
        case .local: "Local (en memoria)"
        case .firebase: "Firebase"
        }
    }

    /// Indica si el backend necesita configuración externa para arrancar.
    public var requiresConfiguration: Bool {
        switch self {
        case .local: false
        case .firebase: true
        }
    }
}
