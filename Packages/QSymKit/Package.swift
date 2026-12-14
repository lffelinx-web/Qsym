// swift-tools-version: 6.2
// QSymKit — módulos de dominio, contratos e interfaz de QSym.
// Firebase solo entra en QSymInfrastructure (y en sus pruebas). Firebase 13.2.0 exige
// Swift 6.2.3 o posterior (Xcode 26.2+); toolchain validado: Xcode 26.6 con Swift 6.3.3.

import PackageDescription

/// Versión de Firebase fijada de forma exacta para compilaciones reproducibles.
/// Las versiones transitivas quedan fijadas en Package.resolved (ver ARCHITECTURE.md).
let firebaseVersion: Version = "13.2.0"

/// Únicos productos de Firebase autorizados (Sprint 001-B1).
let firebaseProducts: [Target.Dependency] = [
    .product(name: "FirebaseCore", package: "firebase-ios-sdk"),
    .product(name: "FirebaseAuth", package: "firebase-ios-sdk"),
    .product(name: "FirebaseFirestore", package: "firebase-ios-sdk"),
]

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
    dependencies: [
        .package(url: "https://github.com/firebase/firebase-ios-sdk.git", exact: firebaseVersion),
    ],
    targets: [
        // Dominio puro: modelos y errores. Sin dependencias.
        .target(name: "QSymCore"),
        // Contratos de identidad.
        .target(name: "QSymIdentity", dependencies: ["QSymCore"]),
        // Contratos de mensajería (SPEC-001-C §3). Sin tipos de Firebase.
        .target(name: "QSymMessaging", dependencies: ["QSymCore", "QSymIdentity"]),
        // Implementaciones sustituibles de los contratos. Único módulo que conoce Firebase.
        .target(
            name: "QSymInfrastructure",
            dependencies: ["QSymCore", "QSymIdentity", "QSymMessaging"] + firebaseProducts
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
        .testTarget(name: "QSymMessagingTests", dependencies: ["QSymMessaging", "QSymIdentity"]),
        .testTarget(
            name: "QSymInfrastructureTests",
            dependencies: ["QSymInfrastructure", "QSymIdentity", "QSymMessaging", "QSymCore"] + firebaseProducts
        ),
        .testTarget(name: "QSymDesignSystemTests", dependencies: ["QSymDesignSystem"]),
        .testTarget(
            name: "QSymFeaturesTests",
            dependencies: ["QSymFeatures", "QSymIdentity", "QSymCore", "QSymMessaging"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
