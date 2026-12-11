#if QSYM_I3_EXPERIMENT
import Foundation
import Network

/// I-3 · REFERENCIA (control del experimento R3X): la creación del proxy ORIGINAL (commit 836b47c),
/// sin corregir, para compararla con la corregida en condiciones equivalentes. Solo se compila en el
/// trabajo del experimento (`QSYM_I3_EXPERIMENT`) y ninguna otra prueba la usa.
/// Comportamiento conservado: espera síncrona de hasta 5 s y devuelve el puerto del listener haya
/// llegado o no a `.ready` (el defecto de I-3). Solo se añaden medidas (llegada de `.ready`,
/// listeners pendientes, recuento de liberación) y un cierre explícito.
final class I3OriginalProxy: @unchecked Sendable {
    let port: UInt16
    let wasReady: Bool
    let readySignalMs: Int?
    private let target: NWEndpoint.Port
    private let queue = DispatchQueue(label: "qsym.proxy.original")
    private let lock = NSLock()
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]

    init(targetPort: UInt16, ledger: LiveListenerCount, pendingGauge: I3PendingGauge) throws {
        target = NWEndpoint.Port(rawValue: targetPort)!
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let listener = try NWListener(using: params, on: .any)
        let token = LiveListenerCount.register(in: [ledger])
        let pending = pendingGauge.token()
        let ready = DispatchSemaphore(value: 0)
        let failed = LockedFlag()
        let readyFlag = LockedFlag()
        let signal = LockedSignalTime()
        let clock = ContinuousClock()
        let started = clock.now
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready:
                signal.set(i3Milliseconds(clock.now - started))
                readyFlag.set(); pending.end(); ready.signal()
            case .failed:
                failed.set(); pending.end(); ready.signal()
            case .cancelled:
                token.release()
                failed.set(); pending.end(); ready.signal()
            default: break
            }
        }
        listener.newConnectionHandler = { $0.cancel() }
        pending.begin()
        listener.start(queue: queue)
        _ = ready.wait(timeout: .now() + 5)
        pending.end()   // plazo de 5 s agotado sin señal: deja de estar pendiente para la medida
        if failed.value || listener.port == nil { listener.cancel(); throw NWError.posix(.EADDRINUSE) }
        port = listener.port!.rawValue   // puede ser 0 si no llegó a .ready (defecto original)
        wasReady = readyFlag.value
        readySignalMs = signal.value
        self.listener = listener
        listener.newConnectionHandler = { [weak self] in self?.accept($0) }
    }

    deinit { stop() }

    func stop() {
        lock.lock()
        let old = Array(connections.values)
        connections.removeAll()
        let toCancel = listener
        listener = nil
        lock.unlock()
        old.forEach { $0.cancel() }
        toCancel?.cancel()
    }

    private func accept(_ inbound: NWConnection) {
        lock.lock(); connections[ObjectIdentifier(inbound)] = inbound; lock.unlock()
        inbound.start(queue: queue)
        let outbound = NWConnection(host: "127.0.0.1", port: target, using: .tcp)
        lock.lock(); connections[ObjectIdentifier(outbound)] = outbound; lock.unlock()
        outbound.start(queue: queue)
        pipe(from: inbound, to: outbound)
        pipe(from: outbound, to: inbound)
    }

    private func pipe(from: NWConnection, to: NWConnection) {
        from.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            if let data, !data.isEmpty { to.send(content: data, completion: .contentProcessed { _ in }) }
            if isComplete || error != nil { from.cancel(); to.cancel(); return }
            self?.pipe(from: from, to: to)
        }
    }
}

final class LockedSignalTime: @unchecked Sendable {
    private let lock = NSLock()
    private var ms: Int?
    func set(_ value: Int) { lock.lock(); if ms == nil { ms = value }; lock.unlock() }
    var value: Int? { lock.lock(); defer { lock.unlock() }; return ms }
}
#endif
