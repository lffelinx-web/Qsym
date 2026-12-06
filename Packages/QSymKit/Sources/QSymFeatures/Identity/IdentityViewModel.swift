import Observation
import QSymIdentity

/// Flujo de identidad: restaurar la sesión, crear la identidad y mostrar el perfil.
///
/// Garantías:
/// - Solo se ofrece crear una identidad cuando la restauración se ha **resuelto**
///   (sin sesión, o con sesión y sin identidad). Un error transitorio deja la fase en
///   `.unresolved`, que solo permite reintentar la restauración.
/// - Un registro incompleto nunca da lugar a otra identidad automáticamente.
/// - No hay cierre de sesión: sin recuperación de cuentas, sería irreversible.
@MainActor
@Observable
public final class IdentityViewModel {
    public enum Phase: Equatable {
        case restoring
        case needsIdentity
        case ready(IdentityProfile)
        /// La restauración no pudo completarse (por ejemplo, sin red). Solo se puede reintentar.
        case unresolved(message: String)
        /// El registro existe pero está incompleto. Requiere intervención; no se crea otro.
        case incomplete(message: String)
    }

    public private(set) var phase: Phase = .restoring
    public var displayNameInput = ""
    public var usernameInput = ""
    public private(set) var isSubmitting = false
    public private(set) var submissionError: String?
    /// `false` si la identidad se restauró desde la caché local sin confirmar con el servidor.
    public private(set) var isConfirmedWithServer = true

    private let repository: any IdentityRepository

    public init(repository: any IdentityRepository) {
        self.repository = repository
    }

    // MARK: Validación en vivo

    /// Vista previa normalizada del nombre de usuario (`@nombre`).
    public var usernamePreview: String? {
        let normalized = Username.normalize(usernameInput)
        return normalized.isEmpty ? nil : "@\(normalized)"
    }

    public var usernameProblem: String? {
        guard !usernameInput.isEmpty else { return nil }
        do { _ = try Username(usernameInput); return nil } catch { return error.errorDescription }
    }

    public var displayNameProblem: String? {
        guard !displayNameInput.isEmpty else { return nil }
        do { _ = try DisplayName(displayNameInput); return nil } catch { return error.errorDescription }
    }

    public var canSubmit: Bool {
        phase == .needsIdentity && !isSubmitting
            && (try? Username(usernameInput)) != nil
            && (try? DisplayName(displayNameInput)) != nil
    }

    // MARK: Acciones

    /// Restaura la sesión. No crea nada.
    public func start() async {
        phase = .restoring
        do {
            switch try await repository.restoreSession() {
            case .noSession, .authenticatedWithoutIdentity:
                phase = .needsIdentity
            case .identity(let profile):
                isConfirmedWithServer = true
                phase = .ready(profile)
            case .cachedIdentity(let profile):
                // Sin conexión: se muestra la identidad guardada. Nunca se ofrece crear otra.
                isConfirmedWithServer = false
                phase = .ready(profile)
            }
        } catch {
            switch error {
            case .incompleteRecord:
                phase = .incomplete(message: error.errorDescription ?? "Registro incompleto.")
            default:
                phase = .unresolved(message: error.errorDescription ?? "No se pudo verificar tu identidad.")
            }
        }
    }

    /// Crea la identidad. Solo actúa en la fase `.needsIdentity`.
    public func create() async {
        guard phase == .needsIdentity, !isSubmitting else { return }
        submissionError = nil
        let username: Username
        let displayName: DisplayName
        do {
            username = try Username(usernameInput)
            displayName = try DisplayName(displayNameInput)
        } catch {
            submissionError = error.errorDescription
            return
        }
        isSubmitting = true
        defer { isSubmitting = false }
        do {
            phase = .ready(try await repository.createIdentity(username: username, displayName: displayName))
        } catch {
            switch error {
            case .alreadyHasIdentity:
                // La sesión ya tiene identidad: se restaura en lugar de crear otra.
                await start()
            case .outcomeUnknown, .incompleteRecord:
                // Resultado incierto o registro roto: se bloquea la creación hasta resolver el estado.
                phase = .unresolved(message: error.errorDescription ?? "No se pudo confirmar tu identidad.")
            default:
                submissionError = error.errorDescription
            }
        }
    }
}
