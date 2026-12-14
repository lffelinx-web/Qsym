import Foundation
import QSymCore
import QSymIdentity

/// Estado de un mensaje propio (SPEC-001-C §2).
///
/// `pending` → `sent` (terminal) · `pending` → `failed` → («Reintentar») → `pending`.
/// **Nunca** se sale de `sent`, y solo se llega a `sent` con un `StoreReceipt`, que exige la hora
/// del servidor (§6.5).
public enum OutgoingState: Equatable, Sendable, Codable {
    case pending
    case sent(StoreReceipt)
    case failed(MessagingError)

    public var isSent: Bool { if case .sent = self { true } else { false } }

    /// Transición tras un recibo: siempre válida desde `pending` o `failed`; `sent` no cambia.
    public func applying(_ receipt: StoreReceipt) -> OutgoingState {
        isSent ? self : .sent(receipt)
    }

    /// Transición tras un error: nunca saca a un mensaje de `sent`.
    public func applying(_ error: MessagingError) -> OutgoingState {
        isSent ? self : .failed(error)
    }
}

/// Elemento de una línea de tiempo.
public struct TimelineItem: Identifiable, Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        /// Confirmado por el servidor y recibido de otro participante (o histórico propio).
        case received
        /// Propio y confirmado con recibo del servidor.
        case sent
        /// Propio, todavía sin recibo.
        case pending
        /// Propio, rechazado o sin poder enviarse.
        case failed(MessagingError)
    }

    public let id: MessageID
    public let senderID: QSymID
    public let body: String
    /// Hora del servidor; `nil` mientras no esté confirmado.
    public let serverCreatedAt: ServerTimestamp?
    public let status: Status

    public init(id: MessageID, senderID: QSymID, body: String, serverCreatedAt: ServerTimestamp?, status: Status) {
        self.id = id
        self.senderID = senderID
        self.body = body
        self.serverCreatedAt = serverCreatedAt
        self.status = status
    }
}

/// Orden canónico de una línea de tiempo (SPEC-001-C §2). Función pura: el mismo conjunto de
/// mensajes da la misma línea de tiempo en los dos dispositivos, sea cual sea el orden de llegada.
///
/// 1. Confirmados por `(serverCreatedAt, messageID)` ascendente (igual que
///    `orderBy(createdAt).orderBy(__name__)` en el servidor).
/// 2. Después, los propios sin confirmar, por `(clientCreatedAt, messageID)`.
public enum MessageTimeline {
    public struct Outgoing: Equatable, Sendable {
        public let message: OutgoingMessage
        public var state: OutgoingState

        public init(message: OutgoingMessage, state: OutgoingState) {
            self.message = message
            self.state = state
        }
    }

    public static func items(confirmed: some Collection<ServerMessage>, outgoing: some Collection<Outgoing>, me: QSymID) -> [TimelineItem] {
        var byID: [MessageID: ServerMessage] = [:]
        for message in confirmed { byID[message.id] = message }
        // Un propio con recibo cuya copia del servidor aún no llegó a la caché: su posición la da
        // la hora del recibo (la misma que guardó el servidor).
        for item in outgoing where byID[item.message.id] == nil {
            if case .sent(let receipt) = item.state {
                byID[item.message.id] = ServerMessage(
                    id: item.message.id, conversationID: item.message.conversationID, senderID: item.message.senderID,
                    body: item.message.body.text, serverCreatedAt: receipt.serverCreatedAt
                )
            }
        }
        let outgoingByID = Dictionary(outgoing.map { ($0.message.id, $0) }, uniquingKeysWith: { first, _ in first })

        let confirmedItems = byID.values.sorted { $0.cursor < $1.cursor }.map { message -> TimelineItem in
            let status: TimelineItem.Status
            if message.senderID == me {
                // «Enviado» solo con recibo del servidor. Si el eco en vivo llega antes que el
                // recibo, el mensaje ocupa ya su posición definitiva pero sigue «pendiente».
                switch outgoingByID[message.id]?.state {
                case .pending?: status = .pending
                case .failed(let error)?: status = .failed(error)
                case .sent?, nil: status = .sent
                }
            } else {
                status = .received
            }
            return TimelineItem(id: message.id, senderID: message.senderID, body: message.body, serverCreatedAt: message.serverCreatedAt, status: status)
        }

        let unconfirmed = outgoing
            .filter { byID[$0.message.id] == nil }
            .sorted { ($0.message.clientCreatedAt, $0.message.id) < ($1.message.clientCreatedAt, $1.message.id) }
            .map { item -> TimelineItem in
                let status: TimelineItem.Status
                switch item.state {
                case .pending: status = .pending
                case .failed(let error): status = .failed(error)
                case .sent: status = .sent
                }
                return TimelineItem(
                    id: item.message.id, senderID: item.message.senderID, body: item.message.body.text,
                    serverCreatedAt: item.state.receiptTime, status: status
                )
            }
        return confirmedItems + unconfirmed
    }
}

extension OutgoingState {
    var receiptTime: ServerTimestamp? { if case .sent(let receipt) = self { receipt.serverCreatedAt } else { nil } }
}

extension MessageTimeline.Outgoing {
    public init(_ entry: OutboxEntry) { self.init(message: entry.message, state: entry.state) }
}
