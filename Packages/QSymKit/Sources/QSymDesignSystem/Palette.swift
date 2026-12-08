import Foundation
import SwiftUI

/// Paleta preliminar de QSym (línea visual heredada de Isocaus, adaptada).
public enum QSymPalette {
    public static let midnightBlueHex: UInt32 = 0x0B1D3B
    public static let tealHex: UInt32 = 0x00A7C6
    public static let silverHex: UInt32 = 0xC8D1E0
    public static let whiteHex: UInt32 = 0xFFFFFF
    /// Color funcional para errores (no forma parte de la paleta de marca).
    public static let errorRedHex: UInt32 = 0xFF8A80

    public static let midnightBlue = Color(hex: midnightBlueHex)
    public static let teal = Color(hex: tealHex)
    public static let silver = Color(hex: silverHex)
    public static let white = Color(hex: whiteHex)
    public static let errorRed = Color(hex: errorRedHex)
}

/// Componentes RGB normalizados (0…1) de un color hexadecimal 0xRRGGBB.
public struct RGB: Equatable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double

    public init(hex: UInt32) {
        red = Double((hex >> 16) & 0xFF) / 255
        green = Double((hex >> 8) & 0xFF) / 255
        blue = Double(hex & 0xFF) / 255
    }

    /// Luminancia relativa según WCAG 2.x.
    public var relativeLuminance: Double {
        func linear(_ c: Double) -> Double {
            c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// Relación de contraste WCAG entre dos colores (1…21).
    public static func contrastRatio(_ a: RGB, _ b: RGB) -> Double {
        let la = a.relativeLuminance, lb = b.relativeLuminance
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }
}

public extension Color {
    /// Crea un color sRGB a partir de 0xRRGGBB.
    init(hex: UInt32, opacity: Double = 1) {
        let rgb = RGB(hex: hex)
        self.init(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue, opacity: opacity)
    }
}
