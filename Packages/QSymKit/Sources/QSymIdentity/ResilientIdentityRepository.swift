import QSymCore

/// Decorador que añade reintentos controlados y reconciliación a cualquier `IdentityRepository`.
///
/// Garantías:
/// - **Restauración y búsqueda:** se reintentan solo los errores transitorios (`offline`,
///   `timedOut`, `temporarilyUnavailable`), con espera progresiva y cancelación.
/// - **Registro:** si un intento falla de forma transitoria, el resultado es **incierto** (la
///   transacción pudo confirmarse sin que llegara la respuesta). Antes de volver a intentarlo
///   se restaura la sesión:
///   - si la identidad existe, se devuelve (registro recuperado, sin duplicar);
///   - si se confirma que no existe, se reintenta el registro;
///   - si no se puede confirmar, se sigue esperando.
///   Si se agotan los intentos sin certeza, se lanza `outcomeUnknown` y la interfaz bloquea
///   cualquier creación hasta que una restauración resuelva el estado.
/// - Nunca se cierra la sesión ni se descartan credenciales por un error recuperable.
public struct ResilientIdentityRepository: IdentityRepository {
    private let base: any IdentityRepository
    private let policy: RetryPolicy
    private let sleep: @Sendable (Duration) async throws -> Void

    public init(
        base: any IdentityRepository,
        policy: RetryPolicy = .standard,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.base = base
        self.policy = policy
        self.sleep = sleep
    }

    static func isTransient(_ error: IdentityError) -> Bool {
        switch error {
        case .offline, .timedOut, .temporarilyUnavailable: true
        default: false
        }
    }

    public func restoreSession() async throws(IdentityError) -> SessionRestoration {
        try await retrying { () async throws(IdentityError) in try await base.restoreSession() }
    }

    public func lookup(_ query: IdentityLookup) async throws(IdentityError) -> IdentityProfile? {
        try await retrying { () async throws(IdentityError) in try await base.lookup(query) }
    }

    public func createIdentity(username: Username, displayName: DisplayName) async throws(IdentityError) -> IdentityProfile {
        var uncertain = false
        var lastError: IdentityError?
        for attempt in 1...policy.maxAttempts {
            if Task.isCancelled { throw uncertain ? .outcomeUnknown : .cancelled }
            if uncertain {
                // Reconciliación: ¿se guardó el intento anterior?
                switch await reconcile() {
                case .found(let profile):
                    return profile
                case .absent:
                    uncertain = false
                case .unknown:
                    if attempt < policy.maxAttempts { await wait(beforeRetry: attempt) }
                    continue
                }
            }
            do {
                return try await base.createIdentity(username: username, displayName: displayName)
            } catch .alreadyHasIdentity {
                // Un intento anterior (o de otro proceso de la misma sesión) ya la creó.
                switch await reconcile() {
                case .found(let profile): return profile
                case .absent: throw .incompleteRecord
                case .unknown: throw .outcomeUnknown
                }
            } catch let error where Self.isTransient(error) {
                uncertain = true
                lastError = error
                if attempt < policy.maxAttempts { await wait(beforeRetry: attempt) }
            }
        }
        guard uncertain else { throw lastError ?? .outcomeUnknown }
        switch await reconcile() {
        case .found(let profile): return profile
        // Confirmado: no se creó nada. Se informa del último error transitorio.
        case .absent: throw lastError ?? .outcomeUnknown
        case .unknown: throw .outcomeUnknown
        }
    }

    // MARK: Auxiliares

    private enum Reconciliation {
        case found(IdentityProfile)
        case absent
        case unknown
    }

    private func reconcile() async -> Reconciliation {
        do {
            switch try await base.restoreSession() {
            case .identity(let profile): return .found(profile)
            case .noSession, .authenticatedWithoutIdentity: return .absent
            // La caché no prueba que el servidor tenga la identidad recién creada.
            case .cachedIdentity: return .unknown
            }
        } catch {
            return .unknown
        }
    }

    private func wait(beforeRetry retry: Int) async {
        try? await sleep(policy.jittered(policy.nominalDelay(beforeRetry: retry), unit: Double.random(in: 0...1)))
    }

    private func retrying<T>(_ operation: () async throws(IdentityError) -> T) async throws(IdentityError) -> T {
        do {
            return try await policy.run(isRetryable: Self.isTransient, sleep: sleep, operation: operation)
        } catch let error as IdentityError {
            throw error
        } catch {
            throw .cancelled
        }
    }
}
