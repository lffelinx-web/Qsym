import SwiftUI

/// Marcador visual PROVISIONAL. No representa ni reinterpreta el icono oficial de QSym:
/// es un recuadro genérico que se sustituirá cuando el recurso definitivo esté disponible.
public struct ProvisionalMark: View {
    private let size: CGFloat

    public init(size: CGFloat = 112) {
        self.size = size
    }

    public var body: some View {
        RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
            .strokeBorder(QSymPalette.silver.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: "photo")
                    .font(.system(size: size * 0.3, weight: .light))
                    .foregroundStyle(QSymPalette.silver.opacity(0.7))
            }
            .accessibilityElement()
            .accessibilityLabel(Text("Icono provisional"))
    }
}

/// Botón principal con el acento Teal.
public struct QSymPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(QSymPalette.midnightBlue)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(
                QSymPalette.teal.opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.35),
                in: Capsule()
            )
    }
}

/// Etiqueta de estado compacta.
public struct StatusBadge: View {
    private let title: String
    private let value: String

    public init(title: String, value: String) {
        self.title = title
        self.value = value
    }

    public var body: some View {
        HStack(spacing: QSymSpacing.s) {
            Text(title).foregroundStyle(QSymPalette.silver)
            Spacer(minLength: QSymSpacing.s)
            Text(value).foregroundStyle(QSymPalette.white).fontWeight(.medium)
        }
        .font(QSymTypography.caption)
        .padding(.horizontal, QSymSpacing.m)
        .padding(.vertical, QSymSpacing.s + 2)
        .background(QSymPalette.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
