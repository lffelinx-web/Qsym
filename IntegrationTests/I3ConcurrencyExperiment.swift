#if QSYM_I3_EXPERIMENT
import Foundation
import Testing

/// I-3 · R3X · Experimento de concurrencia controlada (docs/I3-COMPARATIVE-001-C5.md §10–§11).
/// Solo se compila en el trabajo del experimento (`QSYM_I3_EXPERIMENT`): no forma parte de la suite normal.
/// Cada escenario se ejecuta en su propio proceso (`QSYM_I3_R3X=<código>:<simultaneidad>`):
/// - 200 creaciones por escenario; simultaneidad máxima 1, 3, 10, 50 o 200;
/// - código «original» (836b47c, referencia de control) o «corregido»;
/// - mismas condiciones que R3: mismo servidor de eco, pool cooperativo ocupado por los mismos
///   bloqueadores (2 × núcleos durante 3 s) y el mismo límite de 5 s.
/// Mide por separado: disponibilidad (`.ready`), reanudación, plazos agotados, concurrencia efectiva
/// (listeners pendientes) frente a tareas en curso, liberación de recursos y carga del sistema.
/// No sustituye a R3: el criterio de aceptación de R3 sigue siendo el original.
@Suite("I-3 · R3X · Concurrencia controlada (experimento)", .serialized, .enabled(if: Integration.isEnabled))
struct I3ConcurrencyExperiment {

    enum Outcome: Sendable { case ready, timedOut, failed(String) }

    struct Observation: Sendable {
        let outcome: Outcome
        let port: UInt16
        let readySignalMs: Int?
        let returnMs: Int
        let stop: (@Sendable () -> Void)?
    }

