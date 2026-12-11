import Foundation
import Network
import Testing

/// Proxy TCP local entre el SDK de Firebase y el emulador, para producir interrupciones
/// **reales** de la comunicación (no simuladas con dobles de prueba):
/// - `.forward`: reenvía los bytes en ambos sentidos.
/// - `.refuse`: cierra el puerto y todas las conexiones; las nuevas se rechazan (ECONNREFUSED).
/// - `.blackhole`: acepta conexiones pero no reenvía nada (el servidor «no responde»).
///
/// I-3 · CORREGIDO (docs/I3-INVESTIGATION-001-C5.md §4):
/// - C1/C2: solo se da por bueno en `.ready`, con un puerto real (≠ 0) leído en ese momento.
///   Tiempo agotado, `.waiting`, `.failed` y `.cancelled` lanzan `Failure`, nunca un proxy.
/// - C3: creación asíncrona, sin semáforos ni `Thread.sleep` en hilos de Swift Concurrency.
/// - C4: límite operativo de 5 s, sin cambios, medido en cada creación.
/// - C5: la reapertura tras `.refuse` lanza un error explícito si no vuelve a escuchar.
/// - C6: un fallo del listener después de `.ready` se registra y lo informa el siguiente `setMode`.
/// - C7: todos los errores se describen como «Infraestructura de prueba: …».
/// Cada creación resuelve su continuación UNA sola vez (`ListenerMonitor`) y libera el listener
/// en cualquier camino de error (recuento en `TCPToggleProxy.live`).
final class TCPToggleProxy: @unchecked Sendable {
    enum Mode: String { case forward, refuse, blackhole }

    enum Failure: Error, CustomStringConvertible {
        case notReady(state: String, elapsedMs: Int)
        case invalidPort(UInt16?)
        case reopenFailed(port: UInt16, attempts: Int, elapsedMs: Int, lastError: String)
        case listenerFailedAfterReady(String)

        var description: String {
            switch self {
            case .notReady(let state, let ms):
                "Infraestructura de prueba: el proxy no llegó a .ready (\(state), \(ms) ms)"
            case .invalidPort(let port):
                "Infraestructura de prueba: puerto no válido (\(port.map { "\($0)" } ?? "nil"))"
            case .reopenFailed(let port, let attempts, let ms, let last):
                "Infraestructura de prueba: no se pudo reabrir el puerto \(port) (\(attempts) intentos en \(ms) ms; último: \(last))"
            case .listenerFailedAfterReady(let error):
                "Infraestructura de prueba: el listener falló después de estar listo (\(error))"
            }
        }

        var isTimeout: Bool { if case .notReady(let state, _) = self { state == "timeout" } else { false } }
    }

    /// Límite operativo para llegar a `.ready` (sin cambios respecto al original: 5 s).
    static let readinessLimit: Duration = .seconds(5)
    /// Listeners creados y aún no liberados (medida de liberación de recursos).
    static let live = LiveListenerCount()

    /// Tiempos de la creación, medidos por separado (I-3 fase 2b):
    /// - `readySignalMs`: llegada de `.ready` a la cola de red del listener;
    /// - `resumedMs`: reanudación de la tarea que espera la creación (incluye el planificador).
    struct CreationTiming: Sendable {
        let readySignalMs: Int
        let resumedMs: Int
    }

    let port: UInt16
    let timing: CreationTiming
    private let target: NWEndpoint.Port
    private let queue: DispatchQueue
    /// Recuentos a los que se apuntan los listeners de este proxy: el global y, si la prueba
    /// lo pide, el suyo propio (`ledger`), para medir la liberación sin contar otras pruebas.
    private let counters: [LiveListenerCount]
    private let lock = NSLock()
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var mode: Mode = .forward
    private var lateFailure: String?

    private init(port: UInt16, timing: CreationTiming, target: NWEndpoint.Port, queue: DispatchQueue,
                 counters: [LiveListenerCount]) {
        self.port = port
        self.timing = timing
        self.target = target
        self.queue = queue
        self.counters = counters
    }

