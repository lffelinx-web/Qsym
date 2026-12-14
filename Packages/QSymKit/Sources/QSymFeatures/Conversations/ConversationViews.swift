import QSymCore
import QSymDesignSystem
import QSymIdentity
import QSymMessaging
import SwiftUI

// Interfaz PROVISIONAL de C1 y C2 (funcional, sin dirección visual definitiva: la aportará LF’AZ).

/// Conversación abierta: línea de tiempo y campo de escritura.
struct ConversationView: View {
    @State private var viewModel: ConversationViewModel

    init(viewModel: ConversationViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    var body: some View {
        ZStack {
            QSymPalette.midnightBlue.ignoresSafeArea()
            content
        }
        .navigationTitle(viewModel.otherProfile?.displayName.rawValue ?? "Conversación")
        .navigationBarTitleDisplayMode(.inline)
        .task { await viewModel.run() }
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.phase {
        case .opening:
            VStack(spacing: QSymSpacing.m) {
                participantCard
                ProgressView("Abriendo la conversación…")
                    .tint(QSymPalette.teal)
                    .foregroundStyle(QSymPalette.silver)
                    .accessibilityIdentifier("conversationOpening")
                Spacer()
            }
            .padding(QSymSpacing.l)
        case .ready(let conversation):
            VStack(spacing: 0) {
                timeline(conversation)
                composer
            }
        case .failed(let message, let retryable):
            VStack(spacing: QSymSpacing.s) {
                participantCard
                Text(message)
                    .foregroundStyle(QSymPalette.errorRed)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("conversationError")
                if retryable {
                    Button("Reintentar") { Task { await viewModel.run() } }
                        .buttonStyle(QSymPrimaryButtonStyle())
                        .accessibilityIdentifier("conversationRetryButton")
                }
                Spacer()
            }
            .padding(QSymSpacing.l)
        }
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

    private func timeline(_ conversation: ConversationID) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: QSymSpacing.s) {
                    participantCard
                    Text(conversation.rawValue)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(QSymPalette.silver.opacity(0.6))
                        .textSelection(.enabled)
                        .accessibilityIdentifier("conversationID")
                    if let notice = viewModel.storageNotice {
                        Text(notice)
                            .font(QSymTypography.caption)
                            .foregroundStyle(QSymPalette.errorRed)
                            .multilineTextAlignment(.center)
                            .accessibilityIdentifier("storageNotice")
                    }
                    if viewModel.hasOlder {
                        Button(viewModel.isLoadingOlder ? "Cargando…" : "Ver mensajes anteriores") { Task { await viewModel.loadOlder() } }
                            .font(QSymTypography.caption)
                            .disabled(viewModel.isLoadingOlder)
                            .accessibilityIdentifier("loadOlderButton")
                    }
                    if viewModel.items.isEmpty, viewModel.receiveStatus == .live {
                        Text("Todavía no hay mensajes.")
                            .font(QSymTypography.caption)
                            .foregroundStyle(QSymPalette.silver)
                            .accessibilityIdentifier("conversationEmpty")
                    }
                    ForEach(viewModel.items) { item in
                        MessageBubble(item: item, mine: item.senderID == viewModel.me) {
                            Task { await viewModel.retry(item.id) }
                        }
                        .id(item.id)
                    }
                    receiveStatusView
                }
                .padding(QSymSpacing.m)
            }
            .onChange(of: viewModel.items.last?.id) { _, last in
                guard let last else { return }
                withAnimation { proxy.scrollTo(last, anchor: .bottom) }
            }
        }
    }

    /// Estado de la recepción: sin conexión (se muestra la caché propia), poniéndose al día o
    /// problema de almacenamiento.
    @ViewBuilder
    private var receiveStatusView: some View {
        switch viewModel.receiveStatus {
        case .offline:
            Label("Sin conexión. Ves los mensajes guardados en el dispositivo; los nuevos se enviarán al volver la red.", systemImage: "wifi.slash")
                .font(QSymTypography.caption)
                .foregroundStyle(QSymPalette.silver)
                .accessibilityIdentifier("conversationOffline")
        case .catchingUp:
            ProgressView("Poniéndose al día…")
                .font(QSymTypography.caption)
                .tint(QSymPalette.teal)
                .foregroundStyle(QSymPalette.silver)
                .accessibilityIdentifier("conversationCatchingUp")
        case .storageProblem(let error):
            Text(error.errorDescription ?? "Problema de almacenamiento.")
                .font(QSymTypography.caption)
                .foregroundStyle(QSymPalette.errorRed)
                .accessibilityIdentifier("conversationStorageProblem")
        case .idle, .live:
            EmptyView()
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: QSymSpacing.xs) {
            if let error = viewModel.composeError {
                Text(error)
                    .font(QSymTypography.caption)
                    .foregroundStyle(QSymPalette.errorRed)
                    .accessibilityIdentifier("composeError")
            }
            HStack(alignment: .bottom, spacing: QSymSpacing.s) {
                TextField("Mensaje", text: $viewModel.draft, axis: .vertical)
                    .lineLimit(1...5)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("messageField")
                Button {
                    Task { await viewModel.send() }
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title)
                        .foregroundStyle(QSymPalette.teal)
                }
                .accessibilityLabel("Enviar")
                .accessibilityIdentifier("messageSendButton")
            }
        }
        .padding(QSymSpacing.s)
        .background(QSymPalette.midnightBlue.opacity(0.95))
    }
}

/// Burbuja provisional de un mensaje con su estado.
private struct MessageBubble: View {
    let item: TimelineItem
    let mine: Bool
    let retry: () -> Void

    var body: some View {
        HStack {
            if mine { Spacer(minLength: QSymSpacing.xl) }
            VStack(alignment: mine ? .trailing : .leading, spacing: 2) {
                Text(item.body)
                    .foregroundStyle(QSymPalette.white)
                    .padding(.horizontal, QSymSpacing.m)
                    .padding(.vertical, QSymSpacing.s)
                    .background(mine ? QSymPalette.teal.opacity(0.35) : QSymPalette.silver.opacity(0.18), in: .rect(cornerRadius: 14))
                    .textSelection(.enabled)
                    .accessibilityIdentifier(mine ? "messageSent" : "messageReceived")
                if mine { status }
            }
            if !mine { Spacer(minLength: QSymSpacing.xl) }
        }
    }

    @ViewBuilder
    private var status: some View {
        switch item.status {
        case .pending:
            Text("Enviando…")
                .font(.caption2)
                .foregroundStyle(QSymPalette.silver)
                .accessibilityIdentifier("messageStatusPending")
        case .sent:
            Text("Enviado")
                .font(.caption2)
                .foregroundStyle(QSymPalette.silver)
                .accessibilityIdentifier("messageStatusSent")
        case .failed(let error):
            HStack(spacing: QSymSpacing.xs) {
                Text("No enviado · \(error.errorDescription ?? "error")")
                    .font(.caption2)
                    .foregroundStyle(QSymPalette.errorRed)
                Button("Reintentar", action: retry)
                    .font(.caption2)
                    .accessibilityIdentifier("messageRetryButton")
            }
            .accessibilityIdentifier("messageStatusFailed")
        case .received:
            EmptyView()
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
