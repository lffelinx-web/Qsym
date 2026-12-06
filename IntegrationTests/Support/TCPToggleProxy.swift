import Foundation
import Network

/// Proxy TCP local entre el SDK de Firebase y el emulador, para producir interrupciones
/// **reales** de la comunicación (no simuladas con dobles de prueba):
/// - `.forward`: reenvía los bytes en ambos sentidos.
/// - `.refuse`: cierra el puerto y todas las conexiones; las nuevas se rechazan (ECONNREFUSED).
/// - `.blackhole`: acepta conexiones pero no reenvía nada (el servidor «no responde»).
final class TCPToggleProxy: @unchecked Sendable {
    enum Mode: String { case forward, refuse, blackhole }

    let port: UInt16
    private let target: NWEndpoint.Port
    private let queue = DispatchQueue(label: "qsym.proxy")
    private let lock = NSLock()
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var mode: Mode = .forward

    init(targetPort: UInt16) throws {
        target = NWEndpoint.Port(rawValue: targetPort)!
        let first = try Self.startListener(on: .any, queue: queue)
        port = first.port!.rawValue
        listener = first
        first.newConnectionHandler = { [weak self] in self?.accept($0) }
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
        for _ in 0..<50 {
            if let l = try? Self.startListener(on: NWEndpoint.Port(rawValue: port)!, queue: queue) {
                l.newConnectionHandler = { [weak self] in self?.accept($0) }
                lock.lock(); listener = l; lock.unlock()
                return
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
    }

    private static func startListener(on port: NWEndpoint.Port, queue: DispatchQueue) throws -> NWListener {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let listener = try NWListener(using: params, on: port)
        let ready = DispatchSemaphore(value: 0)
        let failed = LockedFlag()
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready: ready.signal()
            case .failed, .cancelled: failed.set(); ready.signal()
            default: break
            }
        }
        listener.newConnectionHandler = { $0.cancel() }
        listener.start(queue: queue)
        _ = ready.wait(timeout: .now() + 5)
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

final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    func set() { lock.lock(); flag = true; lock.unlock() }
    var value: Bool { lock.lock(); defer { lock.unlock() }; return flag }
}
