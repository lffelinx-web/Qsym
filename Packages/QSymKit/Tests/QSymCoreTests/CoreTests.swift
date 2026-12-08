import Foundation
import Testing
@testable import QSymCore

@Suite("Core")
struct CoreTests {
    @Test("La marca expone el lema oficial")
    func brand() {
        #expect(QSymBrand.name == "QSym")
        #expect(QSymBrand.fullName == "Quantum Symmetry")
        #expect(QSymBrand.motto == "Connected by Design")
    }

    @Test("Los identificadores comparan por valor")
    func identifiers() {
        #expect(UserID("a") == UserID(rawValue: "a"))
        #expect(UserID("a") != UserID("b"))
        #expect(ConversationID("c1").description == "c1")
    }

    @Test("UserProfile se codifica y decodifica sin pérdida")
    func profileRoundTrip() throws {
        let profile = UserProfile(id: UserID("u1"), displayName: "Ada")
        let decoded = try JSONDecoder().decode(UserProfile.self, from: JSONEncoder().encode(profile))
        #expect(decoded == profile)
    }
}
