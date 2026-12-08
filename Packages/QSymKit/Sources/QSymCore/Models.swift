import Foundation

/// Perfil público mínimo de un usuario.
///
/// Los modelos provisionales de mensajería (`Conversation`, `Message`, `DeliveryStatus`) se
/// retiraron en 001-C · C2: los sustituyen `DirectConversation`, `OutgoingMessage`,
/// `ServerMessage` y `OutgoingState` de QSymMessaging.
public struct UserProfile: Identifiable, Hashable, Sendable, Codable {
    public let id: UserID
    public var displayName: String

    public init(id: UserID, displayName: String) {
        self.id = id
        self.displayName = displayName
    }
}
