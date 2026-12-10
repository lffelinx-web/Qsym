import Foundation
import Testing

/// I-3 · Pruebas del proxy de pruebas (docs/I3-INVESTIGATION-001-C5.md §5).
/// FASE 1 (reproducción): se ejecutan contra el `TCPToggleProxy` ORIGINAL (API síncrona) y
/// comprueban el comportamiento CORRECTO. Con el código original se espera que R1 (y quizá R3,
/// R4 y R6) fallen: ese fallo es la reproducción. Todas las medidas se imprimen como
/// «EVIDENCIA I-3 R…» y no se descarta ninguna.
/// No usan el emulador: el destino es un servidor de eco local.
@Suite("I-3 · TCPToggleProxy (fase 1: código original)", .serialized, .enabled(if: Integration.isEnabled))
struct TCPToggleProxyTests {

    @Test("R1 · .ready tardío controlado por compuerta: nunca un proxy con puerto 0")
    func r1LateReadyNeverPortZero() async throws {
        let echo = try await I3EchoServer.start()
        defer { echo.stop() }
        let baseline = TCPToggleProxy.live.value
        let gate = DispatchGroup()
        gate.enter()   // el listener no puede arrancar (ni llegar a .ready) hasta gate.leave()
        let clock = ContinuousClock()
        let started = clock.now
        let outcome: Result<UInt16, any Error> = await Task.detached {
            do {
                let proxy = try TCPToggleProxy(targetPort: echo.port, readinessGate: gate)
                return .success(proxy.port)
            } catch {
                return .failure(error)
            }
        }.value
        let elapsed = i3Milliseconds(clock.now - started)
        gate.leave()   // la llegada de .ready se libera DESPUÉS de que el proxy haya respondido
        switch outcome {
        case .success(let port):
            print("EVIDENCIA I-3 R1 · creado tras \(elapsed) ms con puerto=\(port)")
            #expect(port != 0, "R1: el proxy se creó sin estar listo y con el puerto 0 (\(elapsed) ms)")
        case .failure(let error):
            print("EVIDENCIA I-3 R1 · error tras \(elapsed) ms: \(error)")
        }
        let leftover = await Self.awaitLiveCount(baseline)
        print("EVIDENCIA I-3 R6 · tras R1: listeners vivos \(leftover) (base \(baseline))")
        #expect(leftover == baseline, "R6: quedan \(leftover - baseline) listeners sin liberar tras R1")
    }

    @Test("R2 · Control: destino sin servidor en modo forward → la conexión se cierra, no se queda colgada")
    func r2TargetDownClosesConnection() async throws {
        let echo = try await I3EchoServer.start()
        let deadPort = echo.port
        echo.stop()
        try await Task.sleep(for: .milliseconds(200))
        let proxy = try TCPToggleProxy(targetPort: deadPort)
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
        // Bloqueadores: ocupan hilos del pool cooperativo durante 3 s (como hacen hoy los
        // semáforos y Thread.sleep del proxy en pruebas concurrentes).
        let blockers = (0..<(cores * 2)).map { _ in
            Task.detached {
                let until = Date().addingTimeInterval(3)
                while !stop.value, Date() < until { Thread.sleep(forTimeInterval: 0.05) }
            }
        }
        let clock = ContinuousClock()
        let results: [(Int, Result<TCPToggleProxy, any Error>)] = await withTaskGroup(of: (Int, Result<TCPToggleProxy, any Error>).self) { group in
            for _ in 0..<200 {
                group.addTask {
                    let started = clock.now
                    do {
                        let proxy = try TCPToggleProxy(targetPort: echo.port)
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
        let errors = results.count - proxies.count
        let zeroPorts = proxies.filter { $0.port == 0 }.count
        var unreachable = 0
        for proxy in proxies where proxy.port != 0 {
            do { _ = try await I3Client.roundTrip(port: proxy.port, payload: Data("r3".utf8), timeout: 10) } catch { unreachable += 1 }
        }
        print("EVIDENCIA I-3 R3 · núcleos=\(cores) proxys=\(results.count) errores=\(errors) puerto0=\(zeroPorts) inalcanzables=\(unreachable) · creación ms p50=\(Self.percentile(latencies, 50)) p95=\(Self.percentile(latencies, 95)) máx=\(latencies.last ?? -1)")
        #expect(zeroPorts == 0, "R3: \(zeroPorts) proxys con puerto 0")
        #expect(unreachable == 0, "R3: \(unreachable) proxys no conectables")
        #expect(errors == 0, "R3: \(errors) proxys no se pudieron crear")
    }

    @Test("R4 · Reapertura: refuse → forward 100 veces; siempre escucha y reenvía")
    func r4ReopenCycles() async throws {
        let echo = try await I3EchoServer.start()
        defer { echo.stop() }
        let proxy = try TCPToggleProxy(targetPort: echo.port)
        let clock = ContinuousClock()
        var failures: [String] = []
        var reopenMs: [Int] = []
        for cycle in 1...100 {
            proxy.setMode(.refuse)
            let started = clock.now
            proxy.setMode(.forward)
            reopenMs.append(i3Milliseconds(clock.now - started))
            do { _ = try await I3Client.roundTrip(port: proxy.port, payload: Data("r4-\(cycle)".utf8), timeout: 10) }
            catch { failures.append("ciclo \(cycle): \(error)") }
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
        let proxy = try TCPToggleProxy(targetPort: echo.port)
        var generator = SystemRandomNumberGenerator()
        let payload = Data((0..<(1 << 20)).map { _ in UInt8.random(in: 0...255, using: &generator) })
        let clock = ContinuousClock()
        let started = clock.now
        let echoed = try await I3Client.roundTrip(port: proxy.port, payload: payload, timeout: 30)
        print("EVIDENCIA I-3 R5 · \(payload.count) bytes en \(i3Milliseconds(clock.now - started)) ms · idénticos=\(echoed == payload)")
        #expect(echoed == payload, "R5: los bytes no coinciden")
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
