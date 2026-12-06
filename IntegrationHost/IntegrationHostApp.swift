import SwiftUI

/// App anfitriona mínima para las pruebas de integración.
///
/// Existe solo para que el bundle `QSymIntegrationTests` se ejecute dentro de un
/// proceso de app firmado (ad hoc, sin certificado) con acceso al llavero del
/// simulador, que Firebase Auth necesita para persistir la sesión. No enlaza
/// ningún módulo de QSym ni de Firebase y no se distribuye.
@main
struct IntegrationHostApp: App {
    var body: some Scene {
        WindowGroup {
            Text("QSym · Integration Host")
        }
    }
}
