import Foundation
import Testing
import QSymCore
import QSymIdentity
@testable import QSymMessaging

/// Orden determinista y transiciones de estado (SPEC-001-C §2, §6.5 y §10 «Orden determinista»).
@Suite("C2 · Línea de tiempo y estados")
struct MessageTimelineTests {
    let me = QSymID("AAAAAAAAAAAAAAAA")!
    let other = QSymID("BBBBBBBBBBBBBBBB")!
    let cid = ConversationID("dm1_AAAAAAAAAAAAAAAA_BBBBBBBBBBBBBBBB")

    func server(_ id: MessageID, _ seconds: Int64, nanos: Int32 = 0, from sender: QSymID? = nil) -> ServerMessage {
        ServerMessage(id: id, conversationID: cid, senderID: sender ?? other, body: "m\(seconds)", serverCreatedAt: ServerTimestamp(seconds: seconds, nanos: nanos))
    }

    @Test("El mismo conjunto en 100 órdenes de llegada distintos → la misma línea de tiempo")
    func deterministic() {
        let generator = ULIDGenerator()
        // 40 mensajes, con empates de hora resueltos por ID.
        let messages = (0..<40).map { i in server(generator.next(), Int64(100 + i / 3), from: i.isMultiple(of: 2) ? me : other) }
        let pending = (0..<5).map { i in
            MessageTimeline.Outgoing(
                message: OutgoingMessage(id: generator.next(), conversationID: cid, senderID: me, body: try! MessageBody("p\(i)"), clientCreatedAt: Date(timeIntervalSince1970: Double(i))),
                state: .pending
            )
        }
        let reference = MessageTimeline.items(confirmed: messages, outgoing: pending, me: me)
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<100 {
            let shuffled = MessageTimeline.items(confirmed: messages.shuffled(using: &rng), outgoing: pending.shuffled(using: &rng), me: me)
            #expect(shuffled == reference)
        }
        let expected = messages.sorted { $0.cursor < $1.cursor }.map(\.id) + pending.map(\.message.id)
        #expect(reference.map(\.id) == expected, "Confirmados por (hora, ID) y los pendientes al final")
    }

    @Test("Empates de createdAt resueltos por ID, igual que orderBy(createdAt, __name__)")
    func ties() throws {
        let low = try #require(MessageID("01JF0000000000000000000001")), high = try #require(MessageID("01JF0000000000000000000002"))
        let items = MessageTimeline.items(confirmed: [server(high, 5), server(low, 5)], outgoing: [], me: me)
        #expect(items.map(\.id) == [low, high])
    }

    @Test("Duplicados del mismo ID (página + en vivo) aparecen una sola vez")
    func dedupe() {
        let id = ULIDGenerator().next()
        let items = MessageTimeline.items(confirmed: [server(id, 1), server(id, 1), server(id, 1)], outgoing: [], me: me)
        #expect(items.count == 1)
    }

    @Test("«Enviado» solo con recibo: el eco en vivo antes del recibo sigue pendiente")
    func sentOnlyWithReceipt() {
        let id = ULIDGenerator().next()
        let outgoing = OutgoingMessage(id: id, conversationID: cid, senderID: me, body: try! MessageBody("hola"))
        let echo = server(id, 7, from: me)

        let beforeReceipt = MessageTimeline.items(confirmed: [echo], outgoing: [.init(message: outgoing, state: .pending)], me: me)
        #expect(beforeReceipt.map(\.status) == [.pending])
        #expect(beforeReceipt.first?.serverCreatedAt == echo.serverCreatedAt, "Ya ocupa su posición definitiva")

        let receipt = StoreReceipt(outcome: .stored, serverCreatedAt: echo.serverCreatedAt)
        let afterReceipt = MessageTimeline.items(confirmed: [echo], outgoing: [.init(message: outgoing, state: .sent(receipt))], me: me)
        #expect(afterReceipt.map(\.status) == [.sent])

        let noEchoYet = MessageTimeline.items(confirmed: [], outgoing: [.init(message: outgoing, state: .pending)], me: me)
        #expect(noEchoYet.first?.serverCreatedAt == nil)
    }

    @Test("Transiciones: nada saca a un mensaje de sent; un recibo tardío se aplica tras failed")
    func transitions() {
        let receipt = StoreReceipt(outcome: .stored, serverCreatedAt: ServerTimestamp(seconds: 1, nanos: 0))
        let sent = OutgoingState.pending.applying(receipt)
        #expect(sent == .sent(receipt))
        #expect(sent.applying(.notAllowed) == sent)
        #expect(sent.applying(StoreReceipt(outcome: .alreadyStored, serverCreatedAt: ServerTimestamp(seconds: 9, nanos: 0))) == sent)
        let failed = OutgoingState.pending.applying(.transient)
        #expect(failed == .failed(.transient))
        #expect(failed.applying(receipt) == .sent(receipt))
    }
}
