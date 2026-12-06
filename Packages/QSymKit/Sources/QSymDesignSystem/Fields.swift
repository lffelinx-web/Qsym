import SwiftUI

/// Campo de texto con el estilo de QSym y un mensaje de ayuda o error opcional.
public struct QSymField: View {
    private let title: String
    private let prompt: String
    @Binding private var text: String
    private let message: String?
    private let isError: Bool
    private let identifier: String?

    public init(_ title: String, prompt: String, text: Binding<String>, message: String? = nil, isError: Bool = false, identifier: String? = nil) {
        self.identifier = identifier
        self.title = title
        self.prompt = prompt
        self._text = text
        self.message = message
        self.isError = isError
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: QSymSpacing.xs) {
            Text(title)
                .font(QSymTypography.caption.weight(.semibold))
                .foregroundStyle(QSymPalette.silver)
            TextField("", text: $text, prompt: Text(prompt).foregroundStyle(QSymPalette.silver.opacity(0.5)))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier(identifier ?? title)
                .foregroundStyle(QSymPalette.white)
                .padding(.horizontal, QSymSpacing.m)
                .frame(minHeight: 48)
                .background(QSymPalette.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(isError ? QSymPalette.errorRed : QSymPalette.white.opacity(0.12), lineWidth: 1)
                )
            if let message {
                Text(message)
                    .font(QSymTypography.caption)
                    .foregroundStyle(isError ? QSymPalette.errorRed : QSymPalette.silver)
                    .accessibilityIdentifier((identifier ?? title) + ".message")
            }
        }
    }
}

/// Tarjeta de contenido sobre fondo Midnight Blue.
public struct QSymCard<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: QSymSpacing.s) { content }
            .padding(QSymSpacing.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(QSymPalette.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
