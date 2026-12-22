import Foundation
import Synchronization
import Testing

// I-20 · Instrumentación pasiva y mecanismo experimental de concurrencia (K3-011, Pista A).
// Solo código de pruebas: no cambia QSymKit ni la app.
//
// Inactivo por defecto:
// - sin `QSYM_I20_TRACE=1` no escribe nada y las medidas llaman directamente al cuerpo;
// - sin `QSYM_I20_SUITE_CONCURRENCY` no limita nada (C12, el comportamiento actual);
// - si ninguna de las dos variables está definida, el rasgo `.i20` no aporta ámbito
//   (`scopeProvider` devuelve `nil`) y Swift Testing ejecuta las pruebas exactamente igual.
//
// Privacidad desde la generación (condición 7): las etiquetas son `StaticString` fijas del código;
// los nombres de prueba y las clases de error pasan por `I20.clean` (ASCII restringido, longitud
// acotada). Nunca se emiten UID, tokens, cabeceras, nombres de usuario, QSym ID ni `userInfo`.
//
// Formato: una línea por evento, `I20J {json}`, en la salida estándar del proceso de pruebas
// (la recoge el registro de xcodebuild; `scripts/ci/i20/i20_report.py` la extrae).

enum I20 {
    static let environment = ProcessInfo.processInfo.environment
    static let traceEnabled = environment["QSYM_I20_TRACE"] == "1"

    /// M2: número máximo de suites de integración en curso. `nil` = sin límite (C12).
    static let suiteLimit: Int? = {
        guard let raw = environment["QSYM_I20_SUITE_CONCURRENCY"], let value = Int(raw), (1...64).contains(value) else { return nil }
        return value
    }()

    static let semaphore: I20Semaphore? = suiteLimit.map { I20Semaphore(permits: $0) }
    static let gauge = I20Gauge()
    static let clock = ContinuousClock()
    static let origin = clock.now
    private static let sequence = Mutex(0)
    private static let heartbeatStarted = Mutex(false)

    // MARK: Valores permitidos

    /// Únicos valores que se pueden emitir. No existe un caso de texto libre.
    enum Value: Sendable {
        case fixed(StaticString)
        case name(String)
        case tag(String)
        case int(Int)
        case bool(Bool)

        var json: Any {
            switch self {
            case .fixed(let text): "\(text)"
            case .name(let text), .tag(let text): I20.clean(text)
            case .int(let value): value
            case .bool(let value): value
            }
        }
    }

