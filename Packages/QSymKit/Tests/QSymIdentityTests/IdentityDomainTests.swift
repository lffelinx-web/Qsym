import Foundation
import Testing
@testable import QSymIdentity

struct FixedBytes: RandomByteSource {
    let value: [UInt8]
    func bytes(count: Int) throws -> [UInt8] { Array(value.prefix(count)) }
}

@Suite("QSymID")
struct QSymIDTests {
    @Test("Vectores conocidos de codificación Crockford Base32")
    func knownVectors() throws {
        #expect(try QSymIDGenerator(source: FixedBytes(value: .init(repeating: 0x00, count: 10))).next().rawValue == "0000000000000000")
        #expect(try QSymIDGenerator(source: FixedBytes(value: .init(repeating: 0xFF, count: 10))).next().rawValue == "ZZZZZZZZZZZZZZZZ")
        // 0x84 0x21 0x08 0x42 0x10 → 10000 10000 10000 10000 10000 10000 10000 10000 → "GGGGGGGG"
        let bytes: [UInt8] = [0x84, 0x21, 0x08, 0x42, 0x10, 0x84, 0x21, 0x08, 0x42, 0x10]
        #expect(try QSymIDGenerator(source: FixedBytes(value: bytes)).next().rawValue == "GGGGGGGGGGGGGGGG")
    }

    @Test("Formato legible y análisis tolerante")
    func formatting() throws {
        let id = try #require(QSymID("abcd-efgh-jkmn-pqrs"))
        #expect(id.rawValue == "ABCDEFGHJKMNPQRS")
        #expect(id.formatted == "ABCD-EFGH-JKMN-PQRS")
        #expect(QSymID(id.formatted) == id)
    }

    @Test("Rechaza longitudes y caracteres fuera del alfabeto",
          arguments: ["", "ABC", "ABCDEFGHJKMNPQRST", "ABCDEFGHJKMNPQRI", "ABCDEFGHJKMNPQRL", "ABCDEFGHJKMNPQRO", "ABCDEFGHJKMNPQRU", "ABCDEFGHJKMNPQR!"])
    func rejects(_ input: String) {
        #expect(QSymID(input) == nil)
    }

    @Test("El CSPRNG del sistema genera IDs válidos y distintos")
    func systemRandom() throws {
        let generator = QSymIDGenerator()
        var seen = Set<QSymID>()
        for _ in 0..<2_000 {
            let id = try generator.next()
            #expect(id.rawValue.count == 16)
            #expect(QSymID(id.rawValue) == id)
            seen.insert(id)
        }
        #expect(seen.count == 2_000)
    }
}

@Suite("Username")
struct UsernameTests {
    @Test("Normaliza: recorta, quita @ y pasa a minúsculas")
    func normalizes() throws {
        #expect(try Username("  @Ada_Love  ").rawValue == "ada_love")
        #expect(try Username("ＡＤＡ").rawValue == "ada") // NFKC: letras de ancho completo
        #expect(try Username("ada").handle == "@ada")
    }

    @Test("Límites de longitud")
    func lengths() throws {
        #expect(try Username("abc").rawValue == "abc")
        #expect(try Username(String(repeating: "a", count: 20)).rawValue.count == 20)
        #expect(throws: IdentityError.invalidUsername(.tooShort)) { try Username("ab") }
        #expect(throws: IdentityError.invalidUsername(.tooLong)) { try Username(String(repeating: "a", count: 21)) }
    }

    @Test("Rechazos con motivo explícito")
    func rejections() {
        #expect(throws: IdentityError.invalidUsername(.empty)) { try Username("   ") }
        #expect(throws: IdentityError.invalidUsername(.nonASCII)) { try Username("аda") } // «а» cirílica
        #expect(throws: IdentityError.invalidUsername(.nonASCII)) { try Username("josé") }
        #expect(throws: IdentityError.invalidUsername(.mustStartWithLetter)) { try Username("1ada") }
        #expect(throws: IdentityError.invalidUsername(.mustStartWithLetter)) { try Username("_ada") }
        #expect(throws: IdentityError.invalidUsername(.invalidCharacters)) { try Username("ada.love") }
        #expect(throws: IdentityError.invalidUsername(.invalidCharacters)) { try Username("ada love") }
    }

