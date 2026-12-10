import Foundation
import Network

/// Utilidades de red para las pruebas de I-3 (docs/I3-INVESTIGATION-001-C5.md §5).
/// Independientes de `TCPToggleProxy`: un servidor de eco local como destino y un cliente TCP
/// con plazos explícitos. Cada continuación se reanuda UNA sola vez (`I3Once`).

enum I3NetError: Error, CustomStringConvertible {
    case timeout(String)
    case closed(String)
    case failed(String)
    var description: String {
        switch self {
        case .timeout(let s): "tiempo agotado: \(s)"
        case .closed(let s): "conexión cerrada: \(s)"
        case .failed(let s): "fallo: \(s)"
        }
    }
}

/// Reanuda una continuación una sola vez, venga de donde venga la señal (estado, fallo o plazo).
final class I3Once<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, any Error>?
    init(_ continuation: CheckedContinuation<T, any Error>) { self.continuation = continuation }
    @discardableResult
    func resume(_ result: Result<T, any Error>) -> Bool {
        lock.lock(); let c = continuation; continuation = nil; lock.unlock()
        guard let c else { return false }
        c.resume(with: result)
        return true
    }
}

/// Servidor de eco en 127.0.0.1, puerto dinámico. Solo se devuelve una vez en `.ready`.
final class I3EchoServer: @unchecked Sendable {
    let port: UInt16
    private let listener: NWListener
    private let queue: DispatchQueue

    private init(port: UInt16, listener: NWListener, queue: DispatchQueue) {
        self.port = port; self.listener = listener; self.queue = queue
    }

    static func start() async throws -> I3EchoServer {
        let queue = DispatchQueue(label: "qsym.i3.echo")
        let listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            I3EchoServer.echo(connection)
        }
        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            let once = I3Once<UInt16>(continuation)
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if let p = listener.port?.rawValue, p != 0 { once.resume(.success(p)) }
                    else { once.resume(.failure(I3NetError.failed("eco sin puerto"))) }
                case .failed(let error): once.resume(.failure(I3NetError.failed("eco: \(error)")))
                case .cancelled: once.resume(.failure(I3NetError.closed("eco cancelado")))
                default: break
                }
            }
            queue.asyncAfter(deadline: .now() + 5) { once.resume(.failure(I3NetError.timeout("eco no listo en 5 s"))) }
            listener.start(queue: queue)
        }
        return I3EchoServer(port: port, listener: listener, queue: queue)
    }

    private static func echo(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, isComplete, error in
            if let data, !data.isEmpty {
                connection.send(content: data, completion: .contentProcessed { _ in })
            }
            if isComplete || error != nil { connection.cancel(); return }
            echo(connection)
        }
    }

    func stop() { listener.cancel() }
}

/// Acumulador de bytes protegido para las respuestas del cliente.
private final class I3Buffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    func append(_ d: Data) -> Int { lock.lock(); defer { lock.unlock() }; data.append(d); return data.count }
    var value: Data { lock.lock(); defer { lock.unlock() }; return data }
}

enum I3Client {
    /// Conecta a 127.0.0.1:`port`, envía `payload` y espera recibir exactamente los mismos bytes.
    static func roundTrip(port: UInt16, payload: Data, timeout: TimeInterval = 10) async throws -> Data {
        let queue = DispatchQueue(label: "qsym.i3.client")
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { throw I3NetError.failed("puerto \(port) no válido") }
        let connection = NWConnection(host: "127.0.0.1", port: nwPort, using: .tcp)
        let buffer = I3Buffer()
        defer { connection.cancel() }
        let expected = payload.count
        return try await withCheckedThrowingContinuation { continuation in
            let once = I3Once<Data>(continuation)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.send(content: payload, completion: .contentProcessed { error in
                        if let error { once.resume(.failure(I3NetError.failed("envío: \(error)"))) }
                    })
                    receiveLoop(connection, buffer, expected, once)
                case .waiting(let error): once.resume(.failure(I3NetError.failed("en espera: \(error)")))
                case .failed(let error): once.resume(.failure(I3NetError.failed("conexión: \(error)")))
                case .cancelled: once.resume(.failure(I3NetError.closed("cancelada")))
                default: break
                }
            }
            queue.asyncAfter(deadline: .now() + timeout) {
                once.resume(.failure(I3NetError.timeout("ida y vuelta a \(port) tras \(timeout) s")))
            }
            connection.start(queue: queue)
        }
    }

    private static func receiveLoop(_ connection: NWConnection, _ buffer: I3Buffer, _ expected: Int, _ once: I3Once<Data>) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, isComplete, error in
            if let data, !data.isEmpty, buffer.append(data) >= expected {
                once.resume(.success(buffer.value)); return
            }
            if let error { once.resume(.failure(I3NetError.failed("recepción: \(error)"))); return }
            if isComplete { once.resume(.failure(I3NetError.closed("tras \(buffer.value.count) de \(expected) bytes"))); return }
            receiveLoop(connection, buffer, expected, once)
        }
    }
}

/// Bloquea el hilo actual (síncrono a propósito): R3 lo usa para ocupar hilos del pool cooperativo,
/// como hacen el semáforo y `Thread.sleep` del proxy original en pruebas concurrentes.
func i3BlockCurrentThread(_ seconds: TimeInterval) {
    Thread.sleep(forTimeInterval: seconds)
}
