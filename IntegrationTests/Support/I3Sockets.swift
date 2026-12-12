import Darwin
import Foundation

/// I-3 / I-11 · Transporte de la infraestructura de pruebas con sockets BSD (autorizado por LF’AZ, C5 §20).
///
/// Sustituye a `NWListener` en `TCPToggleProxy` e `I3EchoServer` (solo código de pruebas; la app no
/// usa `NWListener`). Equivalencias con el transporte anterior:
/// - `.ready` de `NWListener` → `bind` + `listen` correctos y puerto real (≠ 0) leído con `getsockname`;
/// - `.failed` / `.waiting` → error de `socket`, `bind`, `listen` o `getsockname` (con su `errno`);
/// - `.cancelled` (liberación del listener) → cierre del socket de escucha en el manejador de
///   cancelación de su `DispatchSource`, que es cuando se libera el puerto;
/// - `newConnectionHandler` → `accept` en el manejador de lectura del `DispatchSource`;
/// - `NWConnection` de reenvío → dos hilos propios por conexión con `read`/`write` bloqueantes, fuera
///   del pool cooperativo de Swift Concurrency.
/// Todo escucha solo en 127.0.0.1 y todos los sockets llevan `SO_NOSIGPIPE`: escribir en una conexión
/// cerrada devuelve un error y nunca termina el proceso de pruebas.
enum I3Socket {
    static func errorText(_ code: Int32) -> String { "\(String(cString: strerror(code))) (errno \(code))" }

    /// Socket TCP IPv4 con `SO_NOSIGPIPE`. `nil` y el texto del error si no se puede crear.
    static func make() -> (fd: Int32?, error: String?) {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return (nil, "socket: \(errorText(errno))") }
        var one: Int32 = 1
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        return (fd, nil)
    }

    static func setNonBlocking(_ fd: Int32, _ on: Bool) {
        let flags = Darwin.fcntl(fd, F_GETFL)
        _ = Darwin.fcntl(fd, F_SETFL, on ? (flags | O_NONBLOCK) : (flags & ~O_NONBLOCK))
    }

    static func loopback(_ port: UInt16) -> sockaddr_in {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        return address
    }

    /// Socket de escucha no bloqueante en 127.0.0.1:`port` (0 = puerto dinámico) con `SO_REUSEADDR`
    /// (equivale a `allowLocalEndpointReuse`). Devuelve el descriptor y el puerto real, o el error.
    static func listenOrError(port: UInt16) -> (value: (fd: Int32, port: UInt16)?, error: String?) {
        let made = make()
        guard let fd = made.fd else { return (nil, made.error) }
        var one: Int32 = 1
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        setNonBlocking(fd, true)
        var address = loopback(port)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0 else {
            let text = "bind: \(errorText(errno))"
            _ = Darwin.close(fd)
            return (nil, text)
        }
        guard Darwin.listen(fd, 256) == 0 else {
            let text = "listen: \(errorText(errno))"
            _ = Darwin.close(fd)
            return (nil, text)
        }
        var actual = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &actual) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.getsockname(fd, $0, &length) }
        }
        guard named == 0 else {
            let text = "getsockname: \(errorText(errno))"
            _ = Darwin.close(fd)
            return (nil, text)
        }
        return ((fd, UInt16(bigEndian: actual.sin_port)), nil)
    }

    /// Conexión bloqueante a 127.0.0.1:`port`. `nil` si se rechaza o falla.
    static func connectLoopback(_ port: UInt16) -> Int32? {
        guard let fd = make().fd else { return nil }
        var address = loopback(port)
        var result: Int32
        repeat {
            result = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
            }
        } while result != 0 && errno == EINTR
        guard result == 0 else {
            _ = Darwin.close(fd)
            return nil
        }
        return fd
    }

    /// Escribe todos los bytes (bloqueante). `false` si la conexión se cerró o falló.
    static func writeAll(_ fd: Int32, _ bytes: UnsafeRawBufferPointer) -> Bool {
        guard let base = bytes.baseAddress else { return true }
        var sent = 0
        while sent < bytes.count {
            let n = Darwin.write(fd, base + sent, bytes.count - sent)
            if n > 0 { sent += n } else if n < 0 && errno == EINTR { continue } else { return false }
        }
        return true
    }

    /// Lee hasta `buffer.count` bytes (bloqueante). 0 = fin; -1 = error.
    static func read(_ fd: Int32, into buffer: inout [UInt8]) -> Int {
        while true {
            let n = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if n < 0 && errno == EINTR { continue }
            return n
        }
    }
}

/// Algo que se puede cortar desde fuera (cambio de modo o cierre).
protocol I3Cancellable: AnyObject, Sendable {
    func cancel()
}

/// Socket de escucha con `DispatchSource`. Acepta en su cola y entrega cada conexión al manejador
/// vigente (`route`). Al cancelarlo se cierra el descriptor y se llama a `onClosed` (liberación).
final class I3SocketListener: @unchecked Sendable {
    let port: UInt16
    private let source: DispatchSourceRead
    private let lock = NSLock()
    private var route: (Int32) -> Void = { _ = Darwin.close($0) }
    private var lateError: ((String) -> Void)?
    private var cancelled = false

