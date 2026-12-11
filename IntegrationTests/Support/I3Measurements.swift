import Foundation

/// Medidas para los experimentos de I-3 (R3X) e I-2. Solo código de pruebas.

/// Cuenta elementos «en curso» (listeners arrancados y sin resolver, o tareas en ejecución):
/// valor actual, pico y media ponderada en el tiempo entre el primer inicio y el último cambio.
final class I3PendingGauge: @unchecked Sendable {
    final class Token: @unchecked Sendable {
        private let lock = NSLock()
        private var begun = false
        private var ended = false
        private let gauge: I3PendingGauge
        init(_ gauge: I3PendingGauge) { self.gauge = gauge }
        /// Cuenta desde ahora; no hace nada si ya terminó (p. ej. plazo agotado antes de arrancar).
        func begin() {
            lock.lock(); let go = !begun && !ended; begun = true; lock.unlock()
            if go { gauge.change(+1) }
        }
        /// Deja de contar (una sola vez); si nunca empezó, solo marca el final.
        func end() {
            lock.lock(); let go = begun && !ended; ended = true; lock.unlock()
            if go { gauge.change(-1) }
        }
    }

    private let lock = NSLock()
    private let clock = ContinuousClock()
    private var current = 0
    private var peak = 0
    private var areaMs: Double = 0
    private var first: ContinuousClock.Instant?
    private var last: ContinuousClock.Instant?

    func token() -> Token { Token(self) }

    fileprivate func change(_ delta: Int) {
        lock.lock(); defer { lock.unlock() }
        let now = clock.now
        if let last { areaMs += Double(current) * i3MillisecondsDouble(now - last) }
        if first == nil { first = now }
        last = now
        current += delta
        peak = max(peak, current)
    }

    var peakValue: Int { lock.lock(); defer { lock.unlock() }; return peak }
    var currentValue: Int { lock.lock(); defer { lock.unlock() }; return current }
    /// Media ponderada en el tiempo (elementos en curso de media durante la fase medida).
    var mean: Double {
        lock.lock(); defer { lock.unlock() }
        guard let first, let last else { return 0 }
        let span = i3MillisecondsDouble(last - first)
        return span > 0 ? areaMs / span : Double(current)
    }
}

func i3MillisecondsDouble(_ d: Duration) -> Double {
    Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
}

/// Tiempo de CPU (usuario + sistema) consumido por este proceso, en ms.
func i3ProcessCPUms() -> Int {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    let seconds = Int(usage.ru_utime.tv_sec) + Int(usage.ru_stime.tv_sec)
    let micros = Int(usage.ru_utime.tv_usec) + Int(usage.ru_stime.tv_usec)
    return seconds * 1000 + micros / 1000
}

/// Carga media del sistema a 1 minuto (el simulador comparte el núcleo del equipo).
func i3LoadAverage1m() -> Double {
    var loads = [Double](repeating: -1, count: 3)
    return getloadavg(&loads, 3) > 0 ? loads[0] : -1
}

/// Traza con marcas de tiempo para I-2 (líneas «EVIDENCIA I-2 t=… ms · …»).
final class I2Trace: @unchecked Sendable {
    private let clock = ContinuousClock()
    private let start: ContinuousClock.Instant
    init() { start = clock.now }
    var ms: Int { i3Milliseconds(clock.now - start) }
    func event(_ text: String) { print("EVIDENCIA I-2 t=\(ms) ms · \(text)") }
}
