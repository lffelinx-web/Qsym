import Testing
import QSymCore
@testable import QSymMessaging

@Suite("MessageDraft")
struct MessageDraftTests {
    @Test("Recorta espacios y saltos de línea")
    func trims() throws {
        #expect(try MessageDraft(body: "  Hola \n").body == "Hola")
    }

    @Test("Rechaza textos vacíos o solo con espacios", arguments: ["", "   ", "\n\t "])
    func rejectsEmpty(_ input: String) {
        #expect(throws: QSymError.self) { try MessageDraft(body: input) }
    }

    @Test("Acepta exactamente el máximo y rechaza uno más")
    func maximumLength() throws {
        let max = MessageDraft.maximumLength
        #expect(try MessageDraft(body: String(repeating: "a", count: max)).body.count == max)
        #expect(throws: QSymError.self) {
            try MessageDraft(body: String(repeating: "a", count: max + 1))
        }
    }
}
