import Darwin
import Foundation
import Testing

/// Proxy TCP local entre el SDK de Firebase y el emulador, para producir interrupciones
/// **reales** de la comunicación (no simuladas con dobles de prueba):
/// - `.forward`: reenvía los bytes en ambos sentidos.
/// - `.refuse`: cierra el puerto y todas las conexiones; las nuevas se rechazan (ECONNREFUSED).
/// - `.blackhole`: acepta conexiones pero no reenvía nada (el servidor «no responde»).
///
/// I-3 · CORREGIDO (docs/I3-INVESTIGATION-001-C5.md §4):
/// - C1/C2: solo se da por bueno con el puerto escuchando, con un puerto real (≠ 0) leído en ese momento.
///   Tiempo agotado y errores de apertura lanzan `Failure`, nunca un proxy.
/// - C3: creación asíncrona, sin semáforos ni `Thread.sleep` en hilos de Swift Concurrency.
/// - C4: límite operativo de 5 s, sin cambios, medido en cada creación.
/// - C5: la reapertura tras `.refuse` lanza un error explícito si no vuelve a escuchar.
/// - C6: un fallo del listener después de estar listo se registra y lo informa el siguiente `setMode`.
/// - C7: todos los errores se describen como «Infraestructura de prueba: …».
/// Cada creación resuelve su continuación UNA sola vez (`ListenerMonitor`) y libera el listener
/// en cualquier camino de error (recuento en `TCPToggleProxy.live`).
///
/// I-3 / I-11 · C5 §20 (autorizado por LF’AZ): el transporte es de sockets BSD (`I3Sockets.swift`) en
/// lugar de `NWListener`/`NWConnection`. «.ready» es ahora «`bind` + `listen` correctos y puerto real
/// leído con `getsockname`»; la liberación del listener se confirma al cerrar su socket. La API, los
/// modos, el límite de 5 s, la compuerta de R1/R1b, el recuento de liberación y los errores no cambian.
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

    /// Límite operativo para estar escuchando (sin cambios respecto al original: 5 s).
    static let readinessLimit: Duration = .seconds(5)
    /// Listeners creados y aún no liberados (medida de liberación de recursos).
    static let live = LiveListenerCount()

    /// Tiempos de la creación, medidos por separado (I-3 fase 2b):
    /// - `readySignalMs`: puerto escuchando (`listen` correcto), en la cola del proxy;
    /// - `resumedMs`: reanudación de la tarea que espera la creación (incluye el planificador).
    struct CreationTiming: Sendable {
        let readySignalMs: Int
        let resumedMs: Int
    }

    let port: UInt16
    let timing: CreationTiming
    private let target: UInt16
    private let queue: DispatchQueue
    /// Recuentos a los que se apuntan los listeners de este proxy: el global y, si la prueba
    /// lo pide, el suyo propio (`ledger`), para medir la liberación sin contar otras pruebas.
    private let counters: [LiveListenerCount]
    private let lock = NSLock()
    private var listener: I3SocketListener?
    private var connections: [ObjectIdentifier: any I3Cancellable] = [:]
    private var mode: Mode = .forward
    private var lateFailure: String?

    private init(port: UInt16, timing: CreationTiming, target: UInt16, queue: DispatchQueue,
                 counters: [LiveListenerCount]) {
        self.port = port
        self.timing = timing
        self.target = target
        self.queue = queue
        self.counters = counters
    }

    /// Crea el proxy y devuelve solo cuando escucha de verdad en un puerto real.
    /// `readinessGate` (solo pruebas) retiene la apertura del puerto hasta `leave()`.
    /// `ledger` (solo pruebas) cuenta únicamente los listeners de la prueba que lo pasa.
    /// `pendingGauge` (solo el experimento R3X) mide cuántos listeners están arrancados y aún sin
    /// resolver (ni listos, ni fallo, ni plazo agotado): la concurrencia EFECTIVA, no las tareas.
    static func start(targetPort: UInt16, readinessGate: DispatchGroup? = nil,
                      ledger: LiveListenerCount? = nil, pendingGauge: I3PendingGauge? = nil) async throws -> TCPToggleProxy {
        guard targetPort != 0 else { throw Failure.invalidPort(targetPort) }
        let queue = DispatchQueue(label: "qsym.proxy")
        let counters = [live] + (ledger.map { [$0] } ?? [])
        let opened = try await openListener(on: 0, queue: queue, gate: readinessGate, timeout: readinessLimit,
                                            counters: counters, pendingGauge: pendingGauge)
        let timing = CreationTiming(readySignalMs: opened.readySignalMs, resumedMs: opened.readyMs)
        let proxy = TCPToggleProxy(port: opened.port, timing: timing, target: targetPort, queue: queue, counters: counters)
        proxy.install(opened)
        // «listo en» conserva el significado de las fases anteriores (reanudación de la tarea).
        print("EVIDENCIA I-3 proxy · creado · puerto=\(opened.port) destino=\(targetPort) listo en \(opened.readyMs) ms · señal .ready en \(opened.readySignalMs) ms")
        return proxy
    }

    deinit { shutdown() }

    /// Cierre explícito: cierra el puerto y todas las conexiones. La liberación efectiva del
    /// listener la confirma el cierre de su socket (recuento global y, si lo hay, el de la prueba).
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
    private func swapMode(_ newMode: Mode) -> ([any I3Cancellable], I3SocketListener?, String?) {
        lock.lock(); defer { lock.unlock() }
        mode = newMode
        let old = Array(connections.values)
        connections.removeAll()
        var toCancel: I3SocketListener?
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
        guard !hasListener() else { return }
        let clock = ContinuousClock()
        let started = clock.now
        var attempts = 0
        var lastError = "ninguno"
        while clock.now - started < Self.readinessLimit {
            attempts += 1
            do {
                let opened = try await Self.openListener(on: port, queue: queue, gate: nil,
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
        opened.listener.setRoute { [weak self] fd in
            if let self { self.accept(fd) } else { _ = Darwin.close(fd) }
        }
        opened.monitor.setLateFailureHandler { [weak self] error in self?.recordLateFailure(error) }
        lock.lock(); listener = opened.listener; lock.unlock()
    }

    private func recordLateFailure(_ error: String) {
        lock.lock(); lateFailure = error; lock.unlock()
        print("EVIDENCIA I-3 proxy · listener falló después de .ready · puerto=\(port) · \(error)")
    }

    // MARK: - Apertura con disponibilidad explícita

    private struct Opened: @unchecked Sendable {
        let listener: I3SocketListener
        let port: UInt16
        let monitor: ListenerMonitor
        let readyMs: Int
        let readySignalMs: Int
    }

    /// Guarda el listener creado en la cola del proxy para el camino de error de la tarea.
    private final class OpenedHolder: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: I3SocketListener?
        func set(_ listener: I3SocketListener) { lock.lock(); stored = listener; lock.unlock() }
        var value: I3SocketListener? { lock.lock(); defer { lock.unlock() }; return stored }
    }

    private static func openListener(on requested: UInt16, queue: DispatchQueue, gate: DispatchGroup?,
                                     timeout: Duration, counters: [LiveListenerCount],
                                     pendingGauge: I3PendingGauge? = nil) async throws -> Opened {
        let token = LiveListenerCount.register(in: counters)
        let monitor = ListenerMonitor()
        let pending = pendingGauge?.token()
        monitor.setOnResolve { pending?.end() }
        let clock = ContinuousClock()
        let started = clock.now
        let holder = OpenedHolder()
        do {
            let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
                monitor.arm(continuation)
                queue.asyncAfter(deadline: .now() + .milliseconds(i3Milliseconds(timeout))) {
                    monitor.resolve(.failure(Failure.notReady(state: "timeout", elapsedMs: i3Milliseconds(clock.now - started))))
                }
                // La apertura entera (socket, bind, listen, getsockname) corre en la cola del proxy, igual
                // que el plazo: o termina antes del plazo o no empieza.
                let begin: @Sendable () -> Void = {
                    guard monitor.markStartedIfUnresolved() else { return }
                    pending?.begin()
                    let opened = I3Socket.listenOrError(port: requested)
                    let ms = i3Milliseconds(clock.now - started)
                    guard let value = opened.value else {
                        monitor.resolve(.failure(Failure.notReady(state: "failed(\(opened.error ?? "?"))", elapsedMs: ms)))
                        return
                    }
                    let fd = value.fd, actual = value.port
                    let listener = I3SocketListener(fd: fd, port: actual, queue: queue, onClosed: { token.release() })
                    listener.setLateErrorHandler { monitor.reportLateFailure($0) }
                    holder.set(listener)
                    monitor.recordReadySignal(ms)
                    if actual != 0 {
                        monitor.resolve(.success(actual))
                    } else {
                        monitor.resolve(.failure(Failure.invalidPort(actual)))
                    }
                }
                if let gate {
                    gate.notify(queue: queue, execute: begin)
                } else {
                    queue.async(execute: begin)
                }
            }
            guard let listener = holder.value else { throw Failure.notReady(state: "sin listener", elapsedMs: i3Milliseconds(clock.now - started)) }
            return Opened(listener: listener, port: port, monitor: monitor, readyMs: i3Milliseconds(clock.now - started),
                          readySignalMs: monitor.readySignalMs ?? -1)
        } catch {
            // Un listener abierto se cierra (su cierre libera el recuento); si nunca llegó a abrirse,
            // se libera aquí. `release` es idempotente: nunca cuenta dos veces.
            if let listener = holder.value { listener.cancel() } else { token.release() }
            print("EVIDENCIA I-3 proxy · creación rechazada · \(error)")
            throw error
        }
    }

    // MARK: - Reenvío

    private func accept(_ inbound: Int32) {
        lock.lock()
        let current = mode
        lock.unlock()
        switch current {
        case .refuse:
            _ = Darwin.close(inbound)
        case .blackhole:
            let held = I3HeldSocket(inbound) // aceptada, sin reenviar nada
            register(held)
        case .forward:
            let pipe = I3SocketPipe(inbound: inbound)
            register(pipe)
            pipe.startForwarding(to: target)
        }
    }

    private func register(_ connection: any I3Cancellable) {
        lock.lock(); connections[ObjectIdentifier(connection)] = connection; lock.unlock()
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
