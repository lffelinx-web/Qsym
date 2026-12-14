import Foundation
import Synchronization
import Testing
@testable import QSymMessaging

/// ULID de 128 bits (SPEC-001-C §2, §10 «ULID» y §15 P1).
@Suite("C2 · MessageID (ULID)")
struct MessageIDTests {
    static var serverRule: Regex<AnyRegexOutput> { try! Regex("^[0-7][0-9A-HJKMNP-TV-Z]{25}$") }

    @Test("Extremos: 000…0 y 7ZZ…Z válidos; 800…0 rechazado por el cliente y por la regla")
    func bounds() {
        let min = MessageID("00000000000000000000000000")
        let max = MessageID("7ZZZZZZZZZZZZZZZZZZZZZZZZZ")
        #expect(min?.high == 0 && min?.low == 0)
        #expect(max?.high == .max && max?.low == .max)
        #expect(MessageID("80000000000000000000000000") == nil)
        #expect("80000000000000000000000000".wholeMatch(of: Self.serverRule) == nil)
        #expect("7ZZZZZZZZZZZZZZZZZZZZZZZZZ".wholeMatch(of: Self.serverRule) != nil)
    }

    @Test("Rechaza minúsculas, I, L, O, U, longitudes de 25 y 27 y caracteres ajenos", arguments: [
        "01jf0000000000000000000001", "01JF000000000000000000000I", "01JF000000000000000000000L",
        "01JF000000000000000000000O", "01JF000000000000000000000U", "01JF000000000000000000001",
        "01JF00000000000000000000001", "01JF00000000000000000000-1", "01JF00000000000000000000 1",
        "01JF0000000000000000000\u{0}01", "01JF00000000000000000000É1", "",
    ])
    func rejects(_ raw: String) {
        #expect(MessageID(raw) == nil)
        #expect(raw.wholeMatch(of: Self.serverRule) == nil, "El cliente y la regla coinciden")
    }

    @Test("Codificar y decodificar es la identidad en 10⁶ valores aleatorios")
    func roundTrip() {
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<1_000_000 {
            let high = UInt64.random(in: 0...UInt64.max, using: &rng), low = UInt64.random(in: 0...UInt64.max, using: &rng)
            let id = MessageID(high: high, low: low)
            guard let decoded = MessageID(id.rawValue), decoded.high == high, decoded.low == low,
                  id.rawValue.utf8.count == 26, id.rawValue.utf8.first! <= UInt8(ascii: "7")
            else {
                Issue.record("Falla con \(high), \(low) → \(id.rawValue)")
                return
            }
        }
    }

    @Test("Generados: alfabeto, longitud, mayúsculas, regla del servidor y tiempo")
    func generated() {
        let before = UInt64(Date().timeIntervalSince1970 * 1000)
        let id = ULIDGenerator().next()
        let after = UInt64(Date().timeIntervalSince1970 * 1000)
        #expect(id.rawValue.wholeMatch(of: Self.serverRule) != nil)
        #expect(id.rawValue == id.rawValue.uppercased())
        #expect((before...after).contains(id.milliseconds))
        #expect(MessageID(id.rawValue) == id)
    }

    @Test("Monotonía: 10 000 generados en el mismo milisegundo → ordenados y únicos")
    func monotonicSameMillisecond() {
        let generator = ULIDGenerator(clock: { 1_765_152_000_000 })
        let ids = (0..<10_000).map { _ in generator.next() }
        #expect(Set(ids).count == 10_000)
        #expect(ids == ids.sorted())
        let raw = ids.map(\.rawValue)
        let byteOrder = raw.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        #expect(raw == byteOrder, "El orden por bytes coincide")
        let sameMillisecond = ids.allSatisfy { $0.milliseconds == 1_765_152_000_000 }
        #expect(sameMillisecond)
    }

    @Test("Un reloj que retrocede no rompe la monotonía")
    func clockGoesBack() {
        let times = Locked<[UInt64]>([2_000, 1_000, 1_500, 2_001])
        let generator = ULIDGenerator(clock: { times.withLock { $0.count > 1 ? $0.removeFirst() : $0[0] } })
        let ids = (0..<4).map { _ in generator.next() }
        #expect(ids == ids.sorted() && Set(ids).count == 4)
    }

    @Test("Desbordamiento de los 80 bits aleatorios: espera al milisegundo siguiente, sin repetir")
    func overflowWaitsForNextMillisecond() {
        let now = Locked<UInt64>(5_000)
        let waits = Locked(0)
        let generator = ULIDGenerator(
            clock: { now.withLock { $0 } },
            random: { ULIDRandom(high: .max, low: .max - 1) },
            waitForNextMillisecond: {
                let count = waits.withLock { $0 += 1; return $0 }
                if count == 3 { now.withLock { $0 += 1 } } // el reloj avanza tras tres esperas
            }
        )
        let first = generator.next()   // aleatorio = máximo − 1
        let second = generator.next()  // incrementado al máximo
        let third = generator.next()   // desbordaría: espera al milisegundo 5 001
        #expect(first.milliseconds == 5_000 && second.milliseconds == 5_000)
        #expect(second.random == .max)
        #expect(third.milliseconds == 5_001)
        #expect(waits.withLock { $0 } == 3)
        #expect([first, second, third] == [first, second, third].sorted())
        #expect(Set([first, second, third]).count == 3)
    }

    @Test("10⁶ generados sin colisiones y en orden")
    func noCollisions() {
        let generator = ULIDGenerator()
        var seen = Set<MessageID>(minimumCapacity: 1_000_000)
        var previous: MessageID?
        var ordered = true
        for _ in 0..<1_000_000 {
            let id = generator.next()
            seen.insert(id)
            if let previous, !(previous < id) { ordered = false }
            previous = id
        }
        #expect(seen.count == 1_000_000)
        #expect(ordered)
    }

    @Test("Codable valida al decodificar")
    func codable() throws {
        let id = try #require(MessageID("01JF0000000000000000000001"))
        let data = try JSONEncoder().encode([id])
        #expect(try JSONDecoder().decode([MessageID].self, from: data) == [id])
        #expect(throws: DecodingError.self) { try JSONDecoder().decode([MessageID].self, from: Data(#"["01jf0000000000000000000001"]"#.utf8)) }
    }
}

/// `Mutex` no se puede capturar en cierres que escapan (no es copiable): se envuelve en una clase.
final class Locked<Value: Sendable>: Sendable {
    private let mutex: Mutex<Value>
    init(_ value: Value) { mutex = Mutex(value) }
    func withLock<R: Sendable>(_ body: (inout Value) -> R) -> R { mutex.withLock { body(&$0) } }
}
