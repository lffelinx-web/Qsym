import Foundation

/// Nombre de usuario único, normalizado y en ASCII.
///
/// Normalización: NFKC, recorte de espacios, eliminación de un `@` inicial y paso a
/// minúsculas. Formato: empieza por una letra, 3–20 caracteres `a-z`, `0-9` o `_`.
/// Al exigir ASCII tras la normalización se evitan homógrafos (por ejemplo, la «а» cirílica).
public struct Username: Hashable, Sendable, Codable, CustomStringConvertible {
    public static let minLength = 3
    public static let maxLength = 20
    /// Mismo patrón que `validUsername` en firebase/firestore.rules.
    public static let pattern = "^[a-z][a-z0-9_]{2,19}$"
    /// Debe coincidir con `reservedUsernames()` en firebase/firestore.rules.
    public static let reserved: Set<String> = [
        "admin", "administrator", "qsym", "lfaz", "support", "soporte", "root", "system",
        "sistema", "official", "oficial", "security", "seguridad", "help", "ayuda",
        "moderator", "staff", "null", "undefined", "me",
    ]

    public let rawValue: String

    public init(_ input: String) throws(IdentityError) {
        let normalized = Self.normalize(input)
        guard !normalized.isEmpty else { throw .invalidUsername(.empty) }
        guard normalized.unicodeScalars.allSatisfy(\.isASCII) else { throw .invalidUsername(.nonASCII) }
        guard normalized.count >= Self.minLength else { throw .invalidUsername(.tooShort) }
        guard normalized.count <= Self.maxLength else { throw .invalidUsername(.tooLong) }
        guard let first = normalized.first, first.isLetter else { throw .invalidUsername(.mustStartWithLetter) }
        guard normalized.allSatisfy({ ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "_" }) else {
            throw .invalidUsername(.invalidCharacters)
        }
        guard !Self.reserved.contains(normalized) else { throw .invalidUsername(.reserved) }
        rawValue = normalized
    }

    /// Normalización sin validar (útil para la vista previa mientras se escribe).
    public static func normalize(_ input: String) -> String {
        var value = input.precomposedStringWithCompatibilityMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("@") { value.removeFirst() }
        return value.lowercased(with: Locale(identifier: "en_US_POSIX"))
    }

    public var description: String { rawValue }
    public var handle: String { "@\(rawValue)" }
}

/// Nombre visible. Política Unicode (aplicable también en el servidor, ver firebase/firestore.rules):
/// - NFC; cualquier secuencia de espacios Unicode se colapsa en un único U+0020 y se recorta.
/// - 1–40 grafemas (límite de interfaz, solo cliente) **y** como máximo 160 bytes UTF-8
///   (límite que el servidor comprueba con `toUtf8().size()`).
/// - Sin caracteres de control (Cc) ni de control bidireccional (U+061C, U+200E, U+200F, U+202A–U+202E, U+2066–U+2069).
/// - Se admiten emoji y secuencias ZWJ.
public struct DisplayName: Hashable, Sendable, Codable, CustomStringConvertible {
    public static let maxLength = 40
    public static let maxUTF8Bytes = 160
    public let rawValue: String

    public init(_ input: String) throws(IdentityError) {
        let collapsed = input.precomposedStringWithCanonicalMapping
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        guard !collapsed.isEmpty else { throw .invalidDisplayName(.empty) }
        guard collapsed.count <= Self.maxLength else { throw .invalidDisplayName(.tooLong) }
        guard collapsed.utf8.count <= Self.maxUTF8Bytes else { throw .invalidDisplayName(.tooManyBytes) }
        guard !collapsed.unicodeScalars.contains(where: Self.isForbidden) else {
            throw .invalidDisplayName(.invalidCharacters)
        }
        rawValue = collapsed
    }

    /// Caracteres de control y de control bidireccional (suplantación visual).
    static func isForbidden(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.properties.generalCategory == .control { return true }
        switch scalar.value {
        case 0x061C, 0x200E, 0x200F, 0x202A...0x202E, 0x2066...0x2069: return true
        default: return false
        }
    }

    public var description: String { rawValue }
}
