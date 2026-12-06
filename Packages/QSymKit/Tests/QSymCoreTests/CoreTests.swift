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
        #expect(MessageID("m1").description == "m1")
    }

    @Test("Message se codifica y decodifica sin pérdida")
    func messageRoundTrip() throws {
        let message = Message(
            id: MessageID("m1"),
            conversationID: ConversationID("c1"),
            senderID: UserID("u1"),
            body: "Hola",
            sentAt: Date(timeIntervalSince1970: 1_700_000_000),
            status: .sent
        )
        let data = try JSONEncoder().encode(message)
        let decoded = try JSONDecoder().decode(Message.self, from: data)
        #expect(decoded == message)
    }

    @Test("Los estados de entrega son estables")
    func deliveryStatuses() {
        #expect(DeliveryStatus.allCases.map(\.rawValue) == ["pending", "sent", "delivered", "read", "failed"])
    }
}
