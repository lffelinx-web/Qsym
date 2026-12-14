import Foundation
import Synchronization
import Testing
@testable import QSymInfrastructure

/// I-8 · Ciclo de vida de la escucha en vivo (`LiveListenerLifecycle`), sin Firebase y de forma determinista.
///
/// El modelo del bloqueo reproduce el ciclo de I3-COMPARATIVE-001-C5 §18.4 con dos hilos:
/// - el «callback» toma el mutex de Firestore (aquí, un `NSLock`) y, sin soltarlo, necesita que la
///   terminación del flujo haya vuelto (en el SDK real: `yield` necesita el cerrojo de estado de la
///   tarea que tiene la cancelación);
/// - la «cancelación» termina el flujo, y la retirada del listener necesita ese mismo mutex.
/// Con la retirada síncrona de antes, el callback agota su espera (bloqueo detectado y, después,
/// deshecho para que la prueba termine); con `LiveListenerLifecycle` no hay espera.
@Suite("I-8 · Ciclo de vida de la escucha en vivo")
struct LiveListenerLifecycleTests {
    private final class Counter: Sendable {
        private let value = Mutex(0)
        func increment() { value.withLock { $0 += 1 } }
        var count: Int { value.withLock { $0 } }
    }

    private static func queue() -> DispatchQueue { DispatchQueue(label: "qsym.tests.listener-release.\(UUID().uuidString)") }

    /// Espera a que la cola termine lo pendiente sin bloquear un hilo del pool cooperativo (I-6, §20:
    /// la versión anterior usaba `queue.sync {}` y semáforos en hilos del pool).
    private static func drain(_ queue: DispatchQueue) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in queue.async { continuation.resume() } }
    }

    @Test("La retirada se ejecuta exactamente una vez aunque el flujo termine 64 veces en paralelo")
    func releasedOnceUnderConcurrentTermination() async {
        let queue = Self.queue(), releases = Counter()
        let lifecycle = LiveListenerLifecycle(releaseQueue: queue)
        lifecycle.attach { releases.increment() }
        DispatchQueue.concurrentPerform(iterations: 64) { _ in lifecycle.terminate() }
        await Self.drain(queue)
        #expect(releases.count == 1)
        #expect(lifecycle.isTerminated)
    }

    @Test("Terminación antes de registrar el listener: se retira una vez al registrarlo, nunca dos")
    func terminationBeforeAttach() async {
        let queue = Self.queue(), releases = Counter()
        let lifecycle = LiveListenerLifecycle(releaseQueue: queue)
        lifecycle.terminate()
        lifecycle.attach { releases.increment() }
        lifecycle.terminate()
        await Self.drain(queue)
        #expect(releases.count == 1)
    }

    @Test("Sin terminación no se retira; cada ciclo de vida es independiente")
    func independentLifecycles() async {
        let queue = Self.queue(), first = Counter(), second = Counter()
        let a = LiveListenerLifecycle(releaseQueue: queue), b = LiveListenerLifecycle(releaseQueue: queue)
        a.attach { first.increment() }
        b.attach { second.increment() }
        await Self.drain(queue)
        #expect(first.count == 0 && second.count == 0)
        a.terminate()
        await Self.drain(queue)
        #expect(first.count == 1)
        #expect(second.count == 0)
        #expect(!b.isTerminated, "Terminar un flujo no afecta a otro")
        b.terminate()
        await Self.drain(queue)
        #expect(second.count == 1)
    }

    @Test("Tras terminar, isTerminated permite descartar los callbacks tardíos")
    func lateCallbacksAreDetectable() {
        let lifecycle = LiveListenerLifecycle(releaseQueue: Self.queue())
        #expect(!lifecycle.isTerminated)
        lifecycle.terminate()
        #expect(lifecycle.isTerminated)
    }

    @Test("terminate() no ejecuta la retirada en el hilo que llama ni espera a que termine")
    func terminateDoesNotWaitForRelease() async {
        let queue = Self.queue(), gate = DispatchSemaphore(value: 0), releases = Counter()
        let lifecycle = LiveListenerLifecycle(releaseQueue: queue)
        lifecycle.attach { gate.wait(); releases.increment() }
        let start = ContinuousClock.now
        lifecycle.terminate() // la retirada queda bloqueada en la compuerta: si fuera síncrona, esto no volvería
        let elapsed = ContinuousClock.now - start
        #expect(releases.count == 0)
        gate.signal()
        await Self.drain(queue)
        #expect(releases.count == 1)
        #expect(elapsed < .seconds(1), "terminate() tardó \(elapsed)")
    }

    // MARK: Modelo del bloqueo de I-8: antes y después

    /// Devuelve si el «callback» agotó su espera (bloqueo detectado) y el contador de retiradas.
    /// Todo el escenario (incluida la espera de hasta 5 s del bloqueo) corre en hilos propios: ningún hilo
    /// del pool cooperativo queda bloqueado mientras tanto (I-6, §20).
    private static func lockOrderScenario(terminate: @escaping @Sendable (@escaping @Sendable () -> Void) -> @Sendable () -> Void) async -> (deadlock: Bool, releases: Counter) {
        await withCheckedContinuation { (continuation: CheckedContinuation<(deadlock: Bool, releases: Counter), Never>) in
            Thread.detachNewThread { continuation.resume(returning: Self.lockOrderScenarioBlocking(terminate: terminate)) }
        }
    }

    private static func lockOrderScenarioBlocking(terminate: (@escaping @Sendable () -> Void) -> @Sendable () -> Void) -> (deadlock: Bool, releases: Counter) {
        let firestoreMutex = NSLock()
        let releases = Counter()
        let inCallback = DispatchSemaphore(value: 0), terminateReturned = DispatchSemaphore(value: 0), finished = DispatchSemaphore(value: 0)
        let deadlocks = Counter()
        let doTerminate = terminate { firestoreMutex.lock(); releases.increment(); firestoreMutex.unlock() }

        Thread.detachNewThread {
            firestoreMutex.lock()                       // el callback de Firestore tiene su mutex
            inCallback.signal()
            if terminateReturned.wait(timeout: .now() + 5) == .timedOut {
                deadlocks.increment()                   // necesitaba que la terminación volviera: bloqueo
            }
            firestoreMutex.unlock()                     // se deshace el bloqueo para que la prueba termine
            finished.signal()
        }
        Thread.detachNewThread {
            inCallback.wait()
            doTerminate()                               // la cancelación termina el flujo
            terminateReturned.signal()
        }
        finished.wait()
        return (deadlocks.count > 0, releases)
    }

    @Test("Modelo de I-8 · retirada síncrona (comportamiento anterior): el ciclo se bloquea")
    func previousBehaviourDeadlocks() async {
        // Comportamiento anterior: `onTermination = { registration.remove() }`.
        let result = await Self.lockOrderScenario { release in { release() } }
        #expect(result.deadlock, "El modelo debe reproducir el bloqueo de la retirada síncrona")
    }

    @Test("Modelo de I-8 · LiveListenerLifecycle (comportamiento corregido): sin bloqueo y una retirada")
    func correctedBehaviourDoesNotDeadlock() async {
        let queue = Self.queue()
        let result = await Self.lockOrderScenario { release in
            let lifecycle = LiveListenerLifecycle(releaseQueue: queue)
            lifecycle.attach(release)
            return { lifecycle.terminate() }
        }
        await Self.drain(queue)
        #expect(!result.deadlock, "La terminación no debe esperar al mutex de Firestore")
        #expect(result.releases.count == 1, "Una sola retirada, cuando el callback suelta el mutex")
    }
}
