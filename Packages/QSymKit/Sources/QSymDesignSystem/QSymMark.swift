import SwiftUI
import UIKit

/// Símbolo oficial de QSym (recurso `QSymMark` del catálogo de la app, idéntico al AppIcon V2).
/// Se muestra tal cual, sin reinterpretarlo. Si el recurso no está disponible (vistas
/// previas o pruebas del paquete), se usa el marcador provisional.
public struct QSymMark: View {
    private let size: CGFloat

    public init(size: CGFloat = 96) {
        self.size = size
    }

    public var body: some View {
        if let image = UIImage(named: "QSymMark", in: .main, with: nil) {
            Image(uiImage: image)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
                .accessibilityLabel(Text("QSym"))
        } else {
            ProvisionalMark(size: size)
        }
    }
}
