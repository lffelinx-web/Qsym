import Foundation
import QSymCore
import Security

/// Identificador permanente de una identidad QSym.
///
/// - 16 caracteres del alfabeto Crockford Base32 (sin I, L, O ni U): 80 bits.
/// - Independiente del UID de Firebase: se genera en el cliente con el CSPRNG
///   del sistema (`SecRandomCopyBytes`). No es criptografía propia: solo se
///   codifican bytes aleatorios del sistema.
/// - Forma canónica en mayúsculas y sin separadores; se muestra en grupos de 4.
public struct QSymID: Hashable, Sendable, Codable, CustomStringConvertible {
    public static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    public static let length = 16
    static let byteCount = 10 // 80 bits = 16 × 5

    public let rawValue: String

    /// Valida una forma canónica o con separadores/minúsculas, y la canonicaliza.
    public init?(_ input: String) {
        let cleaned = input.uppercased().filter { $0 != "-" && $0 != " " }
        guard cleaned.count == Self.length, cleaned.allSatisfy({ Self.alphabet.contains($0) }) else { return nil }
        rawValue = cleaned
    }

    init(bytes: [UInt8]) {
        precondition(bytes.count == Self.byteCount)
        var bits = 0, value = 0
        var output = ""
        for byte in bytes {
            value = (value << 8) | Int(byte)
            bits += 8
            while bits >= 5 {
                output.append(Self.alphabet[(value >> (bits - 5)) & 0x1F])
                bits -= 5
            }
            value &= (1 << bits) - 1
        }
        rawValue = output
    }

    /// Forma legible: `XXXX-XXXX-XXXX-XXXX`.
    public var formatted: String {
        stride(from: 0, to: Self.length, by: 4).map { start in
            let s = rawValue.index(rawValue.startIndex, offsetBy: start)
            return String(rawValue[s..<rawValue.index(s, offsetBy: 4)])
        }.joined(separator: "-")
    }

    public var description: String { rawValue }
    public var userID: UserID { UserID(rawValue) }
}

/// Fuente de bytes aleatorios. Inyectable para pruebas deterministas.
public protocol RandomByteSource: Sendable {
    func bytes(count: Int) throws -> [UInt8]
}

/// CSPRNG del sistema (`SecRandomCopyBytes` con `kSecRandomDefault`).
public struct SystemRandomByteSource: RandomByteSource {
    public init() {}

    public func bytes(count: Int) throws -> [UInt8] {
        var buffer = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &buffer)
        guard status == errSecSuccess else { throw IdentityError.randomGenerationFailed }
        return buffer
    }
}

/// Generador de QSym IDs.
public struct QSymIDGenerator: Sendable {
    private let source: any RandomByteSource

    public init(source: any RandomByteSource = SystemRandomByteSource()) {
        self.source = source
    }

    public func next() throws -> QSymID {
        QSymID(bytes: try source.bytes(count: QSymID.byteCount))
    }
}
