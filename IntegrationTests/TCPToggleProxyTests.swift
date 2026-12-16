import Foundation
import Testing

/// I-3 · Pruebas del proxy de pruebas (docs/I3-INVESTIGATION-001-C5.md §5).
/// FASE 2 (corrección): las mismas comprobaciones que en la fase 1, contra el `TCPToggleProxy`
/// corregido (API asíncrona), más R1b (llegada tardía de .ready dentro del límite) y R7
/// (resolución única de la continuación). Todas las medidas se imprimen como «EVIDENCIA I-3 R…».
/// No usan el emulador: el destino es un servidor de eco local.
/// R3 y R4 (carga y reapertura) están en TCPToggleProxyLoadTests.swift: se ejecutan una tras
/// otra, cada una en su propio proceso, en el trabajo de investigación (aislamiento experimental).
/// Siguen siendo OBLIGATORIAS para aceptar la corrección de I-3.
@Suite("I-3 · TCPToggleProxy (fase 2: código corregido)", .serialized, .enabled(if: Integration.isEnabled), .i20)
struct TCPToggleProxyTests {

    @Test("R1 · .ready retenido más allá del límite operativo (5 s): error explícito, nunca un proxy con puerto 0")
    func r1LateReadyNeverPortZero() async throws {
        let echo = try await I3EchoServer.start()
        defer { echo.stop() }
        // R6: recuento propio de esta prueba (no cuenta proxys de otras suites que corran en paralelo).
        let ledger = LiveListenerCount()
        let gate = DispatchGroup()
        gate.enter()   // el listener no puede arrancar (ni llegar a .ready) hasta gate.leave()
        let clock = ContinuousClock()
        let started = clock.now
        let outcome: Result<UInt16, any Error>
        do {
            outcome = .success(try await TCPToggleProxy.start(targetPort: echo.port, readinessGate: gate, ledger: ledger).port)
        } catch {
            outcome = .failure(error)
        }
        let elapsed = i3Milliseconds(clock.now - started)
        gate.leave()   // la llegada de .ready se libera DESPUÉS de que el proxy haya respondido
        switch outcome {
        case .success(let port):
            print("EVIDENCIA I-3 R1 · creado tras \(elapsed) ms con puerto=\(port)")
            Issue.record("R1: con .ready retenido no debía crearse ningún proxy (puerto=\(port), \(elapsed) ms)")
        case .failure(let error):
            print("EVIDENCIA I-3 R1 · error tras \(elapsed) ms: \(error)")
            let timedOut = (error as? TCPToggleProxy.Failure)?.isTimeout ?? false
            #expect(timedOut, "R1: se esperaba «no llegó a .ready (timeout)», no \(error)")
            #expect(elapsed >= 4_900 && elapsed < 7_000, "R1: el límite operativo es 5 s (\(elapsed) ms)")
        }
        let release = await Self.awaitRelease(ledger)
        print("EVIDENCIA I-3 R6 · tras R1: listeners de la prueba registrados=\(ledger.registered) vivos=\(release.live) · liberación en \(release.ms) ms")
        #expect(ledger.registered == 1, "R6: la prueba debía registrar exactamente 1 listener (\(ledger.registered))")
        #expect(release.live == 0, "R6: quedan \(release.live) listeners de la prueba sin liberar tras R1")
    }

