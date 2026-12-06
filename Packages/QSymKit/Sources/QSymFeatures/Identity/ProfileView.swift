import QSymDesignSystem
import QSymIdentity
import SwiftUI

/// Perfil propio: nombre visible, @usuario, QSym ID y código QR personal.
struct ProfileView: View {
    let profile: IdentityProfile
    let status: WelcomeViewModel
    let makeSearch: () -> IdentitySearchViewModel

    var body: some View {
        ScrollView {
            VStack(spacing: QSymSpacing.l) {
                VStack(spacing: QSymSpacing.xs) {
                    QSymMark(size: 64)
                    Text(profile.displayName.rawValue)
                        .font(QSymTypography.display)
                        .foregroundStyle(QSymPalette.white)
                        .multilineTextAlignment(.center)
                    Text(profile.username.handle)
                        .font(QSymTypography.title)
                        .foregroundStyle(QSymPalette.teal)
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
                        .accessibilityLabel(Text("QSym ID \(profile.qsymID.formatted)"))
                }

                VStack(spacing: QSymSpacing.s) {
                    QRCodeView(payload: QSymContactCode(qsymID: profile.qsymID).payload)
                        .frame(maxWidth: 240)
                    Text("Tu código personal solo contiene tu QSym ID público.")
                        .font(QSymTypography.caption)
                        .foregroundStyle(QSymPalette.silver)
                }

                NavigationLink {
                    IdentitySearchView(viewModel: makeSearch())
                } label: {
                    Label("Buscar una identidad", systemImage: "magnifyingglass")
                }
                .buttonStyle(QSymPrimaryButtonStyle())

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