    /// Crea el proxy y devuelve solo cuando escucha de verdad en un puerto real.
    /// `readinessGate` (solo pruebas) retiene el arranque del listener hasta `leave()`.
    /// `ledger` (solo pruebas) cuenta únicamente los listeners de la prueba que lo pasa.
    /// `pendingGauge` (solo el experimento R3X) mide cuántos listeners están arrancados y aún sin
    /// resolver (ni `.ready`, ni fallo, ni plazo agotado): la concurrencia EFECTIVA, no las tareas.
    static func start(targetPort: UInt16, readinessGate: DispatchGroup? = nil,
                      ledger: LiveListenerCount? = nil, pendingGauge: I3PendingGauge? = nil) async throws -> TCPToggleProxy {
        guard let target = NWEndpoint.Port(rawValue: targetPort), targetPort != 0 else { throw Failure.invalidPort(targetPort) }
        let queue = DispatchQueue(label: "qsym.proxy")
        let counters = [live] + (ledger.map { [$0] } ?? [])
        let opened = try await openListener(on: .any, queue: queue, gate: readinessGate, timeout: readinessLimit,
                                            counters: counters, pendingGauge: pendingGauge)
        let timing = CreationTiming(readySignalMs: opened.readySignalMs, resumedMs: opened.readyMs)
        let proxy = TCPToggleProxy(port: opened.port, timing: timing, target: target, queue: queue, counters: counters)
        proxy.install(opened)
        // «listo en» conserva el significado de las fases anteriores (reanudación de la tarea).
        print("EVIDENCIA I-3 proxy · creado · puerto=\(opened.port) destino=\(targetPort) listo en \(opened.readyMs) ms · señal .ready en \(opened.readySignalMs) ms")
        return proxy
    }

    deinit { shutdown() }

    /// Cierre explícito: cancela el listener y todas las conexiones. La liberación efectiva del
    /// listener la confirma su `.cancelled` (recuento global y, si lo hay, el de la prueba).
    func stop() { shutdown() }

    func setMode(_ newMode: Mode) async throws {
        let (old, toCancel, failure) = swapMode(newMode)
        old.forEach { $0.cancel() }
        toCancel?.cancel()
        guard newMode != .refuse else { return }
        if let failure { throw Failure.listenerFailedAfterReady(failure) }
        try await ensureListener()
    }

    /// Sección crítica síncrona (NSLock no se admite directamente en funciones asíncronas).
    private func swapMode(_ newMode: Mode) -> ([NWConnection], NWListener?, String?) {
        lock.lock(); defer { lock.unlock() }
        mode = newMode
        let old = Array(connections.values)
        connections.removeAll()
        var toCancel: NWListener?
        if newMode == .refuse {
            toCancel = listener
            listener = nil
        }
        return (old, toCancel, lateFailure)
    }

