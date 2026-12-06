import QSymFeatures
import QSymInfrastructure
import SwiftUI

/// Raíz de composición: el único lugar que conoce implementaciones concretas.
@main
struct QSymApp: App {
    @State private var welcome: WelcomeViewModel

    init() {
        let environment = QSymEnvironment.local()
        _welcome = State(
            initialValue: WelcomeViewModel(
                identity: environment.identity,
                backendName: environment.backend.displayName
            )
        )
    }

    var body: some Scene {
        WindowGroup {
            WelcomeView(viewModel: welcome)
                .preferredColorScheme(.dark)
        }
    }
}
