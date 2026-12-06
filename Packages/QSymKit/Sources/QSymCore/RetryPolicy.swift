/// Reintentos controlados con espera exponencial, límite de espera y cancelación.
///
/// - La espera antes del intento `n` (n ≥ 1) es `min(maxDelay, baseDelay × multiplier^(n-1))`,
///   con un ±`jitter` relativo para no sincronizar clientes.
/// - Respeta la cancelación de la `Task`: si se cancela durante la espera o entre
///   intentos, lanza `CancellationError` y no hace más intentos.
public struct RetryPolicy: Sendable {
    public let maxAttempts: Int
    public let baseDelay: Duration
    public let multiplier: Double
    public let maxDelay: Duration
    public let jitter: Double

    public init(maxAttempts: Int, baseDelay: Duration, multiplier: Double = 2, maxDelay: Duration, jitter: Double = 0.2) {
        precondition(maxAttempts >= 1 && multiplier >= 1 && (0...1).contains(jitter))
        self.maxAttempts = maxAttempts
        self.baseDelay = baseDelay
        self.multiplier = multiplier
        self.maxDelay = maxDelay
        self.jitter = jitter
    }

    /// Política por defecto de la app: 5 intentos, 0,5 s → 1 → 2 → 4 s (máx. 8 s).
    public static let standard = RetryPolicy(maxAttempts: 5, baseDelay: .milliseconds(500), maxDelay: .seconds(8))
    /// Sin reintentos.
    public static let none = RetryPolicy(maxAttempts: 1, baseDelay: .zero, maxDelay: .zero, jitter: 0)

    /// Espera nominal (sin jitter) antes del reintento `retry` (1 = primer reintento).
    public func nominalDelay(beforeRetry retry: Int) -> Duration {
        guard retry >= 1 else { return .zero }
        var delay = baseDelay
        for _ in 1..<retry { delay = delay * multiplier }
        return min(delay, maxDelay)
    }

    public func jittered(_ delay: Duration, unit: Double) -> Duration {
        delay * (1 + jitter * (unit * 2 - 1))
    }

    /// Ejecuta `operation` hasta `maxAttempts` veces mientras el error sea reintentable.
    /// - Parameters:
    ///   - sleep: espera inyectable (en pruebas, sin dormir de verdad).
    ///   - onRetry: notificación antes de cada espera (intento que falló, espera).
    public func run<T, E: Error>(
        isRetryable: (E) -> Bool,
        sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        random: () -> Double = { Double.random(in: 0...1) },
        onRetry: (Int, Duration, E) -> Void = { _, _, _ in },
        operation: () async throws(E) -> T
    ) async throws -> T {
        var attempt = 1
        while true {
            try Task.checkCancellation()
            do {
                return try await operation()
            } catch {
                guard attempt < maxAttempts, isRetryable(error) else { throw error }
                let delay = jittered(nominalDelay(beforeRetry: attempt), unit: random())
                onRetry(attempt, delay, error)
                try await sleep(delay)
                attempt += 1
            }
        }
    }
}
