// swift-tools-version: 6.2
// QSymKit — módulos de dominio, contratos e interfaz de QSym.
// Ningún módulo depende de SDK de terceros (Firebase incluido).

import PackageDescription

let package = Package(
    name: "QSymKit",
    platforms: [.iOS(.v26)],
    products: [
        .library(name: "QSymCore", targets: ["QSymCore"]),
        .library(name: "QSymIdentity", targets: ["QSymIdentity"]),
        .library(name: "QSymMessaging", targets: ["QSymMessaging"]),
        .library(name: "QSymInfrastructure", targets: ["QSymInfrastructure"]),
        .library(name: "QSymDesignSystem", targets: ["QSymDesignSystem"]),
        .library(name: "QSymFeatures", targets: ["QSymFeatures"]),
    ],
    targets: [
        // Dominio puro: modelos y errores. Sin dependencias.
        .target(name: "QSymCore"),
        // Contratos de identidad (sin autenticación real en 001-A).
        .target(name: "QSymIdentity", dependencies: ["QSymCore"]),
        // Contratos de mensajería (sin mensajería real en 001-A).
        .target(name: "QSymMessaging", dependencies: ["QSymCore"]),
        // Implementaciones sustituibles de los contratos. Aquí vivirá Firebase.
        .target(
            name: "QSymInfrastructure",
            dependencies: ["QSymCore", "QSymIdentity", "QSymMessaging"]
        ),
        // Paleta, tipografía y componentes visuales desacoplados.
        .target(name: "QSymDesignSystem"),
        // Pantallas y ViewModels. Solo dependen de contratos, nunca de Infrastructure.
        .target(
            name: "QSymFeatures",
            dependencies: ["QSymCore", "QSymIdentity", "QSymMessaging", "QSymDesignSystem"]
        ),

        .testTarget(name: "QSymCoreTests", dependencies: ["QSymCore"]),
        .testTarget(name: "QSymIdentityTests", dependencies: ["QSymIdentity"]),
        .testTarget(name: "QSymMessagingTests", dependencies: ["QSymMessaging"]),
        .testTarget(
            name: "QSymInfrastructureTests",
            dependencies: ["QSymInfrastructure", "QSymIdentity", "QSymMessaging", "QSymCore"]
        ),
        .testTarget(name: "QSymDesignSystemTests", dependencies: ["QSymDesignSystem"]),
        .testTarget(
            name: "QSymFeaturesTests",
            dependencies: ["QSymFeatures", "QSymIdentity", "QSymCore"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