    /// `fd` debe venir de `I3Socket.listenOrError` (no bloqueante). Queda activo al volver.
    init(fd: Int32, port: UInt16, queue: DispatchQueue, onClosed: @escaping @Sendable () -> Void) {
        self.port = port
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in
            while true {
                let accepted = Darwin.accept(fd, nil, nil)
                if accepted >= 0 {
                    // En Darwin la conexión aceptada hereda O_NONBLOCK: el reenvío usa E/S bloqueante.
                    I3Socket.setNonBlocking(accepted, false)
                    var one: Int32 = 1
                    _ = Darwin.setsockopt(accepted, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
                    if let self { self.deliver(accepted) } else { _ = Darwin.close(accepted) }
                    continue
                }
                let code = errno
                if code == EINTR || code == ECONNABORTED { continue }
                if code != EAGAIN && code != EWOULDBLOCK { self?.reportLate("accept: \(I3Socket.errorText(code))") }
                return
            }
        }
        source.setCancelHandler {
            _ = Darwin.close(fd)
            onClosed()
        }
        source.resume()
    }

    func setRoute(_ handler: @escaping (Int32) -> Void) {
        lock.lock(); route = handler; lock.unlock()
    }

    func setLateErrorHandler(_ handler: @escaping (String) -> Void) {
        lock.lock(); lateError = handler; lock.unlock()
    }

    private func deliver(_ fd: Int32) {
        lock.lock(); let handler = route; lock.unlock()
        handler(fd)
    }

    private func reportLate(_ error: String) {
        lock.lock(); let handler = lateError; lock.unlock()
        handler?(error)
    }

    /// Cierra el puerto (una sola vez). La liberación se confirma en el manejador de cancelación.
    func cancel() {
        lock.lock(); let first = !cancelled; cancelled = true; lock.unlock()
        if first { source.cancel() }
    }
}

/// Conexión retenida sin leer ni reenviar nada (modo `.blackhole`).
final class I3HeldSocket: I3Cancellable, @unchecked Sendable {
    private let lock = NSLock()
    private var fd: Int32?
    init(_ fd: Int32) { self.fd = fd }
    func cancel() {
        lock.lock(); let current = fd; fd = nil; lock.unlock()
        if let current { _ = Darwin.shutdown(current, SHUT_RDWR); _ = Darwin.close(current) }
    }
}

/// Par de conexiones con dos hilos de copia (uno por sentido). Si un sentido termina, se cortan los
/// dos (como el reenvío anterior). Los descriptores se cierran cuando ambos hilos han terminado; un
/// corte externo solo hace `shutdown`, para no tocar nunca un descriptor ya reutilizado.
final class I3SocketPipe: I3Cancellable, @unchecked Sendable {
    private let lock = NSLock()
    private let inbound: Int32
    private var outbound: Int32 = -1
    private var cancelled = false
    private var closed = false
    private var running = 0

    init(inbound: Int32) { self.inbound = inbound }

    /// Reenvío: conecta con 127.0.0.1:`targetPort` y copia en ambos sentidos.
    func startForwarding(to targetPort: UInt16) {
        Thread.detachNewThread { [self] in
            guard let connected = I3Socket.connectLoopback(targetPort) else {
                closeAll() // destino caído: la conexión entrante se cierra, no se queda colgada
                return
            }
            lock.lock()
            outbound = connected
            let stop = cancelled
            running = stop ? 0 : 2
            lock.unlock()
            if stop { closeAll(); return }
            Thread.detachNewThread { [self] in pump(from: connected, to: inbound) }
            pump(from: inbound, to: connected)
        }
    }

    /// Eco: lo leído vuelve por la misma conexión.
    func startEcho() {
        lock.lock(); running = 1; lock.unlock()
        Thread.detachNewThread { [self] in pump(from: inbound, to: inbound) }
    }

    private func pump(from source: Int32, to destination: Int32) {
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let n = I3Socket.read(source, into: &buffer)
            if n <= 0 { break }
            let written = buffer.withUnsafeBytes { I3Socket.writeAll(destination, UnsafeRawBufferPointer(rebasing: $0[0..<n])) }
            if !written { break }
        }
        cancel()
        lock.lock(); running -= 1; let last = running <= 0; lock.unlock()
        if last { closeAll() }
    }

    func cancel() {
        lock.lock(); defer { lock.unlock() }
        cancelled = true
        guard !closed else { return }
        _ = Darwin.shutdown(inbound, SHUT_RDWR)
        if outbound >= 0 { _ = Darwin.shutdown(outbound, SHUT_RDWR) }
    }

    private func closeAll() {
        lock.lock(); defer { lock.unlock() }
        guard !closed else { return }
        closed = true
        _ = Darwin.close(inbound)
        if outbound >= 0 { _ = Darwin.close(outbound) }
    }
}
