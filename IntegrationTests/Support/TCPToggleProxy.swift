import Foundation
import Network

/// Proxy TCP local entre el SDK de Firebase y el emulador, para producir interrupciones
/// **reales** de la comunicación (no simuladas con dobles de prueba):
/// - `.forward`: reenvía los bytes en ambos sentidos.
/// - `.refuse`: cierra el puerto y todas las conexiones; las nuevas se rechazan (ECONNREFUSED).
/// - `.blackhole`: acepta conexiones pero no reenvía nada (el servidor «no responde»).
///
/// I-3 · FASE DE REPRODUCCIÓN (rama investigation/i3-tcp-proxy): comportamiento SIN CAMBIOS.
/// Solo se añaden medidas («EVIDENCIA I-3 …», recuento de listeners vivos) y una compuerta de
/// pruebas (`readinessGate`) que retiene el arranque del listener para controlar de forma
/// determinista cuándo puede llegar a `.ready` (docs/I3-INVESTIGATION-001-C5.md §5).
final class TCPToggleProxy: @unchecked Sendable {
    enum Mode: String { case forward, refuse, blackhole }

    /// Listeners creados y aún no cancelados (medida de liberación de recursos).
    static let live = LiveListenerCount()

    let port: UInt16
    private let target: NWEndpoint.Port
    private let queue = DispatchQueue(label: "qsym.proxy")
    private let lock = NSLock()
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var mode: Mode = .forward

    init(targetPort: UInt16, readinessGate: DispatchGroup? = nil) throws {
        target = NWEndpoint.Port(rawValue: targetPort)!
        let first = try Self.startListener(on: .any, queue: queue, gate: readinessGate)
        port = first.port!.rawValue
        listener = first
        first.newConnectionHandler = { [weak self] in self?.accept($0) }
        print("EVIDENCIA I-3 proxy · creado · puerto=\(port) destino=\(targetPort)")
    }

    deinit { setMode(.refuse) }

    func setMode(_ newMode: Mode) {
        lock.lock()
        mode = newMode
        let old = Array(connections.values)
        connections.removeAll()
        var toCancel: NWListener?
        if newMode == .refuse {
            toCancel = listener
            listener = nil
        }
        lock.unlock()
        old.forEach { $0.cancel() }
        toCancel?.cancel()
        if newMode != .refuse { ensureListener() }
    }

    private func ensureListener() {
        lock.lock()
        let needsListener = listener == nil
        lock.unlock()
        guard needsListener else { return }
        // Reabre el mismo puerto (reutilización local permitida).
        for attempt in 1...50 {
            if let l = try? Self.startListener(on: NWEndpoint.Port(rawValue: port)!, queue: queue, gate: nil) {
                l.newConnectionHandler = { [weak self] in self?.accept($0) }
                lock.lock(); listener = l; lock.unlock()
                print("EVIDENCIA I-3 proxy · reapertura · puerto=\(port) intento=\(attempt)")
                return
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        print("EVIDENCIA I-3 proxy · reapertura FALLIDA sin error · puerto=\(port) · el proxy queda sin listener")
    }

    private static func startListener(on port: NWEndpoint.Port, queue: DispatchQueue, gate: DispatchGroup?) throws -> NWListener {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let listener = try NWListener(using: params, on: port)
        let token = live.register()
        let ready = DispatchSemaphore(value: 0)
        let failed = LockedFlag()
        let wasReady = LockedFlag()
        let clock = ContinuousClock()
        let started = clock.now
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready:
                wasReady.set()
                print("EVIDENCIA I-3 proxy · listener listo en \(i3Milliseconds(clock.now - started)) ms")
                ready.signal()
            case .failed:
                failed.set(); ready.signal()
            case .cancelled:
                token.release()
                failed.set(); ready.signal()
            default: break
            }
        }
        listener.newConnectionHandler = { $0.cancel() }
        if let gate {
            gate.notify(queue: queue) { listener.start(queue: queue) }
        } else {
            listener.start(queue: queue)
        }
        _ = ready.wait(timeout: .now() + 5)
        let portText = listener.port.map { "\($0.rawValue)" } ?? "nil"
        print("EVIDENCIA I-3 proxy · startListener devuelve tras \(i3Milliseconds(clock.now - started)) ms · listo=\(wasReady.value) fallo=\(failed.value) puerto=\(portText)")
        if failed.value || listener.port == nil { listener.cancel(); throw NWError.posix(.EADDRINUSE) }
        return listener
    }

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
final class LiveListenerCount: @unchecked Sendable {
    final class Token: @unchecked Sendable {
        private let lock = NSLock()
        private var released = false
        private let owner: LiveListenerCount
        init(owner: LiveListenerCount) { self.owner = owner }
        func release() {
            lock.lock(); let first = !released; released = true; lock.unlock()
            if first { owner.decrement() }
        }
    }
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
    func register() -> Token { lock.lock(); count += 1; lock.unlock(); return Token(owner: self) }
    func decrement() { lock.lock(); count -= 1; lock.unlock() }
}