    /// ASCII restringido y longitud acotada: nada fuera de `[A-Za-z0-9 ._:#()/-]`.
    static func clean(_ text: String) -> String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 ._:#()/-")
        return String(text.filter { allowed.contains($0) }.prefix(120))
    }

    static func ms(_ duration: Duration) -> Int {
        let parts = duration.components
        return Int(parts.seconds) * 1000 + Int(parts.attoseconds / 1_000_000_000_000_000)
    }

    /// Clase del error sin datos: dominio y código (Firebase, Foundation) o tipo y caso (Swift).
    static func tag(_ error: any Error) -> String {
        if error is CancellationError { return "CancellationError" }
        let ns = error as NSError
        let domain = ns.domain
        if domain.hasPrefix("FIR") || domain.hasPrefix("NS") || domain.hasSuffix("ErrorDomain") {
            return clean("\(domain)#\(ns.code)")
        }
        let caseName = String(String(describing: error).prefix { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") })
        return clean(caseName.isEmpty ? domain : "\(domain).\(caseName)")
    }

    /// Cancelación efectiva: solo errores que significan «cancelada», no cualquier fallo ni un plazo.
    /// `CancellationError` (Swift), `NSURLErrorCancelled` y `FirestoreErrorCode.cancelled` (1).
    static func isCancellation(_ error: any Error) -> Bool {
        if error is CancellationError { return true }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return true }
        return ns.domain == "FIRFirestoreErrorDomain" && ns.code == 1
    }

    // MARK: Emisión

    static func emit(_ kind: StaticString, _ fields: KeyValuePairs<StaticString, Value>) {
        emit(kind, Array(fields.map { ($0.key, $0.value) }))
    }

    static func emit(_ kind: StaticString, _ fields: [(StaticString, Value)]) {
        guard traceEnabled else { return }
        var object: [String: Any] = [:]
        for (key, value) in fields { object["\(key)"] = value.json }
        object["kind"] = "\(kind)"
        object["t_ms"] = ms(clock.now - origin)
        object["seq"] = sequence.withLock { value -> Int in value += 1; return value }
        if object["test"] == nil, let test = Test.current { object["test"] = clean(test.name) }
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let line = String(data: data, encoding: .utf8) else { return }
        // Una sola escritura, con salto inicial: `print` usa un búfer que puede partir líneas entre la salida
        // del sistema (visto en CM-004) y perder un solo evento anula la medición de la repetición.
        FileHandle.standardOutput.write(Data("\nI20J \(line)\n".utf8))
    }

    // MARK: Medidas pasivas (mismo valor y mismo error que el cuerpo)

    /// Mide `body` sin alterarlo: devuelve su valor y vuelve a lanzar exactamente su error.
    /// La etiqueta describe lo que se mide; p. ej. `createIdentity.total` es la duración AGREGADA
    /// (sesión anónima, transacción y relectura), no una medida de sus operaciones internas.
    static func measure<T>(_ label: StaticString, isolation: isolated (any Actor)? = #isolation,
                           _ body: () async throws -> T) async rethrows -> T {
        guard traceEnabled else { return try await body() }
        let start = clock.now
        do {
            let value = try await body()
            record(label, since: start, error: nil)
            return value
        } catch {
            record(label, since: start, error: error)
            throw error
        }
    }

    static func measureSync<T>(_ label: StaticString, _ body: () throws -> T) rethrows -> T {
        guard traceEnabled else { return try body() }
        let start = clock.now
        do {
            let value = try body()
            record(label, since: start, error: nil)
            return value
        } catch {
            record(label, since: start, error: error)
            throw error
        }
    }

    private static func record(_ label: StaticString, since start: ContinuousClock.Instant, error: (any Error)?) {
        let snapshot = gauge.snapshot
        emit("measure", [
            ("label", .fixed(label)),
            ("ms", .int(ms(clock.now - start))),
            ("outcome", .fixed(error == nil ? "ok" : "error")),
            ("error", .tag(error.map(tag) ?? "")),
            ("cases_in_flight", .int(snapshot.cases)),
            ("suites_in_flight", .int(snapshot.suites)),
        ])
    }

    // MARK: Saturación del pool cooperativo

    /// Latido cada 250 ms; cada 5 s emite el retraso de planificación (p50, p99, máximo).
    static func startHeartbeatIfNeeded() {
        guard traceEnabled else { return }
        let first = heartbeatStarted.withLock { started -> Bool in
            if started { return false }
            started = true
            return true
        }
        guard first else { return }
        Task.detached { await heartbeatLoop() }
    }

    private static func heartbeatLoop() async {
        let period: Duration = .milliseconds(250)
        var lags: [Int] = []
        var windowStart = clock.now
        while true {
            let before = clock.now
            try? await Task.sleep(for: period)
            lags.append(max(0, ms(clock.now - before - period)))
            if clock.now - windowStart >= .seconds(5) {
                let sorted = lags.sorted()
                let p50 = sorted[sorted.count / 2]
                let p99 = sorted[min(sorted.count - 1, (sorted.count * 99) / 100)]
                emit("heartbeat", ["n": .int(sorted.count), "lag_p50_ms": .int(p50), "lag_p99_ms": .int(p99),
                                   "lag_max_ms": .int(sorted.last ?? 0)])
                lags.removeAll(keepingCapacity: true)
                windowStart = clock.now
            }
        }
    }

    // MARK: Ámbitos de suite y de caso (concurrencia efectiva)

    /// Profundidad de suites en la tarea actual: solo las suites de primer nivel ocupan un permiso del
    /// semáforo, para que una suite anidada nunca espere un permiso que retiene su propia suite madre.
    @TaskLocal static var suiteDepth = 0

    static func runSuite(_ test: Test, _ body: @Sendable () async throws -> Void) async throws {
        startHeartbeatIfNeeded()
        let depth = suiteDepth
        let gate = depth == 0 ? semaphore : nil
        let requested = clock.now
        if let gate { await gate.acquire() }
        let waited = ms(clock.now - requested)
        let entered = gauge.changeSuites(+1)
        emit("suite_start", [("suite", .name(test.name)), ("wait_ms", .int(waited)), ("suites_in_flight", .int(entered.now)),
                             ("suites_peak", .int(entered.peak)), ("limit", .int(suiteLimit ?? 0)), ("depth", .int(depth))])
        let started = clock.now
        var failure: (any Error)?
        do { try await $suiteDepth.withValue(depth + 1) { try await body() } } catch { failure = error }
        let left = gauge.changeSuites(-1)
        emit("suite_end", [("suite", .name(test.name)), ("ms", .int(ms(clock.now - started))), ("suites_in_flight", .int(left.now)),
                           ("threw", .bool(failure != nil))])
        if let gate { await gate.release() }
        if let failure { throw failure }
    }

    static func runTestCase(_ test: Test, _ body: @Sendable () async throws -> Void) async throws {
        startHeartbeatIfNeeded()
        let entered = gauge.changeCases(+1)
        emit("case_start", [("test", .name(test.name)), ("cases_in_flight", .int(entered.now)), ("cases_peak", .int(entered.peak)),
                            ("suites_in_flight", .int(gauge.snapshot.suites))])
        let started = clock.now
        var failure: (any Error)?
        do { try await body() } catch { failure = error }
        let left = gauge.changeCases(-1)
        emit("case_end", [("test", .name(test.name)), ("ms", .int(ms(clock.now - started))), ("cases_in_flight", .int(left.now)),
                          ("threw", .bool(failure != nil)), ("error", .tag(failure.map(tag) ?? ""))])
        if let failure { throw failure }
    }
}