    @Test("Nombres reservados, en cualquier capitalización", arguments: ["admin", "ADMIN", "QSym", "lfaz", "Soporte"])
    func reserved(_ name: String) {
        #expect(throws: IdentityError.invalidUsername(.reserved)) { try Username(name) }
    }
}

@Suite("DisplayName")
struct DisplayNameTests {
    @Test("Colapsa espacios y admite emoji")
    func normalizes() throws {
        #expect(try DisplayName("  Ada   Lovelace \n").rawValue == "Ada Lovelace")
        #expect(try DisplayName("Ada 👩‍💻").rawValue == "Ada 👩‍💻")
    }

    @Test("Límites y caracteres prohibidos")
    func rejections() throws {
        #expect(try DisplayName(String(repeating: "x", count: 40)).rawValue.count == 40)
        #expect(throws: IdentityError.invalidDisplayName(.tooLong)) { try DisplayName(String(repeating: "x", count: 41)) }
        #expect(throws: IdentityError.invalidDisplayName(.empty)) { try DisplayName("   ") }
        #expect(throws: IdentityError.invalidDisplayName(.invalidCharacters)) { try DisplayName("Ada\u{202E}evil") }
        #expect(throws: IdentityError.invalidDisplayName(.invalidCharacters)) { try DisplayName("Ada\u{0007}") }
    }
}

@Suite("Código QR y búsqueda")
struct ContactAndLookupTests {
    private let id = QSymID("ABCDEFGHJKMNPQRS")!

    @Test("El QR solo contiene el QSym ID público")
    func payload() {
        let code = QSymContactCode(qsymID: id)
        #expect(code.payload == "qsym://id/ABCDEFGHJKMNPQRS")
        #expect(QSymContactCode(payload: code.payload) == code)
    }

    @Test("Rechaza cargas manipuladas",
          arguments: ["qsym://id/ABCDEFGHJKMNPQRS?token=x", "qsym://id/ABCDEFGHJKMNPQRS#x", "qsym://id/ABCDEFGHJKMNPQRS/extra",
                      "https://id/ABCDEFGHJKMNPQRS", "qsym://uid/ABCDEFGHJKMNPQRS", "qsym://user:pw@id/ABCDEFGHJKMNPQRS", "qsym://id/INVALID"])
    func rejectsTampered(_ payload: String) {
        #expect(QSymContactCode(payload: payload) == nil)
    }

    @Test("La búsqueda distingue QSym ID y nombre de usuario")
    func lookupParsing() throws {
        #expect(try IdentityLookup.parse("abcd-efgh-jkmn-pqrs") == .qsymID(id))
        #expect(try IdentityLookup.parse("@Ada_Love") == .username(try Username("ada_love")))
        #expect(throws: IdentityError.invalidUsername(.tooShort)) { try IdentityLookup.parse("@a") }
    }
}

/// Las reglas de Firestore y el cliente deben aplicar el mismo formato.
@Suite("Coherencia cliente ↔ reglas")
struct RulesConsistencyTests {
    private func rules() throws -> String {
        // El simulador comparte el sistema de archivos del Mac: se lee el archivo del repositorio.
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() } // …/Packages/QSymKit/Tests/QSymIdentityTests/x.swift → raíz
        return try String(contentsOf: url.appendingPathComponent("firebase/firestore.rules"), encoding: .utf8)
    }

    @Test("Mismo patrón de nombre de usuario y de QSym ID")
    func patterns() throws {
        let text = try rules()
        #expect(text.contains("'\(Username.pattern)'"))
        #expect(text.contains("'^[0-9A-HJKMNP-TV-Z]{16}$'"))
    }

    @Test("Misma lista de nombres reservados")
    func reserved() throws {
        let text = try rules()
        let start = try #require(text.range(of: "function reservedUsernames() {"))
        let block = text[start.upperBound...].prefix { $0 != "]" }
        let names = Set(block.split(separator: "'").enumerated().filter { $0.offset % 2 == 1 }.map { String($0.element) })
        #expect(names == Username.reserved)
    }
}
