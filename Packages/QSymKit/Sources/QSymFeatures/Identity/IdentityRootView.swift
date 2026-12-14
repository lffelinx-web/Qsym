import QSymDesignSystem
import QSymIdentity
import SwiftUI

/// Raíz del flujo de identidad.
public struct IdentityRootView: View {
    @Bindable private var viewModel: IdentityViewModel
    private let makeSearch: () -> IdentitySearchViewModel
    private let makeConversations: ((IdentityProfile) -> ConversationsContext)?
    private let status: WelcomeViewModel
    @Environment(\.scenePhase) private var scenePhase

    public init(
        viewModel: IdentityViewModel,
        status: WelcomeViewModel,
        makeConversations: ((IdentityProfile) -> ConversationsContext)? = nil,
        makeSearch: @escaping () -> IdentitySearchViewModel
    ) {
        self.viewModel = viewModel
        self.status = status
        self.makeConversations = makeConversations
        self.makeSearch = makeSearch
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                QSymPalette.midnightBlue.ignoresSafeArea()
                content
            }
            .toolbarBackground(QSymPalette.midnightBlue, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
        }
        .tint(QSymPalette.teal)
        .task {
            await viewModel.start()
            await status.refreshConnectivity()
        }
        // Vuelta a primer plano: se reanudan los mensajes pendientes (SPEC-001-C §6.2).
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, case .ready(let profile) = viewModel.phase else { return }
            makeConversations?(profile).resumePending()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.phase {
        case .restoring:
            VStack(spacing: QSymSpacing.m) {
                QSymMark(size: 88)
                ProgressView().tint(QSymPalette.teal)
                Text("Comprobando tu identidad…")
                    .font(QSymTypography.body)
                    .foregroundStyle(QSymPalette.silver)
            }
            .accessibilityIdentifier("restoringScreen")
        case .needsIdentity:
            CreateIdentityView(viewModel: viewModel, status: status)
        case .ready(let profile):
            ProfileView(
                profile: profile,
                isConfirmedWithServer: viewModel.isConfirmedWithServer,
                status: status,
                makeSearch: makeSearch,
                conversations: makeConversations?(profile),
                reconnect: { Task { await viewModel.start() } }
            )
        case .unresolved(let message):
            BlockingMessageView(
                symbol: "wifi.exclamationmark",
                title: "No se pudo verificar tu identidad",
                message: message,
                detail: "Por seguridad no se creará una identidad nueva hasta saber si ya tienes una.",
                actionTitle: "Reintentar"
            ) { Task { await viewModel.start() } }
            .accessibilityIdentifier("unresolvedScreen")
        case .incomplete(let message):
            BlockingMessageView(
                symbol: "exclamationmark.triangle",
                title: "Registro incompleto",
                message: message,
                detail: "Conserva la app instalada y contacta con soporte de LF’AZ. No se creará otra identidad.",
                actionTitle: "Volver a comprobar"
            ) { Task { await viewModel.start() } }
            .accessibilityIdentifier("incompleteScreen")
        }
    }
}

/// Pantalla de bloqueo con un único botón de acción segura.
struct BlockingMessageView: View {
    let symbol: String
    let title: String
    let message: String
    let detail: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        VStack(spacing: QSymSpacing.m) {
            Image(systemName: symbol)
                .font(.system(size: 44))
                .foregroundStyle(QSymPalette.teal)
                .accessibilityHidden(true)
            Text(title)
                .font(QSymTypography.title)
                .foregroundStyle(QSymPalette.white)
            Text(message)
                .font(QSymTypography.body)
                .foregroundStyle(QSymPalette.silver)
            Text(detail)
                .font(QSymTypography.caption)
                .foregroundStyle(QSymPalette.silver.opacity(0.8))
            Button(actionTitle, action: action)
                .buttonStyle(QSymPrimaryButtonStyle())
                .accessibilityIdentifier("blockingActionButton")
                .padding(.top, QSymSpacing.s)
        }
        .multilineTextAlignment(.center)
        .padding(QSymSpacing.l)
    }
}

/// Línea de estado del servicio (backend y conectividad real).
struct ServiceStatusView: View {
    let status: WelcomeViewModel

    var body: some View {
        VStack(spacing: QSymSpacing.xs) {
            StatusBadge(title: "Servicio", value: status.backendName)
            if status.connection != .notApplicable {
                StatusBadge(title: "Conexión", value: connectionText)
            }
        }
    }

    private var connectionText: String {
        switch status.connection {
        case .notApplicable: "No aplica"
        case .checking: "Comprobando…"
        case .reachable: "Servidor accesible"
        case .unreachable(let reason): "Sin conexión · \(reason)"
        }
    }
}
