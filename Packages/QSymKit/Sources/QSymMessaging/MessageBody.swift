import Foundation

/// Texto de un mensaje (SPEC-001-C §2, §5.3 y §15 P4).
///
/// - **Servidor:** de 1 a 16 384 bytes UTF-8, sin U+0000. Es la única medida que comparten
///   cliente y servidor.
/// - **Cliente:** además recorta los extremos, exige al menos un carácter visible y como máximo
///   4 096 grafemas.
/// - Se guarda **byte a byte**: nunca se normaliza (NFC/NFD). La igualdad y el hash de este tipo
///   comparan bytes UTF-8, no la equivalencia canónica de `String`.
public struct MessageBody: Hashable, Sendable, Codable, CustomStringConvertible {
    public static let maximumGraphemes = 4_096
    public static let maximumUTF8Bytes = 16_384

    public let text: String

    /// Valida lo que escribe el usuario.
    /// - Throws: `.invalidMessage` si queda vacío, no tiene nada visible, contiene U+0000 o
    ///   supera 4 096 grafemas o 16 384 bytes UTF-8.
    public init(_ input: String) throws(MessagingError) {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.hasVisibleCharacter(trimmed),
              trimmed.count <= Self.maximumGraphemes,
              Self.isStorable(trimmed)
        else { throw .invalidMessage }
        self.text = trimmed
    }

    /// Texto ya confirmado por el servidor: se acepta tal cual si cumple la regla del servidor.
    public init?(stored text: String) {
        guard Self.isStorable(text) else { return nil }
        self.text = text
    }

    /// Regla del servidor (§5.2): 1…16 384 bytes UTF-8 y sin U+0000.
    public static func isStorable(_ text: String) -> Bool {
        let count = text.utf8.count
        return count >= 1 && count <= maximumUTF8Bytes && !text.utf8.contains(0)
    }

    /// Al menos un escalar que no sea espacio, control ni formato invisible
    /// (marcas bidireccionales, ZWJ, ZWSP…).
    static func hasVisibleCharacter(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            if scalar.properties.isWhitespace { return false }
            switch scalar.properties.generalCategory {
            case .control, .format, .spaceSeparator, .lineSeparator, .paragraphSeparator, .unassigned, .surrogate:
                return false
            default:
                return true
            }
        }
    }

    public var utf8Bytes: [UInt8] { Array(text.utf8) }
    public var utf8Count: Int { text.utf8.count }
    public var description: String { text }

    /// Igualdad exacta de bytes UTF-8 (§15 P4): «é» en NFC y en NFD son distintos.
    public static func == (l: MessageBody, r: MessageBody) -> Bool { l.text.utf8.elementsEqual(r.text.utf8) }
    public func hash(into hasher: inout Hasher) {
        hasher.combine(text.utf8.count)
        for byte in text.utf8 { hasher.combine(byte) }
    }

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let body = MessageBody(stored: raw) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "MessageBody no válido"))
        }
        self = body
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(text)
    }
}

extension String {
    /// Igualdad exacta de bytes UTF-8 (no la equivalencia canónica de `==`).
    public func hasSameUTF8Bytes(as other: String) -> Bool { utf8.elementsEqual(other.utf8) }
}
