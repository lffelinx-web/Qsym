import QSymDesignSystem
import QSymIdentity
import SwiftUI

/// Búsqueda exacta por @usuario o QSym ID. No hay listados ni búsquedas parciales.
struct IdentitySearchView: View {
    // @State: el ViewModel sobrevive a los redibujados de la vista padre.
    @State private var viewModel: IdentitySearchViewModel
    /// Conversaciones de la identidad activa (C1): habilita «Enviar mensaje» en el resultado.
    private let conversations: ConversationsContext?

    init(viewModel: IdentitySearchViewModel, conversations: ConversationsContext? = nil) {
        _viewModel = State(initialValue: viewModel)
        self.conversations = conversations
    }

    var body: some View {
        ZStack {
            QSymPalette.midnightBlue.ignoresSafeArea()
            ScrollView {
                VStack(spacing: QSymSpacing.m) {
                    QSymField(
                        "Usuario o QSym ID",
                        prompt: "@usuario o XXXX-XXXX-XXXX-XXXX",
                        text: $viewModel.query,
                        message: "Búsqueda exacta: escribe el nombre completo o el ID.",
                        identifier: "searchField"
                    )
                    .onSubmit { Task { await viewModel.search() } }

                    Button("Buscar") { Task { await viewModel.search() } }
                        .buttonStyle(QSymPrimaryButtonStyle())
                        .accessibilityIdentifier("searchSubmitButton")
                        .disabled(viewModel.query.trimmingCharacters(in: .whitespaces).isEmpty || viewModel.outcome == .searching)

                    result
                }
                .padding(QSymSpacing.l)
            }
        }
        .navigationTitle("Buscar")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private var result: some View {
        switch viewModel.outcome {
        case .idle:
            EmptyView()
        case .searching:
            ProgressView().tint(QSymPalette.teal)
        case .found(let profile):
            QSymCard {
                Text(profile.displayName.rawValue)
                    .font(QSymTypography.title)
                    .foregroundStyle(QSymPalette.white)
                Text(profile.username.handle)
                    .foregroundStyle(QSymPalette.teal)
                Text(profile.qsymID.formatted)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(QSymPalette.silver)
                    .textSelection(.enabled)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("searchResult")
            messageAction(for: profile)
        case .notFound:
            Text("No existe ninguna identidad con ese usuario o ID.")
                .foregroundStyle(QSymPalette.silver)
                .accessibilityIdentifier("searchNotFound")
        case .invalid(let message), .failed(let message):
            Text(message)
                .foregroundStyle(QSymPalette.errorRed)
        }
    }

    /// «Enviar mensaje»: abre (o crea) la conversación directa. En C1 todavía no se envían mensajes.
    @ViewBuilder
    private func messageAction(for profile: IdentityProfile) -> some View {
        if let conversations {
            if conversations.canMessage(profile) {
                NavigationLink {
                    ConversationView(viewModel: conversations.makeConversation(with: profile))
                } label: {
                    Label("Enviar mensaje", systemImage: "bubble.left")
                }
                .buttonStyle(QSymPrimaryButtonStyle())
                .accessibilityIdentifier("sendMessageButton")
            } else {
                Text("Es tu propia identidad.")
                    .font(QSymTypography.caption)
                    .foregroundStyle(QSymPalette.silver)
                    .accessibilityIdentifier("searchResultIsSelf")
            }
        }
    }
}
