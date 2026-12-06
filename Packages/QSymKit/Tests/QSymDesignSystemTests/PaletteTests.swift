import Testing
@testable import QSymDesignSystem

@Suite("DesignSystem")
struct PaletteTests {
    @Test("La paleta conserva los valores aprobados")
    func paletteValues() {
        #expect(QSymPalette.midnightBlueHex == 0x0B1D3B)
        #expect(QSymPalette.tealHex == 0x00A7C6)
        #expect(QSymPalette.silverHex == 0xC8D1E0)
        #expect(QSymPalette.whiteHex == 0xFFFFFF)
    }

    @Test("RGB descompone correctamente")
    func rgb() {
        let rgb = RGB(hex: 0x00A7C6)
        #expect(rgb.red == 0)
        #expect(abs(rgb.green - 167.0 / 255) < 0.0001)
        #expect(abs(rgb.blue - 198.0 / 255) < 0.0001)
    }

    @Test(
        "Los textos sobre Midnight Blue cumplen WCAG AA (≥ 4.5:1)",
        arguments: [QSymPalette.tealHex, QSymPalette.silverHex, QSymPalette.whiteHex]
    )
    func contrastOnMidnight(_ foreground: UInt32) {
        let ratio = RGB.contrastRatio(RGB(hex: foreground), RGB(hex: QSymPalette.midnightBlueHex))
        #expect(ratio >= 4.5)
    }

    @Test("El botón (Midnight sobre Teal) cumple WCAG AA")
    func buttonContrast() {
        #expect(RGB.contrastRatio(RGB(hex: QSymPalette.midnightBlueHex), RGB(hex: QSymPalette.tealHex)) >= 4.5)
    }
}
