import QSymDesignSystem
import SwiftUI

/// Pantalla de error de configuración del backend.
/// Se muestra en lugar de la app cuando falta o es inválida la configuración:
/// nunca se simula una conexión.
public struct ConfigurationErrorView: View {
    private let message: String

    public init(message: String) {
        self.message = message
    }

    public var body: some View {
        ZStack {
            QSymPalette.midnightBlue.ignoresSafeArea()
            VStack(spacing: QSymSpacing.m) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 44, weight: .regular))
                    .foregroundStyle(QSymPalette.teal)
                    .accessibilityHidden(true)
                Text("Configuración incompleta")
                    .font(QSymTypography.title)
                    .foregroundStyle(QSymPalette.white)
                Text(message)
                    .font(QSymTypography.body)
                    .foregroundStyle(QSymPalette.silver)
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                Text("QSym no se conectará hasta que se corrija.")
                    .font(QSymTypography.caption)
                    .foregroundStyle(QSymPalette.silver.opacity(0.8))
            }
            .padding(QSymSpacing.l)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("configurationErrorScreen")
    }
}

#if DEBUG
#Preview {
    ConfigurationErrorView(message: "Falta GoogleService-Info.plist.")
}
#endif
