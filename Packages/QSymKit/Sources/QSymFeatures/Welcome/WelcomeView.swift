import QSymDesignSystem
import QSymIdentity
import SwiftUI

/// Pantalla inicial provisional del Sprint 001-A.
public struct WelcomeView: View {
    @Bindable private var viewModel: WelcomeViewModel

    public init(viewModel: WelcomeViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        ZStack {
            LinearGradient(
                colors: [QSymPalette.midnightBlue, QSymPalette.midnightBlue.opacity(0.85), .black],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: QSymSpacing.l) {
                Spacer()
                ProvisionalMark()
                VStack(spacing: QSymSpacing.s) {
                    Text(viewModel.title)
                        .font(QSymTypography.display)
                        .foregroundStyle(QSymPalette.white)
                    Text(viewModel.subtitle)
                        .font(QSymTypography.title)
                        .foregroundStyle(QSymPalette.silver)
                    Text(viewModel.motto)
                        .font(QSymTypography.body)
                        .foregroundStyle(QSymPalette.teal)
                }
                .multilineTextAlignment(.center)

                Spacer()

                VStack(spacing: QSymSpacing.s) {
                    StatusBadge(title: "Backend", value: viewModel.backendName)
                    StatusBadge(title: "Identidad", value: sessionText)
                    if viewModel.connection != .notApplicable {
                        StatusBadge(title: "Conexión", value: connectionText)
                    }
                    StatusBadge(title: "Fase", value: "Sprint 001-B1 · Infraestructura")
                }

                Button("Comenzar") {}
                    .buttonStyle(QSymPrimaryButtonStyle())
                    .disabled(true)
                    .accessibilityHint(Text("Disponible en un sprint posterior"))
                Text("Mensajería disponible próximamente")
                    .font(QSymTypography.caption)
                    .foregroundStyle(QSymPalette.silver)
            }
            .padding(.horizontal, QSymSpacing.l)
            .padding(.bottom, QSymSpacing.l)
        }
        .task { await viewModel.load() }
    }

    private var connectionText: String {
        switch viewModel.connection {
        case .notApplicable: "No aplica"
        case .checking: "Comprobando…"
        case .reachable: "Servidor accesible"
        case .unreachable(let reason): "Sin conexión · \(reason)"
        }
    }

    private var sessionText: String {
        switch viewModel.state {
        case .idle, .loading: "Comprobando…"
        case .ready(let description): description
        }
    }
}

#if DEBUG
private struct PreviewIdentity: IdentityProviding {
    func authenticationState() async -> AuthenticationState { .signedOut }
    func signOut() async throws {}
}

#Preview {
    WelcomeView(viewModel: WelcomeViewModel(identity: PreviewIdentity(), backendName: "Vista previa"))
}
#endif
