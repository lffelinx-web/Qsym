import Foundation
import Testing

/// I-3 · Pruebas del proxy de pruebas (docs/I3-INVESTIGATION-001-C5.md §5).
/// FASE 2 (corrección): las mismas comprobaciones que en la fase 1, contra el `TCPToggleProxy`
/// corregido (API asíncrona), más R1b (llegada tardía de .ready dentro del límite) y R7
/// (resolución única de la continuación). Todas las medidas se imprimen como «EVIDENCIA I-3 R…».
/// No usan el emulador: el destino es un servidor de eco local.
@Suite("I-3 · TCPToggleProxy (fase 2: código corregido)", .serialized, .enabled(if: Integration.isEnabled))
struct TCPToggleProxyTests {

    @Test("R1 · .ready retenido más allá del límite operativo (5 s): error explícito, nunca un proxy con puerto 0")
    func r1LateReadyNeverPortZero() async throws {
        let echo = try await I3EchoServer.start()
        defer { echo.stop() }
        let baseline = TCPToggleProxy.live.value
        let gate = DispatchGroup()
        gate.enter()   // el listener no puede arrancar (ni llegar a .ready) hasta gate.leave()
        let clock = ContinuousClock()
        let started = clock.now
        let outcome: Result<UInt16, any Error>
        do {
            outcome = .success(try await TCPToggleProxy.start(targetPort: echo.port, readinessGate: gate).port)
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
        let leftover = await Self.awaitLiveCount(baseline)
        print("EVIDENCIA I-3 R6 · tras R1: listeners vivos \(leftover) (base \(baseline))")
        #expect(leftover == baseline, "R6: quedan \(leftover - baseline) listeners sin liberar tras R1")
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

    @Test("R3 · Carga: 200 proxys en paralelo con el pool cooperativo saturado; todos con puerto ≠ 0 y conectables")
    func r3ParallelUnderLoad() async throws {
        let echo = try await I3EchoServer.start()
        defer { echo.stop() }
        let stop = LockedFlag()
        let cores = ProcessInfo.processInfo.activeProcessorCount
        let blockers = (0..<(cores * 2)).map { _ in
            Task.detached {
                let until = Date().addingTimeInterval(3)
                while !stop.value, Date() < until { i3BlockCurrentThread(0.05) }
            }
        }
        let clock = ContinuousClock()
        let results: [(Int, Result<TCPToggleProxy, any Error>)] = await withTaskGroup(of: (Int, Result<TCPToggleProxy, any Error>).self) { group in
            for _ in 0..<200 {
                group.addTask {
                    let started = clock.now
                    do {
                        let proxy = try await TCPToggleProxy.start(targetPort: echo.port)
                        return (i3Milliseconds(clock.now - started), .success(proxy))
                    } catch {
                        return (i3Milliseconds(clock.now - started), .failure(error))
                    }
                }
            }
            var all: [(Int, Result<TCPToggleProxy, any Error>)] = []
            for await item in group { all.append(item) }
            return all
        }
        stop.set()
        for blocker in blockers { _ = await blocker.value }

        let latencies = results.map(\.0).sorted()
        let proxies = results.compactMap { try? $0.1.get() }
        let errors = results.compactMap { result -> String? in
            if case .failure(let error) = result.1 { return "\(error)" } else { return nil }
        }
        let zeroPorts = proxies.filter { $0.port == 0 }.count
        var unreachable = 0
        for proxy in proxies {
            do { _ = try await I3Client.roundTrip(port: proxy.port, payload: Data("r3".utf8), timeout: 10) } catch { unreachable += 1 }
        }
        print("EVIDENCIA I-3 R3 · núcleos=\(cores) proxys=\(results.count) errores=\(errors.count) puerto0=\(zeroPorts) inalcanzables=\(unreachable) · creación ms p50=\(Self.percentile(latencies, 50)) p95=\(Self.percentile(latencies, 95)) máx=\(latencies.last ?? -1)")
        for error in errors.prefix(10) { print("EVIDENCIA I-3 R3 · error: \(error)") }
        #expect(zeroPorts == 0, "R3: \(zeroPorts) proxys con puerto 0")
        #expect(unreachable == 0, "R3: \(unreachable) proxys no conectables")
        #expect(errors.isEmpty, "R3: \(errors.count) proxys no se pudieron crear (error explícito de infraestructura)")
    }

    @Test("R4 · Reapertura: refuse → forward 100 veces; siempre escucha y reenvía, o falla con error explícito")
    func r4ReopenCycles() async throws {
        let echo = try await I3EchoServer.start()
        defer { echo.stop() }
        let proxy = try await TCPToggleProxy.start(targetPort: echo.port)
        let clock = ContinuousClock()
        var failures: [String] = []
        var reopenMs: [Int] = []
        for cycle in 1...100 {
            try await proxy.setMode(.refuse)
            let started = clock.now
            do {
                try await proxy.setMode(.forward)
            } catch {
                failures.append("ciclo \(cycle): reapertura: \(error)")
                continue
            }
            reopenMs.append(i3Milliseconds(clock.now - started))
            do { _ = try await I3Client.roundTrip(port: proxy.port, payload: Data("r4-\(cycle)".utf8), timeout: 10) }
            catch { failures.append("ciclo \(cycle): eco: \(error)") }
        }
        reopenMs.sort()
        print("EVIDENCIA I-3 R4 · ciclos=100 fallos=\(failures.count) · reapertura ms p50=\(Self.percentile(reopenMs, 50)) p95=\(Self.percentile(reopenMs, 95)) máx=\(reopenMs.last ?? -1)")
        for failure in failures.prefix(10) { print("EVIDENCIA I-3 R4 · \(failure)") }
        #expect(failures.isEmpty, "R4: \(failures.count) ciclos sin escucha o sin reenvío")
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

    /// Espera (máx. 3 s, sondeando) a que el recuento vuelva a `baseline` y devuelve el valor final.
    static func awaitLiveCount(_ baseline: Int) async -> Int {
        for _ in 0..<30 where TCPToggleProxy.live.value != baseline {
            try? await Task.sleep(for: .milliseconds(100))
        }
        return TCPToggleProxy.live.value
    }
}

final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func increment() { lock.lock(); count += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
}