    @Test("R3X · 200 creaciones con simultaneidad limitada (original o corregido)")
    func scenario() async throws {
        let spec = ProcessInfo.processInfo.environment["QSYM_I3_R3X"] ?? ""
        let parts = spec.split(separator: ":").map(String.init)
        guard parts.count == 2, let limit = Int(parts[1]), [1, 3, 10, 50, 200].contains(limit),
              ["original", "corregido"].contains(parts[0]) else {
            Issue.record("R3X: escenario no válido «\(spec)»")
            return
        }
        let code = parts[0]
        let total = 200
        let echo = try await I3EchoServer.start()
        defer { echo.stop() }
        let target = echo.port
        let ledger = LiveListenerCount()
        let pending = I3PendingGauge()
        let running = I3PendingGauge()
        let cores = ProcessInfo.processInfo.activeProcessorCount
        let loadBefore = i3LoadAverage1m()
        let cpuBefore = i3ProcessCPUms()

        let stop = LockedFlag()
        let blockers = (0..<(cores * 2)).map { _ in
            Task.detached {
                let until = Date().addingTimeInterval(3)
                while !stop.value, Date() < until { i3BlockCurrentThread(0.05) }
            }
        }
        let clock = ContinuousClock()
        let phaseStart = clock.now
        let create: @Sendable () async -> Observation = {
            let task = running.token()
            task.begin()
            defer { task.end() }
            let started = clock.now
            if code == "corregido" {
                do {
                    let proxy = try await TCPToggleProxy.start(targetPort: target, ledger: ledger, pendingGauge: pending)
                    return Observation(outcome: .ready, port: proxy.port, readySignalMs: proxy.timing.readySignalMs,
                                       returnMs: i3Milliseconds(clock.now - started), stop: { proxy.stop() })
                } catch let failure as TCPToggleProxy.Failure where failure.isTimeout {
                    return Observation(outcome: .timedOut, port: 0, readySignalMs: nil,
                                       returnMs: i3Milliseconds(clock.now - started), stop: nil)
                } catch {
                    return Observation(outcome: .failed("\(error)"), port: 0, readySignalMs: nil,
                                       returnMs: i3Milliseconds(clock.now - started), stop: nil)
                }
            } else {
                do {
                    let proxy = try I3OriginalProxy(targetPort: target, ledger: ledger, pendingGauge: pending)
                    return Observation(outcome: proxy.wasReady ? .ready : .timedOut, port: proxy.port,
                                       readySignalMs: proxy.readySignalMs,
                                       returnMs: i3Milliseconds(clock.now - started), stop: { proxy.stop() })
                } catch {
                    return Observation(outcome: .failed("\(error)"), port: 0, readySignalMs: nil,
                                       returnMs: i3Milliseconds(clock.now - started), stop: nil)
                }
            }
        }
        // Ventana deslizante: como máximo `limit` creaciones programadas a la vez.
        let observations: [Observation] = await withTaskGroup(of: Observation.self) { group in
            var launched = 0
            while launched < min(limit, total) { group.addTask { await create() }; launched += 1 }
            var all: [Observation] = []
            while let item = await group.next() {
                all.append(item)
                if launched < total { group.addTask { await create() }; launched += 1 }
            }
            return all
        }
        let phaseMs = i3Milliseconds(clock.now - phaseStart)
        stop.set()
        for blocker in blockers { _ = await blocker.value }
        let cpuMs = i3ProcessCPUms() - cpuBefore
        let loadAfter = i3LoadAverage1m()

        let ready = observations.filter { o -> Bool in if case .ready = o.outcome { return true }; return false }
        let timedOut = observations.filter { o -> Bool in if case .timedOut = o.outcome { return true }; return false }
        let failed = observations.compactMap { o -> String? in if case .failed(let e) = o.outcome { return e }; return nil }
        let portZero = observations.filter { $0.stop != nil && $0.port == 0 }.count
        let availability = ready.compactMap(\.readySignalMs).sorted()
        let resumption = ready.map(\.returnMs).sorted()
        let scheduling = ready.compactMap { o in o.readySignalMs.map { o.returnMs - $0 } }.sorted()
        let timeoutObserved = timedOut.map(\.returnMs).sorted()
        var unreachable = 0
        for o in ready where o.port != 0 {
            do { _ = try await I3Client.roundTrip(port: o.port, payload: Data("r3x".utf8), timeout: 10) } catch { unreachable += 1 }
        }

        // Liberación: cierre explícito de todo lo creado y confirmación de su liberación.
        let closing = clock.now
        observations.forEach { $0.stop?() }
        let release = await TCPToggleProxyTests.awaitRelease(ledger)
        var stillForwarding = 0
        for o in observations where o.stop != nil && o.port != 0 {
            if (try? await I3Client.roundTrip(port: o.port, payload: Data("r3x-cerrado".utf8), timeout: 2)) != nil { stillForwarding += 1 }
        }
        let closeMs = i3Milliseconds(clock.now - closing)

        let p = TCPToggleProxyTests.percentile
        func stats(_ v: [Int]) -> String { v.isEmpty ? "sin datos" : "p50=\(p(v, 50)) p95=\(p(v, 95)) máx=\(v.last!)" }
        let tag = "EVIDENCIA I-3 R3X · \(code) · simultaneidad=\(limit)"
        print("\(tag) · creaciones=\(observations.count) listos=\(ready.count) plazos_agotados=\(timedOut.count) otros_errores=\(failed.count) puerto0=\(portZero) inalcanzables=\(unreachable)")
        print("\(tag) · disponibilidad (.ready, solo listos) ms \(stats(availability))")
        print("\(tag) · reanudación (solo listos) ms \(stats(resumption)) · espera del planificador ms \(stats(scheduling))")
        print("\(tag) · plazos agotados · observados=\(timedOut.count) · tiempo hasta el error ms \(stats(timeoutObserved))")
        print("\(tag) · concurrencia · tareas en curso pico=\(running.peakValue) media=\(String(format: "%.1f", running.mean)) · listeners pendientes pico=\(pending.peakValue) media=\(String(format: "%.1f", pending.mean))")
        print("\(tag) · liberación · registrados=\(ledger.registered) vivos=\(release.live) en \(release.ms) ms · siguen reenviando=\(stillForwarding) · cierre \(closeMs) ms")
        print("\(tag) · carga · núcleos=\(cores) loadavg1 antes=\(String(format: "%.2f", loadBefore)) después=\(String(format: "%.2f", loadAfter)) · CPU del proceso \(cpuMs) ms · fase de creación \(phaseMs) ms")
        for e in failed.prefix(5) { print("\(tag) · error: \(e)") }
        print("\(tag) · resumen registrado")

        // Invariantes de la corrección (no se comprueban en el código original: es el control).
        if code == "corregido" {
            #expect(portZero == 0, "R3X: proxy corregido con puerto 0")
            #expect(release.live == 0, "R3X: \(release.live) listeners sin liberar")
            #expect(stillForwarding == 0, "R3X: \(stillForwarding) puertos siguen reenviando tras el cierre")
            #expect(unreachable == 0, "R3X: \(unreachable) proxys listos no conectables")
        }
    }
}
#endif
