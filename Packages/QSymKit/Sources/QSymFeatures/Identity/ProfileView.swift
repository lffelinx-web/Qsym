import QSymDesignSystem
import QSymIdentity
import SwiftUI

/// Perfil propio: nombre visible, @usuario, QSym ID y código QR personal.
struct ProfileView: View {
    let profile: IdentityProfile
    let isConfirmedWithServer: Bool
    let status: WelcomeViewModel
    let makeSearch: () -> IdentitySearchViewModel
    /// Conversaciones de la identidad activa (C1). `nil` si el entorno no las ofrece.
    let conversations: ConversationsContext?
    let reconnect: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: QSymSpacing.l) {
                if !isConfirmedWithServer {
                    QSymCard {
                        Label("Sin conexión con el servidor", systemImage: "wifi.slash")
                            .font(QSymTypography.caption.weight(.semibold))
                            .foregroundStyle(QSymPalette.white)
                        Text("Mostramos tu identidad guardada en este dispositivo. Se confirmará al recuperar la conexión.")
                            .font(QSymTypography.caption)
                            .foregroundStyle(QSymPalette.silver)
                        Button("Reintentar conexión", action: reconnect)
                            .font(QSymTypography.caption.weight(.semibold))
                            .accessibilityIdentifier("reconnectButton")
                    }
                    .accessibilityIdentifier("offlineBanner")
                }

                VStack(spacing: QSymSpacing.xs) {
                    QSymMark(size: 64)
                    Text(profile.displayName.rawValue)
                        .font(QSymTypography.display)
                        .foregroundStyle(QSymPalette.white)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("profileDisplayName")
                    Text(profile.username.handle)
                        .font(QSymTypography.title)
                        .foregroundStyle(QSymPalette.teal)
                        .accessibilityIdentifier("profileUsername")
                }
                .padding(.top, QSymSpacing.m)

                QSymCard {
                    Text("QSym ID")
                        .font(QSymTypography.caption.weight(.semibold))
                        .foregroundStyle(QSymPalette.silver)
                    Text(profile.qsymID.formatted)
                        .font(.system(.title3, design: .monospaced).weight(.semibold))
                        .foregroundStyle(QSymPalette.white)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("profileQSymID")
                }

                VStack(spacing: QSymSpacing.s) {
                    QRCodeView(payload: QSymContactCode(qsymID: profile.qsymID).payload)
                        .frame(maxWidth: 240)
                        .accessibilityIdentifier("profileQRCode")
                    Text("Tu código personal solo contiene tu QSym ID público.")
                        .font(QSymTypography.caption)
                        .foregroundStyle(QSymPalette.silver)
                }

                NavigationLink {
                    IdentitySearchView(viewModel: makeSearch(), conversations: conversations)
                } label: {
                    Label("Buscar una identidad", systemImage: "magnifyingglass")
                }
                .buttonStyle(QSymPrimaryButtonStyle())
                .accessibilityIdentifier("openSearchButton")

                if let conversations {
                    NavigationLink {
                        ConversationListView(context: conversations)
                    } label: {
                        Label("Conversaciones", systemImage: "bubble.left.and.bubble.right")
                    }
                    .buttonStyle(QSymPrimaryButtonStyle())
                    .accessibilityIdentifier("openConversationsButton")
                }

                QSymCard {
                    Label("Identidad vinculada a este dispositivo", systemImage: "lock.shield")
                        .font(QSymTypography.caption.weight(.semibold))
                        .foregroundStyle(QSymPalette.white)
                    Text("Todavía no existe recuperación de cuentas. Por eso QSym no ofrece cerrar sesión: si lo hicieras, perderías esta identidad para siempre.")
                        .font(QSymTypography.caption)
                        .foregroundStyle(QSymPalette.silver)
                }

                ServiceStatusView(status: status)
            }
            .padding(.horizontal, QSymSpacing.l)
            .padding(.bottom, QSymSpacing.l)
        }
        .navigationTitle("Mi identidad")
        .navigationBarTitleDisplayMode(.inline)
    }
}
