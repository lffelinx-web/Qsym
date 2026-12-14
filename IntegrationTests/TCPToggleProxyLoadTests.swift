#if QSYM_I3_LOAD_TESTS
import Foundation
import Testing

/// I-3 · R3 y R4 (opción A de docs/I3-COMPARATIVE-001-C5.md §13, aprobada por LF’AZ).
/// Solo se compilan en el trabajo de investigación `base` (`QSYM_I3_LOAD_TESTS`): la suite normal no
/// las contiene, así que ni se ejecutan ni aparecen como omitidas, y el control de omitidas del
/// trabajo `ios` queda intacto. Siguen siendo OBLIGATORIAS para aceptar la corrección de I-3: el
/// trabajo `base` comprueba que se compilaron y que cada una se ejecutó (una prueba, ninguna omitida,
/// evidencia de cierre); su ausencia, cancelación u omisión cuenta como fallo.
/// Cada una va en su propia suite y se ejecuta en su propio proceso, una tras otra.
/// Ninguna cambia plazos ni reintenta pruebas: el límite operativo sigue siendo 5 s.

@Suite("I-3 · R3 · Carga (aislada)", .serialized, .enabled(if: I3Experiment.isEnabled, I3Experiment.skipReason))
struct TCPToggleProxyR3Tests {

    @Test("R3 · Carga: 200 proxys en paralelo con el pool cooperativo saturado; todos con puerto ≠ 0, conectables y liberados al cerrar")
    func r3ParallelUnderLoad() async throws {
        let echo = try await I3EchoServer.start()
        defer { echo.stop() }
        let ledger = LiveListenerCount()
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
                        let proxy = try await TCPToggleProxy.start(targetPort: echo.port, ledger: ledger)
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
        // Medición independiente: llegada de .ready (cola de red) frente a reanudación de la tarea.
        let signal = proxies.map(\.timing.readySignalMs).sorted()
        let resumed = proxies.map(\.timing.resumedMs).sorted()
        let scheduling = proxies.map { $0.timing.resumedMs - $0.timing.readySignalMs }.sorted()
        let zeroPorts = proxies.filter { $0.port == 0 }.count
        var unreachable = 0
        for proxy in proxies {
            do { _ = try await I3Client.roundTrip(port: proxy.port, payload: Data("r3".utf8), timeout: 10) } catch { unreachable += 1 }
        }
        let p = TCPToggleProxyTests.percentile
        print("EVIDENCIA I-3 R3 · núcleos=\(cores) proxys=\(results.count) errores=\(errors.count) puerto0=\(zeroPorts) inalcanzables=\(unreachable) · creación ms p50=\(p(latencies, 50)) p95=\(p(latencies, 95)) máx=\(latencies.last ?? -1)")
        print("EVIDENCIA I-3 R3 · señal .ready ms p50=\(p(signal, 50)) p95=\(p(signal, 95)) máx=\(signal.last ?? -1) · reanudación ms p50=\(p(resumed, 50)) p95=\(p(resumed, 95)) máx=\(resumed.last ?? -1) · espera del planificador ms p50=\(p(scheduling, 50)) p95=\(p(scheduling, 95)) máx=\(scheduling.last ?? -1)")
        for error in errors.prefix(10) { print("EVIDENCIA I-3 R3 · error: \(error)") }

        // Cierre explícito de los 200 proxys y comprobación de su liberación antes de terminar.
        let closing = clock.now
        proxies.forEach { $0.stop() }
        let release = await TCPToggleProxyTests.awaitRelease(ledger)
        // Liberación efectiva: ningún puerto cerrado debe seguir aceptando y reenviando.
        var stillForwarding = 0
        for proxy in proxies {
            if (try? await I3Client.roundTrip(port: proxy.port, payload: Data("r3-cerrado".utf8), timeout: 2)) != nil {
                stillForwarding += 1
            }
        }
        print("EVIDENCIA I-3 R3 · cierre: listeners registrados=\(ledger.registered) vivos=\(release.live) · liberación en \(release.ms) ms · puertos que siguen reenviando=\(stillForwarding) · cierre total \(i3Milliseconds(clock.now - closing)) ms")

        #expect(zeroPorts == 0, "R3: \(zeroPorts) proxys con puerto 0")
        #expect(unreachable == 0, "R3: \(unreachable) proxys no conectables")
        #expect(errors.isEmpty, "R3: \(errors.count) proxys no se pudieron crear (error explícito de infraestructura)")
        #expect(ledger.registered >= proxies.count && proxies.count > 0, "R3: recuento de la prueba vacío o incoherente (\(ledger.registered))")
        #expect(release.live == 0, "R3: \(release.live) listeners sin liberar tras el cierre explícito")
        #expect(stillForwarding == 0, "R3: \(stillForwarding) puertos siguen reenviando tras el cierre")
    }
}

@Suite("I-3 · R4 · Reapertura (aislada)", .serialized, .enabled(if: I3Experiment.isEnabled, I3Experiment.skipReason))
struct TCPToggleProxyR4Tests {

    @Test("R4 · Reapertura: refuse → forward 100 veces; siempre escucha y reenvía, o falla con error explícito")
    func r4ReopenCycles() async throws {
        let echo = try await I3EchoServer.start()
        defer { echo.stop() }
        let ledger = LiveListenerCount()
        let proxy = try await TCPToggleProxy.start(targetPort: echo.port, ledger: ledger)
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
        let p = TCPToggleProxyTests.percentile
        print("EVIDENCIA I-3 R4 · ciclos=100 fallos=\(failures.count) · reapertura ms p50=\(p(reopenMs, 50)) p95=\(p(reopenMs, 95)) máx=\(reopenMs.last ?? -1)")
        for failure in failures.prefix(10) { print("EVIDENCIA I-3 R4 · \(failure)") }

        proxy.stop()
        let release = await TCPToggleProxyTests.awaitRelease(ledger)
        print("EVIDENCIA I-3 R4 · cierre: listeners registrados=\(ledger.registered) vivos=\(release.live) · liberación en \(release.ms) ms")
        #expect(failures.isEmpty, "R4: \(failures.count) ciclos sin escucha o sin reenvío")
        #expect(release.live == 0, "R4: \(release.live) listeners sin liberar tras el cierre")
    }
}
#endif