    @Test("R1b · .ready retenido 1,5 s (dentro del límite): el proxy se crea con puerto real y reenvía")
    func r1bLateReadyWithinLimit() async throws {
        let echo = try await I3EchoServer.start()
        defer { echo.stop() }
        let gate = DispatchGroup()
        gate.enter()
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) { gate.leave() }
        let clock = ContinuousClock()
        let started = clock.now
        let proxy = try await TCPToggleProxy.start(targetPort: echo.port, readinessGate: gate)
        let elapsed = i3Milliseconds(clock.now - started)
        let echoed = try await I3Client.roundTrip(port: proxy.port, payload: Data("r1b".utf8), timeout: 10)
        print("EVIDENCIA I-3 R1b · creado tras \(elapsed) ms · puerto=\(proxy.port) · eco=\(echoed == Data("r1b".utf8))")
        #expect(proxy.port != 0)
        #expect(elapsed >= 1_400, "R1b: la creación debía esperar a la compuerta (\(elapsed) ms)")
        #expect(echoed == Data("r1b".utf8))
    }

    @Test("R2 · Control: destino sin servidor en modo forward → la conexión se cierra, no se queda colgada")
    func r2TargetDownClosesConnection() async throws {
        let echo = try await I3EchoServer.start()
        let deadPort = echo.port
        echo.stop()
        try await Task.sleep(for: .milliseconds(200))
        let proxy = try await TCPToggleProxy.start(targetPort: deadPort)
        let clock = ContinuousClock()
        let started = clock.now
        await #expect(throws: (any Error).self, "R2: con el destino caído no puede haber eco") {
            _ = try await I3Client.roundTrip(port: proxy.port, payload: Data("hola".utf8), timeout: 10)
        }
        print("EVIDENCIA I-3 R2 · destino caído · cierre tras \(i3Milliseconds(clock.now - started)) ms · puerto=\(proxy.port)")
    }

    @Test("R5 · Integridad: 1 MiB de ida y vuelta a través del proxy, byte a byte")
    func r5DataIntegrity() async throws {
        let echo = try await I3EchoServer.start()
        defer { echo.stop() }
        let proxy = try await TCPToggleProxy.start(targetPort: echo.port)
        var generator = SystemRandomNumberGenerator()
        let payload = Data((0..<(1 << 20)).map { _ in UInt8.random(in: 0...255, using: &generator) })
        let clock = ContinuousClock()
        let started = clock.now
        let echoed = try await I3Client.roundTrip(port: proxy.port, payload: payload, timeout: 30)
        print("EVIDENCIA I-3 R5 · \(payload.count) bytes en \(i3Milliseconds(clock.now - started)) ms · idénticos=\(echoed == payload)")
        #expect(echoed == payload, "R5: los bytes no coinciden")
    }

    @Test("R7 · Resolución única: 10 000 señales concurrentes (listo, fallo, cancelación, plazo) reanudan una sola vez")
    func r7SingleResolution() async throws {
        for round in 1...100 {
            let monitor = ListenerMonitor()
            let winners = LockedCounter()
            // La señal ganadora puede ser un fallo: lo que se comprueba es que haya exactamente UNA.
            _ = try? await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UInt16, any Error>) in
                monitor.arm(continuation)
                DispatchQueue.concurrentPerform(iterations: 100) { i in
                    let result: Result<UInt16, any Error> = switch i % 4 {
                    case 0: .success(UInt16(1000 + i))
                    case 1: .failure(TCPToggleProxy.Failure.notReady(state: "failed", elapsedMs: 0))
                    case 2: .failure(TCPToggleProxy.Failure.notReady(state: "cancelled", elapsedMs: 0))
                    default: .failure(TCPToggleProxy.Failure.notReady(state: "timeout", elapsedMs: 5000))
                    }
                    if monitor.resolve(result) { winners.increment() }
                }
            }
            #expect(winners.value == 1, "R7 ronda \(round): \(winners.value) resoluciones")
        }
        print("EVIDENCIA I-3 R7 · 100 rondas × 100 señales concurrentes · una sola resolución por ronda")
    }

    // MARK: - Utilidades

    static func percentile(_ sorted: [Int], _ p: Int) -> Int {
        guard !sorted.isEmpty else { return -1 }
        let index = min(sorted.count - 1, max(0, Int((Double(p) / 100 * Double(sorted.count)).rounded(.up)) - 1))
        return sorted[index]
    }

    /// Espera (máx. 3 s, sondeando, como en las fases anteriores) a que todos los listeners del
    /// recuento de la prueba confirmen su liberación (`.cancelled`). Devuelve los que siguen vivos
    /// y el tiempo medido.
    static func awaitRelease(_ ledger: LiveListenerCount) async -> (live: Int, ms: Int) {
        let clock = ContinuousClock()
        let started = clock.now
        for _ in 0..<30 where ledger.value != 0 {
            try? await Task.sleep(for: .milliseconds(100))
        }
        return (ledger.value, i3Milliseconds(clock.now - started))
    }
}

/// Las pruebas de carga y reapertura (R3, R4) solo se ejecutan cuando el trabajo de investigación
/// lo pide expresamente, cada una en su propio proceso y una tras otra. No es una exclusión de
/// cobertura: son obligatorias para aceptar la corrección de I-3, y el resumen de la investigación
/// marca como fallo cualquier ejecución en la que no hayan llegado a correr.
enum I3Experiment {
    static var isEnabled: Bool {
        Integration.isEnabled && ProcessInfo.processInfo.environment["QSYM_I3_EXPERIMENT"] == "1"
    }
    static let skipReason: Comment =
        "R3/R4: se ejecutan aisladas en el trabajo de investigación de I-3 (obligatorias para aceptar la corrección)"
}

final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func increment() { lock.lock(); count += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
}
