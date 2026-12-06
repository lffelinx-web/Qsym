import QSymCore
import QSymDesignSystem
import SwiftUI

/// Pantalla de diagnóstico (F0). Solo existe en compilaciones internas de diagnóstico.
public struct DiagnosticsView: View {
    @State private var model: DiagnosticsViewModel

    public init(model: DiagnosticsViewModel) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        ZStack {
            QSymPalette.midnightBlue.ignoresSafeArea()
            ScrollView {
                VStack(spacing: QSymSpacing.m) {
                    QSymMark(size: 72)
                    Text("QSym · Diagnóstico")
                        .font(QSymTypography.title)
                        .foregroundStyle(QSymPalette.white)
                        .accessibilityIdentifier("diagnosticsTitle")
                    Text("Compilación interna. Comprueba la conexión y la sesión; no crea ni modifica datos en Firestore.")
                        .font(QSymTypography.caption)
                        .foregroundStyle(QSymPalette.silver)
                        .multilineTextAlignment(.center)

                    QSymCard {
                        VStack(alignment: .leading, spacing: QSymSpacing.m) {
                            if model.rows.isEmpty {
                                ProgressView().tint(QSymPalette.teal).frame(maxWidth: .infinity)
                            }
                            ForEach(model.rows) { row in
                                DiagnosticsRowView(row: row)
                            }
                            if let id = model.sessionIdentifier {
                                Divider().overlay(QSymPalette.silver.opacity(0.3))
                                DiagnosticsRowView(row: .init(id: "diagSessionID", title: "Identificador de sesión (parcial)",
                                                              value: id.masked, detail: nil, tone: .neutral))
                                DiagnosticsRowView(row: .init(id: "diagFingerprint", title: "Huella de sesión",
                                                              value: id.fingerprint,
                                                              detail: "Debe coincidir tras cerrar la app o reiniciar el iPhone.", tone: .neutral))
                            }
                        }
                    }

                    if let error = model.sessionError {
                        Text(error).font(QSymTypography.caption).foregroundStyle(QSymPalette.errorRed)
                            .accessibilityIdentifier("diagSessionError")
                    }

                    Button {
                        Task { await model.refresh() }
                    } label: {
                        Label(model.isChecking ? "Comprobando…" : "Reintentar conexión", systemImage: "arrow.clockwise")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(QSymPrimaryButtonStyle())
                    .disabled(model.isChecking)
                    .accessibilityIdentifier("diagRetryButton")

                    if model.canStartSession {
                        Button {
                            Task { await model.startAnonymousSession() }
                        } label: {
                            Text(model.isStartingSession ? "Creando sesión…" : "Iniciar sesión anónima")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(QSymPalette.teal)
                        .disabled(model.isStartingSession)
                        .accessibilityIdentifier("diagStartSessionButton")
                        Text("Crea una cuenta anónima en Firebase Authentication. No escribe en Firestore.")
                            .font(QSymTypography.caption)
                            .foregroundStyle(QSymPalette.silver.opacity(0.8))
                            .multilineTextAlignment(.center)
                    }

                    if let date = model.snapshot?.checkedAt {
                        Text("Última comprobación: \(date.formatted(date: .omitted, time: .standard))")
                            .font(QSymTypography.caption)
                            .foregroundStyle(QSymPalette.silver.opacity(0.7))
                    }
                }
                .padding(QSymSpacing.l)
            }
        }
        .task { await model.refresh() }
    }
}

private struct DiagnosticsRowView: View {
    let row: DiagnosticsViewModel.Row

    var body: some View {
        HStack(alignment: .top, spacing: QSymSpacing.s) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: QSymSpacing.xs) {
                Text(row.title).font(QSymTypography.caption).foregroundStyle(QSymPalette.silver)
                Text(row.value).font(QSymTypography.body).foregroundStyle(QSymPalette.white)
                    .accessibilityIdentifier(row.id)
                if let detail = row.detail {
                    Text(detail).font(QSymTypography.caption).foregroundStyle(QSymPalette.silver.opacity(0.8))
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var symbol: String {
        switch row.tone {
        case .ok: "checkmark.circle.fill"
        case .warning: "exclamationmark.circle"
        case .error: "xmark.octagon.fill"
        case .neutral: "info.circle"
        }
    }

    private var color: Color {
        switch row.tone {
        case .ok: QSymPalette.teal
        case .warning: QSymPalette.silver
        case .error: QSymPalette.errorRed
        case .neutral: QSymPalette.silver
        }
    }
}
