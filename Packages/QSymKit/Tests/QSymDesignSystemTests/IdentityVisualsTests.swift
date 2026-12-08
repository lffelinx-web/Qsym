import Testing
@testable import QSymDesignSystem

@MainActor
@Suite("DesignSystem · identidad")
struct IdentityVisualsTests {
    @Test("Genera la imagen del código QR")
    func qrImage() throws {
        let image = try #require(QRCodeView.makeImage("qsym://id/ABCDEFGHJKMNPQRS"))
        #expect(image.size.width >= 200)
    }

    @Test("El color de error cumple WCAG AA sobre Midnight Blue")
    func errorContrast() {
        #expect(RGB.contrastRatio(RGB(hex: QSymPalette.errorRedHex), RGB(hex: QSymPalette.midnightBlueHex)) >= 4.5)
    }
}