/// Suites y casos en curso, con sus picos: la concurrencia EFECTIVA, no la configurada.
final class I20Gauge: Sendable {
    struct Snapshot: Sendable { var suites = 0, suitesPeak = 0, cases = 0, casesPeak = 0 }
    private let state = Mutex(Snapshot())

    var snapshot: Snapshot { state.withLock { $0 } }

    func changeSuites(_ delta: Int) -> (now: Int, peak: Int) {
        state.withLock { s in
            s.suites += delta
            s.suitesPeak = max(s.suitesPeak, s.suites)
            return (s.suites, s.suitesPeak)
        }
    }

    func changeCases(_ delta: Int) -> (now: Int, peak: Int) {
        state.withLock { s in
            s.cases += delta
            s.casesPeak = max(s.casesPeak, s.cases)
            return (s.cases, s.casesPeak)
        }
    }
}

/// Semáforo asíncrono FIFO: quien espera no bloquea ningún hilo del pool cooperativo.
actor I20Semaphore {
    private var available: Int
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(permits: Int) { available = permits }

    func acquire() async {
        if available > 0 {
            available -= 1
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        if waiters.isEmpty {
            available += 1
        } else {
            waiters.removeFirst().resume()
        }
    }
}

/// Rasgo `.i20`: medición pasiva de suites y casos y, solo con `QSYM_I20_SUITE_CONCURRENCY`, límite
/// de suites en curso (M2). No toca la concurrencia DENTRO de cada prueba (TaskGroups, `async let`,
/// listeners). Sin variables de entorno no aporta ningún ámbito.
///
/// También es `TestTrait`: al ser recursivo, Swift Testing lo copia a cada prueba de la suite y aborta el
/// proceso («Programmatically added an inapplicable trait») si no es aplicable a pruebas.
struct I20SuiteScope: SuiteTrait, TestTrait, TestScoping {
    var isRecursive: Bool { true }

    func scopeProvider(for test: Test, testCase: Test.Case?) -> Self? {
        guard I20.traceEnabled || I20.semaphore != nil else { return nil }
        return test.isSuite || testCase != nil ? self : nil
    }

    func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
        if test.isSuite {
            try await I20.runSuite(test, function)
        } else {
            try await I20.runTestCase(test, function)
        }
    }
}

extension Trait where Self == I20SuiteScope {
    /// I-20 (K3-011): medición pasiva y límite experimental de suites en curso. Inactivo por defecto.
    static var i20: Self { Self() }
}

