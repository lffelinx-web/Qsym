import QSymFeatures
import QSymInfrastructure
import SwiftUI

/// Raíz de composición: el único lugar que conoce implementaciones concretas.
///
/// El backend lo fija la compilación (`BuildBackendPolicy`); en Debug puede elegirse con
/// `QSYM_BACKEND`. Si la configuración falla se muestra el error; no hay alternativa simulada.
/// Las compilaciones internas de diagnóstico (`QSymDiagnostics=YES`, fase F0) abren la
/// pantalla de diagnóstico en lugar del flujo de identidad.
@main
struct QSymApp: App {
    private enum Root {
        case ready(identity: IdentityViewModel, status: WelcomeViewModel, environment: QSymEnvironment)
        case diagnostics(DiagnosticsViewModel)
        case configurationError(String)
    }

    @State private var root: Root

    init() {
        do {
            let environment = try QSymEnvironment.fromProcess()
            let info = Bundle.main.infoDictionary
            if DiagnosticsGate.isEnabled(infoDictionary: info, environment: ProcessInfo.processInfo.environment) {
                _root = State(initialValue: .diagnostics(
                    DiagnosticsViewModel(diagnostics: environment.diagnostics, version: DiagnosticsViewModel.version(from: info))
                ))
            } else {
                _root = State(
                    initialValue: .ready(
                        identity: IdentityViewModel(repository: environment.identityRepository),
                        status: WelcomeViewModel(
                            identity: environment.identity,
                            backendName: environment.backendDescription,
                            connectivity: environment.connectivity
                        ),
                        environment: environment
                    )
                )
            }
        } catch {
            _root = State(initialValue: .configurationError(error.errorDescription ?? String(describing: error)))
        }
    }

    var body: some Scene {
        WindowGroup {
            Group {
                switch root {
                case .ready(let identity, let status, let environment):
                    IdentityRootView(
                        viewModel: identity,
                        status: status,
                        makeConversations: { profile in
                            ConversationsContext(
                                me: profile,
                                conversations: environment.conversations,
                                messaging: environment.messaging.session(for: profile.qsymID),
                                identities: environment.identityRepository
                            )
                        }
                    ) {
                        IdentitySearchViewModel(repository: environment.identityRepository)
                    }
                case .diagnostics(let model):
                    DiagnosticsView(model: model)
                case .configurationError(let message):
                    ConfigurationErrorView(message: message)
                }
            }
            .preferredColorScheme(.dark)
        }
    }
}