    private func hasListener() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return listener != nil
    }

    private func shutdown() {
        lock.lock()
        let old = Array(connections.values)
        connections.removeAll()
        let toCancel = listener
        listener = nil
        lock.unlock()
        old.forEach { $0.cancel() }
        toCancel?.cancel()
    }

    /// Reabre el MISMO puerto tras `.refuse`, dentro del límite operativo. El sistema puede tardar
    /// unos instantes en liberar el puerto, por eso se reintenta el enlace DENTRO de esos 5 s:
    /// cada intento se mide y, si se agota el límite, se lanza un error explícito.
    private func ensureListener() async throws {
        guard !hasListener(), let requested = NWEndpoint.Port(rawValue: port) else { return }
        let clock = ContinuousClock()
        let started = clock.now
        var attempts = 0
        var lastError = "ninguno"
        while clock.now - started < Self.readinessLimit {
            attempts += 1
            do {
                let opened = try await Self.openListener(on: requested, queue: queue, gate: nil,
                                                         timeout: Self.readinessLimit - (clock.now - started),
                                                         counters: counters)
                guard opened.port == port else {
                    opened.listener.cancel()
                    throw Failure.invalidPort(opened.port)
                }
                install(opened)
                print("EVIDENCIA I-3 proxy · reapertura · puerto=\(port) intentos=\(attempts) en \(i3Milliseconds(clock.now - started)) ms")
                return
            } catch let failure as Failure {
                if case .invalidPort = failure { throw failure }
                lastError = failure.description
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        let failure = Failure.reopenFailed(port: port, attempts: attempts, elapsedMs: i3Milliseconds(clock.now - started), lastError: lastError)
        print("EVIDENCIA I-3 proxy · \(failure)")
        throw failure
    }

    private func install(_ opened: Opened) {
        opened.listener.newConnectionHandler = { [weak self] in self?.accept($0) }
        opened.monitor.setLateFailureHandler { [weak self] error in self?.recordLateFailure(error) }
        lock.lock(); listener = opened.listener; lock.unlock()
    }

    private func recordLateFailure(_ error: String) {
        lock.lock(); lateFailure = error; lock.unlock()
        print("EVIDENCIA I-3 proxy · listener falló después de .ready · puerto=\(port) · \(error)")
    }

    // MARK: - Apertura con disponibilidad explícita

    private struct Opened: @unchecked Sendable {
        let listener: NWListener
        let port: UInt16
        let monitor: ListenerMonitor
        let readyMs: Int
        let readySignalMs: Int
    }

    private static func openListener(on requested: NWEndpoint.Port, queue: DispatchQueue, gate: DispatchGroup?,
                                     timeout: Duration, counters: [LiveListenerCount],
                                     pendingGauge: I3PendingGauge? = nil) async throws -> Opened {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let listener: NWListener
        do {
            listener = try NWListener(using: params, on: requested)
        } catch {
            throw Failure.notReady(state: "creación: \(error)", elapsedMs: 0)
        }
        let token = LiveListenerCount.register(in: counters)
        let monitor = ListenerMonitor()
        let pending = pendingGauge?.token()
        monitor.setOnResolve { pending?.end() }
        let clock = ContinuousClock()
        let started = clock.now
        listener.newConnectionHandler = { $0.cancel() }
        do {
            let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
                monitor.arm(continuation)
                listener.stateUpdateHandler = { [weak listener] state in
                    let ms = i3Milliseconds(clock.now - started)
                    switch state {
                    case .ready:
                        monitor.recordReadySignal(ms)
                        if let p = listener?.port?.rawValue, p != 0 {
                            monitor.resolve(.success(p))
                        } else {
                            monitor.resolve(.failure(Failure.invalidPort(listener?.port?.rawValue)))
                        }
                    case .waiting(let error):
                        monitor.resolve(.failure(Failure.notReady(state: "waiting(\(error))", elapsedMs: ms)))
                    case .failed(let error):
                        if !monitor.resolve(.failure(Failure.notReady(state: "failed(\(error))", elapsedMs: ms))) {
                            monitor.reportLateFailure("\(error)")
                        }
                    case .cancelled:
                        token.release()
                        monitor.resolve(.failure(Failure.notReady(state: "cancelled", elapsedMs: ms)))
                    default:
                        break
                    }
                }
                queue.asyncAfter(deadline: .now() + .milliseconds(i3Milliseconds(timeout))) {
                    monitor.resolve(.failure(Failure.notReady(state: "timeout", elapsedMs: i3Milliseconds(clock.now - started))))
                }
                if let gate {
                    gate.notify(queue: queue) {
                        if monitor.markStartedIfUnresolved() { pending?.begin(); listener.start(queue: queue) }
                    }
                } else if monitor.markStartedIfUnresolved() {
                    pending?.begin()
                    listener.start(queue: queue)
                }
            }
            return Opened(listener: listener, port: port, monitor: monitor, readyMs: i3Milliseconds(clock.now - started),
                          readySignalMs: monitor.readySignalMs ?? -1)
        } catch {
            listener.cancel()
            // Un listener que nunca arrancó no entrega .cancelled: se libera aquí (una sola vez).
            if !monitor.wasStarted { token.release() }
            print("EVIDENCIA I-3 proxy · creación rechazada · \(error)")
            throw error
        }
    }

    // MARK: - Reenvío (sin cambios)

    private func accept(_ inbound: NWConnection) {
        lock.lock()
        let current = mode
        connections[ObjectIdentifier(inbound)] = inbound
        lock.unlock()
        inbound.start(queue: queue)
        switch current {
        case .refuse:
            inbound.cancel()
        case .blackhole:
            break // aceptada, sin reenviar nada
        case .forward:
            let outbound = NWConnection(host: "127.0.0.1", port: target, using: .tcp)
            lock.lock(); connections[ObjectIdentifier(outbound)] = outbound; lock.unlock()
            outbound.start(queue: queue)
            pipe(from: inbound, to: outbound)
            pipe(from: outbound, to: inbound)
        }
    }

    private func pipe(from: NWConnection, to: NWConnection) {
        from.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            if let data, !data.isEmpty {
                to.send(content: data, completion: .contentProcessed { _ in })
            }
            if isComplete || error != nil {
                from.cancel()
                to.cancel()
                return
            }
            self?.pipe(from: from, to: to)
        }
    }
}

