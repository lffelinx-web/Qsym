import Foundation
import Testing
@testable import QSymMessaging

/// Límites Unicode y UTF-8 de `MessageBody` (SPEC-001-C §5.3, §10 «Límites Unicode» y §15 P4).
@Suite("C2 · MessageBody (Unicode y UTF-8)")
struct MessageBodyTests {
    @Test("1 byte es válido")
    func oneByte() throws {
        #expect(try MessageBody("a").utf8Count == 1)
    }

    @Test("Exactamente 16 384 bytes válido; 16 385 rechazado")
    func byteLimit() throws {
        // 4 096 grafemas de 4 bytes (𝔸, U+1D538) = 16 384 bytes exactos.
        let exact = String(repeating: "\u{1D538}", count: 4_096)
        #expect(exact.utf8.count == 16_384)
        #expect(try MessageBody(exact).utf8Count == 16_384)
        // 16 385 bytes en exactamente 4 096 grafemas: lo rechaza el límite de bytes, no el de grafemas.
        let overByOne = String(repeating: "\u{1D538}", count: 4_095) + "a\u{301}\u{301}"
        #expect(overByOne.utf8.count == 16_385 && overByOne.count == 4_096)
        #expect(throws: MessagingError.invalidMessage) { try MessageBody(overByOne) }
        #expect(!MessageBody.isStorable(overByOne))
    }

    @Test("4 096 grafemas válidos; 4 097 rechazados")
    func graphemeLimit() throws {
        #expect(try MessageBody(String(repeating: "a", count: 4_096)).text.count == 4_096)
        #expect(throws: MessagingError.invalidMessage) { try MessageBody(String(repeating: "a", count: 4_097)) }
    }

    @Test("Emoji ZWJ y banderas cuentan como un grafema cada uno")
    func emojiGraphemes() throws {
        let family = "👨‍👩‍👧‍👦" // 7 escalares, 25 bytes
        let flag = "🇪🇸"      // 2 escalares, 8 bytes
        #expect(family.count == 1 && flag.count == 1)
        let mixed = String(repeating: family + flag, count: 400) // 800 grafemas, 13 200 bytes
        let body = try MessageBody(mixed)
        #expect(body.text.count == 800)
        #expect(body.utf8Bytes == Array(mixed.utf8))
        // 4 096 banderas = 4 096 grafemas pero 32 768 bytes → rechazado por bytes.
        #expect(throws: MessagingError.invalidMessage) { try MessageBody(String(repeating: flag, count: 4_096)) }
    }

    @Test("Marcas combinantes, NFC y NFD se conservan byte a byte y no son iguales entre sí")
    func normalizationPreserved() throws {
        let nfc = "Caf\u{E9} se\u{F1}or", nfd = "Cafe\u{301} sen\u{303}or"
        #expect(nfc == nfd, "Para String son canónicamente equivalentes")
        let a = try MessageBody(nfc), b = try MessageBody(nfd)
        #expect(a.utf8Bytes == Array(nfc.utf8))
        #expect(b.utf8Bytes == Array(nfd.utf8))
        #expect(a != b, "MessageBody compara bytes (§15 P4)")
        #expect(Set([a, b]).count == 2)
        let stacked = "Z\u{335}\u{30C}\u{351}a\u{300}\u{301}\u{302}"
        #expect(try MessageBody(stacked).utf8Bytes == Array(stacked.utf8))
    }

    @Test("RTL con controles bidireccionales se conserva")
    func rtl() throws {
        let text = "\u{2067}مرحبا بالعالم\u{2069} hola \u{200F}שלום\u{200E}"
        #expect(try MessageBody(text).utf8Bytes == Array(text.utf8))
    }

    @Test("Recorta los extremos y conserva el interior, saltos de línea incluidos")
    func trimming() throws {
        #expect(try MessageBody("  \n Hola\n\n  mundo \t\n").text == "Hola\n\n  mundo")
    }

    @Test("Vacío, solo espacios o solo invisibles → rechazo en el cliente", arguments: [
        "", " ", "\n\t  \r\n", "\u{3000}\u{00A0}", "\u{200B}\u{200D}", "\u{200E}\u{2067}\u{2069}", "\u{FEFF}",
    ])
    func rejectsInvisible(_ text: String) {
        #expect(throws: MessagingError.invalidMessage) { try MessageBody(text) }
    }

    @Test("U+0000 → rechazo en el cliente (y en la regla del servidor)")
    func nul() {
        #expect(throws: MessagingError.invalidMessage) { try MessageBody("Hola\u{0}mundo") }
        #expect(!MessageBody.isStorable("a\u{0}"))
        #expect(MessageBody(stored: "a\u{0}") == nil)
    }

    @Test("Texto del servidor: se acepta tal cual, sin recortar, si cumple la regla")
    func stored() {
        #expect(MessageBody(stored: "  hola  ")?.text == "  hola  ")
        #expect(MessageBody(stored: "") == nil)
        #expect(MessageBody(stored: String(repeating: "a", count: 16_385)) == nil)
    }

    @Test("Codable conserva los bytes")
    func codable() throws {
        let body = try MessageBody("Cafe\u{301} 👨‍👩‍👧‍👦")
        let decoded = try JSONDecoder().decode([MessageBody].self, from: JSONEncoder().encode([body]))
        #expect(decoded.first?.utf8Bytes == body.utf8Bytes)
    }
}
