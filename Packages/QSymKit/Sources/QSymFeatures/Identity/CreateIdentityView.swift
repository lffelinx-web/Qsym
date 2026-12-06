import QSymDesignSystem
import QSymIdentity
import SwiftUI

/// Creación de la identidad QSym: solo nombre visible y nombre de usuario.
/// Sin correo, teléfono ni contraseña.
struct CreateIdentityView: View {
    @Bindable var viewModel: IdentityViewModel
    let status: WelcomeViewModel

    var body: some View {
        ScrollView {
            VStack(spacing: QSymSpacing.l) {
                VStack(spacing: QSymSpacing.s) {
                    QSymMark(size: 96)
                    Text("Crea tu identidad QSym")
                        .accessibilityIdentifier("createIdentityTitle")
                        .font(QSymTypography.title)
                        .foregroundStyle(QSymPalette.white)
                    Text("Connected by Design")
                        .font(QSymTypography.caption)
                        .foregroundStyle(QSymPalette.teal)
                    Text("Sin correo, sin teléfono y sin contraseña.")
                        .font(QSymTypography.caption)
                        .foregroundStyle(QSymPalette.silver)
                }
                .padding(.top, QSymSpacing.l)

                VStack(spacing: QSymSpacing.m) {
                    QSymField(
                        "Nombre visible",
                        prompt: "Cómo te verán los demás",
                        text: $viewModel.displayNameInput,
                        message: viewModel.displayNameProblem,
                        isError: viewModel.displayNameProblem != nil,
                        identifier: "displayNameField"
                    )
                    QSymField(
                        "Nombre de usuario",
                        prompt: "ej. ada_lovelace",
                        text: $viewModel.usernameInput,
                        message: viewModel.usernameProblem ?? viewModel.usernamePreview.map { "Se guardará como \($0)" },
                        isError: viewModel.usernameProblem != nil,
                        identifier: "usernameField"
                    )
                }

                if let error = viewModel.submissionError {
                    Text(error)
                        .font(QSymTypography.caption)
                        .foregroundStyle(QSymPalette.errorRed)
                        .accessibilityIdentifier("submissionError")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Button {
                    Task { await viewModel.create() }
                } label: {
                    if viewModel.isSubmitting {
                        ProgressView().tint(QSymPalette.midnightBlue)
                    } else {
                        Text("Crear identidad")
                    }
                }
                .buttonStyle(QSymPrimaryButtonStyle())
                .disabled(!viewModel.canSubmit)
                .accessibilityIdentifier("createIdentityButton")

                Text("Tu QSym ID se genera al azar y no cambia nunca. El nombre de usuario es único y no podrá modificarse en esta versión.")
                    .font(QSymTypography.caption)
                    .foregroundStyle(QSymPalette.silver.opacity(0.8))
                    .multilineTextAlignment(.center)

                ServiceStatusView(status: status)
            }
            .padding(.horizontal, QSymSpacing.l)
            .padding(.bottom, QSymSpacing.l)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}