/// Resuelve la creación de un listener UNA sola vez, venga la señal de `.ready`, `.waiting`,
/// `.failed`, `.cancelled` o del plazo. Las señales posteriores se ignoran (y un `.failed`
/// posterior a `.ready` se notifica como fallo tardío).
final class ListenerMonitor: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<UInt16, any Error>?
    private var resolved = false
    private var started = false
    private var lateFailureHandler: (@Sendable (String) -> Void)?
    private var pendingLateFailure: String?
    private var readySignal: Int?

    /// Momento (ms desde el inicio) en que llegó `.ready` a la cola de red; se guarda el primero.
    func recordReadySignal(_ ms: Int) {
        lock.lock(); if readySignal == nil { readySignal = ms }; lock.unlock()
    }
    var readySignalMs: Int? { lock.lock(); defer { lock.unlock() }; return readySignal }

    func arm(_ continuation: CheckedContinuation<UInt16, any Error>) {
        lock.lock(); self.continuation = continuation; lock.unlock()
    }

    /// Devuelve `true` solo para la llamada que resuelve.
    @discardableResult
    func resolve(_ result: Result<UInt16, any Error>) -> Bool {
        lock.lock()
        guard !resolved else { lock.unlock(); return false }
        resolved = true
        let c = continuation
        continuation = nil
        let hook = onResolve
        lock.unlock()
        hook?()
        c?.resume(with: result)
        return true
    }

    private var onResolve: (@Sendable () -> Void)?
    /// Se llama una sola vez, en el momento de la resolución (antes de reanudar la tarea).
    func setOnResolve(_ hook: @escaping @Sendable () -> Void) {
        lock.lock(); onResolve = hook; lock.unlock()
    }

    var isResolved: Bool { lock.lock(); defer { lock.unlock() }; return resolved }
    var wasStarted: Bool { lock.lock(); defer { lock.unlock() }; return started }

    /// Marca el arranque solo si la creación sigue pendiente (no se arranca un listener ya rechazado).
    func markStartedIfUnresolved() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !resolved else { return false }
        started = true
        return true
    }

    func setLateFailureHandler(_ handler: @escaping @Sendable (String) -> Void) {
        lock.lock()
        lateFailureHandler = handler
        let pending = pendingLateFailure
        pendingLateFailure = nil
        lock.unlock()
        if let pending { handler(pending) }
    }

    func reportLateFailure(_ error: String) {
        lock.lock()
        let handler = lateFailureHandler
        if handler == nil { pendingLateFailure = error }
        lock.unlock()
        handler?(error)
    }
}

/// Ejecuta un paso de infraestructura en una tarea en segundo plano sin perder su error:
/// un fallo del proxy se registra como incidencia de la prueba, nunca se ignora.
func infraStep(_ body: () async throws -> Void) async {
    do { try await body() } catch { Issue.record("\(error)") }
}

/// Milisegundos enteros de una duración (para las líneas de evidencia).
func i3Milliseconds(_ d: Duration) -> Int {
    Int(d.components.seconds) * 1000 + Int(d.components.attoseconds / 1_000_000_000_000_000)
}

final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    func set() { lock.lock(); flag = true; lock.unlock() }
    var value: Bool { lock.lock(); defer { lock.unlock() }; return flag }
}

/// Cuenta los listeners vivos: cada uno se registra al crearse y se libera una sola vez.
/// Un mismo listener puede apuntarse a varios recuentos (el global y el de su prueba).
final class LiveListenerCount: @unchecked Sendable {
    final class Token: @unchecked Sendable {
        private let lock = NSLock()
        private var released = false
        private let owners: [LiveListenerCount]
        init(owners: [LiveListenerCount]) { self.owners = owners }
        func release() {
            lock.lock(); let first = !released; released = true; lock.unlock()
            if first { owners.forEach { $0.decrement() } }
        }
    }
    private let lock = NSLock()
    private var count = 0
    private var total = 0
    /// Listeners vivos (registrados y aún no liberados).
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
    /// Listeners registrados en total: demuestra que la medida no está vacía.
    var registered: Int { lock.lock(); defer { lock.unlock() }; return total }
    static func register(in owners: [LiveListenerCount]) -> Token {
        owners.forEach { $0.increment() }
        return Token(owners: owners)
    }
    func register() -> Token { Self.register(in: [self]) }
    private func increment() { lock.lock(); count += 1; total += 1; lock.unlock() }
    fileprivate func decrement() { lock.lock(); count -= 1; lock.unlock() }
}
