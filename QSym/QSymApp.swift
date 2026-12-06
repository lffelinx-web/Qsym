import QSymFeatures
import QSymInfrastructure
import SwiftUI

/// Raíz de composición: el único lugar que conoce implementaciones concretas.
///
/// El backend se elige con la variable de entorno `QSYM_BACKEND` (`local`, `emulator`
/// o `remote`). Si la configuración falla se muestra el error; no hay alternativa simulada.
@main
struct QSymApp: App {
    private enum Root {
        case ready(WelcomeViewModel)
        case configurationError(String)
    }

    @State private var root: Root

    init() {
        do {
            let environment = try QSymEnvironment.fromProcess()
            _root = State(
                initialValue: .ready(
                    WelcomeViewModel(
                        identity: environment.identity,
                        backendName: environment.backendDescription,
                        connectivity: environment.connectivity
                    )
                )
            )
        } catch {
            _root = State(initialValue: .configurationError(error.errorDescription ?? String(describing: error)))
        }
    }

    var body: some Scene {
        WindowGroup {
            Group {
                switch root {
                case .ready(let welcome):
                    WelcomeView(viewModel: welcome)
                case .configurationError(let message):
                    ConfigurationErrorView(message: message)
                }
            }
            .preferredColorScheme(.dark)
        }
    }
}