// MARK: Límite externo de ejecución (sondas)

/// Entrega un único valor a una continuación instalada antes o después de que llegue.
final class I20ResumeBox<V: Sendable>: Sendable {
    private struct State {
        var continuation: CheckedContinuation<V, Never>?
        var value: V?
        var done = false
    }

    private let state = Mutex(State())

    func install(_ continuation: CheckedContinuation<V, Never>) {
        let ready: V? = state.withLock { s in
            if let value = s.value {
                s.value = nil
                return value
            }
            s.continuation = continuation
            return nil
        }
        if let ready { continuation.resume(returning: ready) }
    }

    func offer(_ value: V) {
        let waiting: CheckedContinuation<V, Never>? = state.withLock { s in
            if s.done { return nil }
            s.done = true
            if let continuation = s.continuation {
                s.continuation = nil
                return continuation
            }
            s.value = value
            return nil
        }
        waiting?.resume(returning: value)
    }
}

/// Carrera entre una operación y un límite externo. A diferencia de un `TaskGroup`, devuelve al
/// cumplirse el límite aunque la operación no atienda la cancelación (la operación sigue en una
/// tarea no estructurada; quien llama decide si la cancela y la limpia).
enum I20Race {
    /// Estado final de una operación sometida a un límite externo. Un plazo agotado (`timedOut`)
    /// nunca se confunde con una cancelación efectiva (`cancelled`).
    enum State: Sendable {
        case completed, failed, cancelled, timedOut

        var label: StaticString {
            switch self {
            case .completed: "completed"
            case .failed: "failed"
            case .cancelled: "cancelled"
            case .timedOut: "timed_out"
            }
        }
    }

    struct Outcome<T: Sendable>: Sendable {
        let state: State
        let ms: Int
        let tag: String
        let value: T?
        var finished: Bool { state != .timedOut }
        var succeeded: Bool { state == .completed && value != nil }
    }

    /// Operaciones lanzadas por `run` que aún no han terminado (tras un plazo agotado siguen vivas).
    static let outstanding = I20Counter()

    static func run<T: Sendable>(limit: Duration, _ operation: @escaping @Sendable () async throws -> T) async -> Outcome<T> {
        let start = I20.clock.now
        let box = I20ResumeBox<Result<T, any Error>?>()
        outstanding.enter()
        Task {
            defer { outstanding.leave() }
            do { box.offer(.success(try await operation())) } catch { box.offer(.failure(error)) }
        }
        let timer = Task {
            try? await Task.sleep(for: limit)
            box.offer(nil)
        }
        let result = await withCheckedContinuation { box.install($0) }
        timer.cancel()
        let elapsed = I20.ms(I20.clock.now - start)
        switch result {
        case .none: return Outcome(state: .timedOut, ms: elapsed, tag: "limit", value: nil)
        case .success(let value)?: return Outcome(state: .completed, ms: elapsed, tag: "ok", value: value)
        case .failure(let error)?:
            return Outcome(state: I20.isCancellation(error) ? .cancelled : .failed, ms: elapsed, tag: I20.tag(error), value: nil)
        }
    }

    /// Espera acotada a que terminen todas las operaciones pendientes. Devuelve las que siguen vivas:
    /// distinto de 0 significa que la limpieza NO está confirmada.
    static func drain(limit: Duration) async -> Int {
        let deadline = I20.clock.now + limit
        while outstanding.inFlight > 0 && I20.clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
        return outstanding.inFlight
    }
}

/// Contador con pico, protegido por un cerrojo (seguro en cierres de Firebase no aislados).
final class I20Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var current = 0
    private var top = 0
    private var total = 0

    func enter() { lock.lock(); current += 1; total += 1; top = max(top, current); lock.unlock() }
    func leave() { lock.lock(); current -= 1; lock.unlock() }
    func increment() { lock.lock(); total += 1; lock.unlock() }
    var peak: Int { lock.lock(); defer { lock.unlock() }; return top }
    var inFlight: Int { lock.lock(); defer { lock.unlock() }; return current }
    var count: Int { lock.lock(); defer { lock.unlock() }; return total }
}
