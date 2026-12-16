import Foundation
import Synchronization
import Testing
import QSymCore
@testable import QSymInfrastructure
@testable import QSymMessaging

/// I-8 · Prueba de regresión: cancelar el consumo en vivo mientras Firestore entrega instantáneas.
///
/// El bloqueo de I-8 (I3-COMPARATIVE-001-C5 §18.4) necesita que la cancelación llegue mientras el
/// callback del listener se ejecuta en el hilo principal y entrega un lote a un consumidor que espera.
/// Para que esa ventana sea amplia y frecuente:
/// - la conversación empieza con 300 mensajes, así que cada callback convierte cientos de documentos;
/// - otro cliente escribe sin parar durante toda la prueba, así que llegan instantáneas continuamente;
/// - se repite 120 veces: abrir el flujo, esperar la primera entrega y cancelar tras un retardo
///   distinto en cada ciclo (0–79 ms, secuencia fija).
///
/// La cancelación se hace en un hilo propio con un vigilante de 15 s. Si no vuelve, se registra la
/// evidencia y se aborta el proceso: un bloqueo del hilo principal no se puede deshacer y, sin abortar,
/// la prueba se quedaría colgada sin informar. Con la retirada síncrona anterior el bloqueo se
/// reproduce; con `LiveListenerLifecycle` no debe ocurrir nunca.
///
/// Al final se comprueba que todas las retiradas programadas han terminado y que un flujo nuevo
/// recibe exactamente la línea temporal del servidor (sin pérdidas ni mensajes de otra conversación).
@Suite("I-8 · Cancelación durante la entrega en vivo (integración con emulador)", .serialized, .enabled(if: Integration.isEnabled), .i20)
struct LiveCancellationIntegrationTests {
    static let cycles = 120
    static let watchdog: TimeInterval = 15

    private final class Counter: Sendable {
        private let value = Mutex(0)
        func increment() { value.withLock { $0 += 1 } }
        var count: Int { value.withLock { $0 } }
    }

    /// Cancela `task` en un hilo propio. Si la cancelación no vuelve en `watchdog` s, aborta el proceso.
    static func cancelWatched(_ task: Task<Void, any Error>, cycle: Int, label: String = "I-8 regresión") async -> Duration {
        await withCheckedContinuation { (continuation: CheckedContinuation<Duration, Never>) in
            let done = DispatchSemaphore(value: 0)
            Thread.detachNewThread {
                if done.wait(timeout: .now() + Self.watchdog) == .timedOut {
                    // stderr no tiene búfer: la línea queda en el registro aunque el proceso se aborte.
                    FileHandle.standardError.write(Data("EVIDENCIA \(label) · BLOQUEO · ciclo \(cycle) · la cancelación no volvió en \(Int(Self.watchdog)) s; se aborta el proceso\n".utf8))
                    abort()
                }
            }
            Thread.detachNewThread {
                let start = ContinuousClock.now
                task.cancel()
                let elapsed = ContinuousClock.now - start
                done.signal()
                continuation.resume(returning: elapsed)
            }
        }
    }

    static func milliseconds(_ d: Duration) -> Double {
        Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
    }

    @Test("Cancelar el consumo en vivo durante la entrega de instantáneas nunca bloquea; sin pérdidas ni retiradas pendientes")
    func cancelDuringDelivery() async throws {
        let a = try await PersistenceIntegrationTests.peer("i8ca", proxied: false)
        let b = try await PersistenceIntegrationTests.peer("i8cb", proxied: false)
        let cid = try await PersistenceIntegrationTests.conversation(a, b)
        @Sendable func outgoing(_ text: String) throws -> OutgoingMessage {
            OutgoingMessage(id: ULIDGenerator.shared.next(), conversationID: cid, senderID: a.id, body: try MessageBody(text))
        }
        for batch in 0..<30 {
            try await withThrowingTaskGroup(of: Void.self) { group in
                for i in 0..<10 { group.addTask { _ = try await a.repository.store(try outgoing("previo \(batch * 10 + i)")) } }
                try await group.waitForAll()
            }
        }
        print("EVIDENCIA I-8 regresión · 300 mensajes previos guardados")

        // A escribe sin parar (uno cada ~100 ms) mientras duran los ciclos.
        let written = Counter()
        let writer = Task {
            var n = 0
            while !Task.isCancelled {
                if (try? await a.repository.store(try outgoing("en curso \(n)"))) != nil { written.increment() }
                n += 1
                try? await Task.sleep(for: .milliseconds(100))
            }
        }

        var latencies: [Double] = []
        var deliveries: [Int] = []
        for cycle in 0..<Self.cycles {
            let delivered = Counter()
            let consumer = Task<Void, any Error> {
                for try await _ in b.repository.live(in: cid, after: nil) { delivered.increment() }
            }
            // El flujo está activo cuando llega la primera entrega (máximo 20 s).
            let deadline = ContinuousClock.now + .seconds(20)
            while delivered.count == 0, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(2)) }
            #expect(delivered.count > 0, "Ciclo \(cycle): el flujo no entregó nada en 20 s")
            try await Task.sleep(for: .milliseconds((cycle * 37) % 80))
            let latency = await Self.cancelWatched(consumer, cycle: cycle)
            _ = await consumer.result
            latencies.append(Self.milliseconds(latency))
            deliveries.append(delivered.count)
        }
        writer.cancel()
        _ = await writer.result

        // Todas las retiradas programadas terminan (ninguna se queda esperando a Firestore).
        let drained = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let done = DispatchSemaphore(value: 0)
            LiveListenerLifecycle.releaseQueue.async { done.signal() }
            DispatchQueue.global().async { continuation.resume(returning: done.wait(timeout: .now() + 30) == .success) }
        }
        #expect(drained, "Las retiradas de los listeners deben haber terminado")

        // Sin pérdidas y sin mensajes ajenos: un flujo nuevo recibe exactamente la línea temporal del servidor.
        let server = try await PersistenceIntegrationTests.serverTimeline(a.repository, cid)
        var received: [ServerMessage] = []
        for try await batch in b.repository.live(in: cid, after: nil) {
            received = batch
            if received.count >= server.count { break }
        }
        #expect(received.map(\.id) == server.map(\.id), "Igual que el servidor, en orden")
        #expect(received.allSatisfy { $0.conversationID == cid }, "Solo mensajes de esta conversación")

        let sorted = latencies.sorted()
        func pct(_ p: Double) -> Double { sorted[min(sorted.count - 1, Int(Double(sorted.count) * p))] }
        func ms(_ v: Double) -> String { String(format: "%.3f", v) }
        print("EVIDENCIA I-8 regresión · resumen · ciclos=\(Self.cycles) · cancelación ms p50=\(ms(pct(0.5))) p95=\(ms(pct(0.95))) máx=\(ms(sorted.last ?? 0)) · entregas por ciclo mín=\(deliveries.min() ?? 0) máx=\(deliveries.max() ?? 0) · escritos durante los ciclos=\(written.count) · servidor=\(server.count) · retiradas terminadas=\(drained ? "sí" : "no")")
    }
}
