import Foundation
import Security
import Synchronization

/// Identificador de un mensaje: **ULID** de 128 bits (SPEC-001-C §2 y §15 P1).
///
/// - 26 caracteres Crockford Base32 en mayúsculas: 48 bits de milisegundos + 80 bits aleatorios.
/// - 26 × 5 = 130 bits, así que el primer carácter va de `0` a `7`; cualquier otro desbordaría.
/// - La regla del servidor es la misma: `^[0-7][0-9A-HJKMNP-TV-Z]{25}$`.
/// - El orden de las cadenas por bytes coincide con el orden numérico.
public struct MessageID: Hashable, Comparable, Sendable, Codable, CustomStringConvertible {
    public static let alphabet: [UInt8] = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ".utf8)
    public static let length = 26

    /// Valor de cada byte ASCII en el alfabeto, o `nil` si no pertenece (minúsculas incluidas).
    private static let decodeTable: [UInt8?] = {
        var table = [UInt8?](repeating: nil, count: 256)
        for (value, ascii) in alphabet.enumerated() { table[Int(ascii)] = UInt8(value) }
        return table
    }()

    public let rawValue: String
    /// Los 128 bits: `high` contiene el tiempo (48 bits) y los 16 bits altos de la parte aleatoria.
    public let high: UInt64
    public let low: UInt64

    /// Valida la forma canónica exacta. Rechaza longitud ≠ 26, minúsculas, `I`, `L`, `O`, `U`,
    /// cualquier carácter fuera del alfabeto y un primer carácter mayor que `7`.
    public init?(_ raw: String) {
        let bytes = Array(raw.utf8)
        guard bytes.count == Self.length else { return nil }
        var high: UInt64 = 0, low: UInt64 = 0
        for (index, byte) in bytes.enumerated() {
            guard let value = Self.decodeTable[Int(byte)] else { return nil }
            if index == 0, value > 7 { return nil }
            high = (high << 5) | (low >> 59)
            low = (low << 5) | UInt64(value)
        }
        self.rawValue = raw
        self.high = high
        self.low = low
    }

    /// Codifica 128 bits en la forma canónica.
    public init(high: UInt64, low: UInt64) {
        var output = [UInt8](repeating: 0, count: Self.length)
        for index in 0..<Self.length {
            let shift = 125 - 5 * index
            let value: UInt64
            if shift >= 64 {
                value = high >> UInt64(shift - 64)
            } else if shift + 5 <= 64 {
                value = low >> UInt64(shift)
            } else {
                value = (low >> UInt64(shift)) | (high << UInt64(64 - shift))
            }
            output[index] = Self.alphabet[Int(value & 0x1F)]
        }
        self.rawValue = String(decoding: output, as: UTF8.self)
        self.high = high
        self.low = low
    }

    /// ULID a partir de sus dos partes. `milliseconds` usa solo 48 bits y `random` solo 80.
    public init(milliseconds: UInt64, random: ULIDRandom) {
        self.init(high: (milliseconds & 0xFFFF_FFFF_FFFF) << 16 | UInt64(random.high), low: random.low)
    }

    /// Milisegundos desde 1970 codificados en el ID.
    public var milliseconds: UInt64 { high >> 16 }
    /// Parte aleatoria de 80 bits.
    public var random: ULIDRandom { ULIDRandom(high: UInt16(truncatingIfNeeded: high), low: low) }

    public var description: String { rawValue }

    public static func < (l: MessageID, r: MessageID) -> Bool { (l.high, l.low) < (r.high, r.low) }

    public static func == (l: MessageID, r: MessageID) -> Bool { l.high == r.high && l.low == r.low }
    public func hash(into hasher: inout Hasher) { hasher.combine(high); hasher.combine(low) }

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let id = MessageID(raw) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "MessageID no válido"))
        }
        self = id
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// Parte aleatoria de 80 bits de un ULID.
public struct ULIDRandom: Hashable, Sendable {
    public static let max = ULIDRandom(high: .max, low: .max)

    public let high: UInt16
    public let low: UInt64

    public init(high: UInt16, low: UInt64) {
        self.high = high
        self.low = low
    }

    /// Siguiente valor, o `nil` si se desborda (los 80 bits a uno).
    public func incremented() -> ULIDRandom? {
        if low != .max { return ULIDRandom(high: high, low: low + 1) }
        if high != .max { return ULIDRandom(high: high + 1, low: 0) }
        return nil
    }
}

/// Generador **monótono** de ULID (§2 y §15 P1).
///
/// - Dentro del mismo milisegundo (o si el reloj retrocede), la parte aleatoria se incrementa.
/// - Si se desborda, **espera al milisegundo siguiente**: nunca vuelve a empezar ni repite un ID.
/// - El reloj y la fuente aleatoria son inyectables para las pruebas.
public final class ULIDGenerator: Sendable {
    public typealias Clock = @Sendable () -> UInt64
    public typealias RandomSource = @Sendable () -> ULIDRandom

    public static let shared = ULIDGenerator()

    private struct State {
        var lastMilliseconds: UInt64 = 0
        var lastRandom: ULIDRandom?
    }

    private let state = Mutex(State())
    private let clock: Clock
    private let random: RandomSource
    private let waitForNextMillisecond: @Sendable () -> Void

    public init(
        clock: @escaping Clock = ULIDGenerator.systemClock,
        random: @escaping RandomSource = ULIDGenerator.secureRandom,
        waitForNextMillisecond: @escaping @Sendable () -> Void = { usleep(100) }
    ) {
        self.clock = clock
        self.random = random
        self.waitForNextMillisecond = waitForNextMillisecond
    }

    public func next() -> MessageID {
        state.withLock { s in
            var now = clock()
            if let last = s.lastRandom, now <= s.lastMilliseconds {
                if let incremented = last.incremented() {
                    s.lastRandom = incremented
                    return MessageID(milliseconds: s.lastMilliseconds, random: incremented)
                }
                // Desbordamiento de los 80 bits dentro del mismo milisegundo: se espera al siguiente.
                while now <= s.lastMilliseconds {
                    waitForNextMillisecond()
                    now = clock()
                }
            }
            let fresh = random()
            s.lastMilliseconds = now
            s.lastRandom = fresh
            return MessageID(milliseconds: now, random: fresh)
        }
    }

    public static let systemClock: Clock = { UInt64(max(0, Date().timeIntervalSince1970 * 1000)) }

    /// 80 bits de `SecRandomCopyBytes`.
    public static let secureRandom: RandomSource = {
        var bytes = [UInt8](repeating: 0, count: 10)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess, "SecRandomCopyBytes falló")
        let high = UInt16(bytes[0]) << 8 | UInt16(bytes[1])
        let low = bytes[2...].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        return ULIDRandom(high: high, low: low)
    }
}
