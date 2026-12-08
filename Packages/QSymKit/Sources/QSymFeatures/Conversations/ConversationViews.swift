import QSymDesignSystem
import QSymIdentity
import QSymMessaging
import SwiftUI

// Interfaz PROVISIONAL de C1 (funcional, sin dirección visual definitiva: la aportará LF’AZ).

/// Conversación abierta. En C1 todavía no se pueden enviar mensajes.
struct ConversationView: View {
    @State private var viewModel: ConversationViewModel

    init(viewModel: ConversationViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    var body: some View {
        ZStack {
            QSymPalette.midnightBlue.ignoresSafeArea()
            ScrollView {
                VStack(spacing: QSymSpacing.m) {
                    participantCard
                    content
                }
                .padding(QSymSpacing.l)
            }
        }
        .navigationTitle(viewModel.otherProfile?.displayName.rawValue ?? "Conversación")
        .navigationBarTitleDisplayMode(.inline)
        .task { await viewModel.open() }
    }

    private var participantCard: some View {
        QSymCard {
            if let profile = viewModel.otherProfile {
                Text(profile.displayName.rawValue)
                    .font(QSymTypography.title)
                    .foregroundStyle(QSymPalette.white)
                Text(profile.username.handle)
                    .foregroundStyle(QSymPalette.teal)
            }
            Text(viewModel.other.formatted)
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(QSymPalette.silver)
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("conversationParticipant")
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.phase {
        case .opening:
            ProgressView("Abriendo la conversación…")
                .tint(QSymPalette.teal)
                .foregroundStyle(QSymPalette.silver)
                .accessibilityIdentifier("conversationOpening")
        case .ready(let conversation):
            QSymCard {
                Label("Conversación abierta", systemImage: "bubble.left.and.bubble.right")
                    .font(QSymTypography.caption.weight(.semibold))
                    .foregroundStyle(QSymPalette.white)
                Text("El envío de mensajes llegará en la siguiente etapa.")
                    .font(QSymTypography.caption)
                    .foregroundStyle(QSymPalette.silver)
                Text(conversation.id.rawValue)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(QSymPalette.silver.opacity(0.8))
                    .textSelection(.enabled)
                    .accessibilityIdentifier("conversationID")
            }
            .accessibilityIdentifier("conversationReady")
        case .failed(let message, let retryable):
            VStack(spacing: QSymSpacing.s) {
                Text(message)
                    .foregroundStyle(QSymPalette.errorRed)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("conversationError")
                if retryable {
                    Button("Reintentar") { Task { await viewModel.open() } }
                        .buttonStyle(QSymPrimaryButtonStyle())
                        .accessibilityIdentifier("conversationRetryButton")
                }
            }
        }
    }
}

/// Lista de conversaciones de la identidad activa.
struct ConversationListView: View {
    @State private var viewModel: ConversationListViewModel
    private let context: ConversationsContext

    init(context: ConversationsContext) {
        self.context = context
        _viewModel = State(initialValue: context.makeList())
    }

    var body: some View {
        ZStack {
            QSymPalette.midnightBlue.ignoresSafeArea()
            content
        }
        .navigationTitle("Conversaciones")
        .navigationBarTitleDisplayMode(.inline)
        .task { await viewModel.observe() }
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.phase {
        case .loading:
            ProgressView().tint(QSymPalette.teal)
        case .loaded(let rows) where rows.isEmpty:
            Text("Todavía no tienes conversaciones. Busca una identidad y pulsa «Enviar mensaje».")
                .font(QSymTypography.body)
                .foregroundStyle(QSymPalette.silver)
                .multilineTextAlignment(.center)
                .padding(QSymSpacing.l)
                .accessibilityIdentifier("conversationsEmpty")
        case .loaded(let rows):
            List(rows) { row in
                NavigationLink {
                    ConversationView(viewModel: row.profile.map { context.makeConversation(with: $0) } ?? context.makeConversation(with: row.other))
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.profile?.displayName.rawValue ?? row.other.formatted)
                            .foregroundStyle(QSymPalette.white)
                        if let profile = row.profile {
                            Text(profile.username.handle)
                                .font(QSymTypography.caption)
                                .foregroundStyle(QSymPalette.teal)
                        }
                    }
                }
                .listRowBackground(QSymPalette.midnightBlue)
                .accessibilityIdentifier("conversationRow")
            }
            .scrollContentBackground(.hidden)
            .accessibilityIdentifier("conversationsList")
        case .failed(let message, let retryable):
            VStack(spacing: QSymSpacing.s) {
                Text(message)
                    .foregroundStyle(QSymPalette.errorRed)
                    .multilineTextAlignment(.center)
                if retryable {
                    Button("Reintentar") { Task { await viewModel.observe() } }
                        .buttonStyle(QSymPrimaryButtonStyle())
                }
            }
            .padding(QSymSpacing.l)
            .accessibilityIdentifier("conversationsError")
        }
    }
}
