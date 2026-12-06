import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

/// Código QR generado localmente con Core Image a partir de un texto.
public struct QRCodeView: View {
    private let payload: String

    public init(payload: String) {
        self.payload = payload
    }

    public var body: some View {
        Group {
            if let image = Self.makeImage(payload) {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .padding(QSymSpacing.m)
                    .background(QSymPalette.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else {
                Text("No se pudo generar el código QR")
                    .font(QSymTypography.caption)
                    .foregroundStyle(QSymPalette.silver)
            }
        }
        .accessibilityLabel(Text("Código QR personal"))
    }

    /// Genera la imagen del QR (corrección de errores «M», escala ×10).
    public static func makeImage(_ payload: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(payload.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let cgImage = CIContext().createCGImage(output, from: output.extent)
        else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
