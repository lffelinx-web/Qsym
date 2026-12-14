/// Identificadores tipados. Evitan mezclar, por ejemplo, un `UserID` con un `ConversationID`.
/// El valor es opaco: no depende del formato de ningún backend concreto.
///
/// `MessageID` vive en QSymMessaging: es un ULID validado (SPEC-001-C §15 P1).
public struct UserID: RawRepresentable, Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public var description: String { rawValue }
}

public struct ConversationID: RawRepresentable, Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public var description: String { rawValue }
}
