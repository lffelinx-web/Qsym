# Changelog

Formato basado en [Keep a Changelog](https://keepachangelog.com/es-ES/1.1.0/). Versionado [SemVer](https://semver.org/lang/es/).

## [Unreleased]

### Añadido — Sprint 001-B1 (integración de infraestructura)
- `firebase-ios-sdk` 13.2.0 (exacto): FirebaseCore, FirebaseAuth y FirebaseFirestore, solo en `QSymInfrastructure`.
- `Package.resolved` versionado. La CI resuelve solo desde él (`allow_package_update` para actualizarlo de forma deliberada).
- Entornos `local`, `emulator` (solo `demo-*`) y `remote` (`GoogleService-Info.plist` validado), seleccionables con `QSYM_BACKEND`.
- Pantalla `ConfigurationErrorView`: los errores de configuración se muestran y no hay conexión simulada.
- `FirestoreConnectivityProbe` (conectividad real) y contrato `ConnectivityChecking` en Core.
- `FirebaseAnonymousAuthGateway`: primitiva interna. El UID de Firebase no sale de Infrastructure.
- Firebase Emulator Suite (`firebase.json`, `.firebaserc`) y reglas de Firestore con denegación total.
- `QSymIntegrationHost` y `QSymIntegrationTests`: pruebas de integración alojadas (Firebase Auth necesita el llavero).
- CI: verificación de dependencias autorizadas, inspección de los SDK enlazados, guardrails de reglas, proveedores y claves, pruebas con emulador y fallo si hay pruebas omitidas.
- `docs/FIREBASE-SETUP.md`.

### Cambiado
- `BackendKind.isAvailable` pasa a ser `requiresConfiguration`. Se actualiza la prueba correspondiente del 001-A.
- La pantalla inicial muestra el estado real de la conexión en los entornos Firebase.

## [0.1.0-sprint-001-a] — 2026-12-06

### Añadido — Sprint 001-A (Fundación)
- Proyecto Xcode `QSym.xcodeproj` (iOS 26, Swift 6, bundle ID `com.lfaz.qsym`, versión 0.1.0).
- Paquete SPM `QSymKit` con los módulos Core, Identity, Messaging, Infrastructure, DesignSystem y Features.
- Contratos `IdentityProviding`, `ConversationRepository` y `MessageRepository`, más implementaciones locales en memoria.
- Pantalla inicial provisional con la paleta QSym y un icono provisional.
- Pruebas unitarias con Swift Testing en los seis módulos.
- Workflow de GitHub Actions: verificación del toolchain, guardrails, resolución de dependencias, compilación en simulador, pruebas y artefactos.
- Documentación: README, ARCHITECTURE, ROADMAP, SECURITY, CHANGELOG e informe del sprint.

### Corregido
- Erratas en la descripción del repositorio y en el README inicial.
- La descripción del repositorio pasa a ser «Quantum Symmetry — Connected by Design».

### Documentado
- Se separa la versión mínima declarada de Swift (6.2) de la versión probada en la CI (6.3.3 con Xcode 26.6).
