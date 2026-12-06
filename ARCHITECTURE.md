# Arquitectura de QSym

## Principios

1. **MVVM modular.** Las vistas SwiftUI solo leen estado de ViewModels `@Observable`. Los ViewModels solo hablan con protocolos.
2. **Backend sustituible.** El dominio, los contratos y la interfaz no conocen Firebase ni ningún otro SDK. Las implementaciones concretas viven en `QSymInfrastructure` y se inyectan desde la raíz de composición (`QSym/QSymApp.swift`).
3. **Swift 6 estricto.** Mínimo declarado: Swift 6.2 (`swift-tools-version: 6.2`). Probado en CI: Swift 6.3.3 con Xcode 26.6. Modo de lenguaje Swift 6 con comprobación completa de concurrencia: los modelos son `Sendable`, los contratos son `Sendable` y `async`, y el estado mutable compartido vive en `actor`s. Los ViewModels son `@MainActor`.
4. **Dependencias externas mínimas:** solo `firebase-ios-sdk` 13.2.0 (FirebaseCore, FirebaseAuth y FirebaseFirestore), y solo en `QSymInfrastructure`, desde el Sprint 001-B1.

## Módulos

| Módulo (target SPM) | Responsabilidad | Depende de |
| --- | --- | --- |
| `QSymCore` | Modelos de dominio (`UserProfile`, `Conversation`, `Message`, IDs tipados), `QSymError`, marca y contrato `ConnectivityChecking` | — |
| `QSymIdentity` | Contrato `IdentityProviding`, `AuthenticationState`, `IdentitySession` | Core |
| `QSymMessaging` | Contratos `ConversationRepository` y `MessageRepository`, validación `MessageDraft` | Core |
| `QSymInfrastructure` | Implementaciones: locales (`LocalIdentityProvider`, `InMemoryMessageStore`) y Firebase (`FirebaseBootstrap`, `FirestoreConnectivityProbe`, `FirebaseAnonymousAuthGateway`), más la configuración de entornos (`BackendConfigurationResolver`) y `QSymEnvironment` | Core, Identity, Messaging, **Firebase 13.2.0** |
| `QSymDesignSystem` | `QSymPalette`, contraste WCAG, espaciado, tipografía, `ProvisionalMark`, `QSymPrimaryButtonStyle`, `StatusBadge` | — (SwiftUI) |
| `QSymFeatures` | Pantallas y ViewModels (`WelcomeView`, `WelcomeViewModel`, `ConfigurationErrorView`) | Core, Identity, Messaging, DesignSystem |
| App `QSym` | Raíz de composición | Features, Infrastructure |

Los módulos llevan el prefijo `QSym` para evitar choques de nombres con SDK de terceros (por ejemplo, un futuro `FirebaseCore`).

```
                 ┌──────────────┐
                 │   App QSym   │  (composición)
                 └──┬────────┬──┘
                    │        │
          ┌─────────▼──┐  ┌──▼──────────────────┐
          │QSymFeatures│  │ QSymInfrastructure  │ ← Firebase vivirá aquí
          └─┬───┬───┬──┘  └──┬───────┬──────────┘
            │   │   │        │       │
   ┌────────▼┐ ┌▼───▼────────▼┐ ┌────▼─────────┐
   │DesignSys│ │ QSymIdentity │ │QSymMessaging │
   └─────────┘ └──────┬───────┘ └──────┬───────┘
                      └──────┬─────────┘
                        ┌────▼────┐
                        │QSymCore │
                        └─────────┘
```

Regla clave: **`QSymFeatures` nunca depende de `QSymInfrastructure`.** La CI lo refuerza con `scripts/ci/check-guardrails.sh`, que falla si aparece `import Firebase…` fuera de Infrastructure.

## Contratos

```swift
public protocol IdentityProviding: Sendable {
    func authenticationState() async -> AuthenticationState
    func signOut() async throws
}

public protocol ConversationRepository: Sendable {
    func conversations(for userID: UserID) async throws -> [Conversation]
}

public protocol MessageRepository: Sendable {
    func messages(in conversationID: ConversationID) async throws -> [Message]
    func send(_ draft: MessageDraft, from senderID: UserID, in conversationID: ConversationID) async throws -> Message
}
```

Son deliberadamente mínimos. Se ampliarán en sprints posteriores (inicio de sesión, flujos en tiempo real con `AsyncSequence`, paginación), siempre sin exponer tipos de un SDK.

## Firebase (Sprint 001-B1)

- **Versión:** `firebase-ios-sdk` **13.2.0**, fijada con `exact:`. Es la última estable a 2026-12-06 y exige Swift 6.2.3 o posterior (Xcode 26.2+). Es compatible con el toolchain validado.
- **Productos:** solo `FirebaseCore`, `FirebaseAuth` y `FirebaseFirestore`. La CI lo verifica con `swift package dump-package` (`check-dependencies.sh`) e inspeccionando el binario enlazado (`check-linked-sdks.sh`).
- **Resolución reproducible:** `QSym.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` está versionado. La CI resuelve con `-onlyUsePackageVersionsFromResolvedFile` y `-disableAutomaticPackageResolution`. Para actualizar dependencias de forma deliberada, ejecuta el workflow con `allow_package_update=true` y versiona el `Package.resolved` del artefacto.
- **Grafo de paquetes:** `Package.resolved` incluye todos los paquetes que declara `firebase-ios-sdk`, incluidos algunos que no se enlazan (por ejemplo, GoogleAppMeasurement). SwiftPM los descarga, pero no forman parte de la app.
- **Encapsulación:** los tipos de Firebase (`Auth`, `Firestore`, el UID) no salen de `QSymInfrastructure`. Features recibe protocolos (`IdentityProviding`, `ConnectivityChecking`).
- **Swift 6:** Firebase se importa con `@preconcurrency`. `FirebaseServices` y los adaptadores son `@unchecked Sendable`, porque son inmutables y envuelven objetos que Firebase documenta como seguros entre hilos.

### Entornos

```
QSYM_BACKEND ──► BackendConfigurationResolver ──► BackendEnvironment
                                                   ├─ .local    → QSymEnvironment.local()
                                                   ├─ .emulator → FirebaseBootstrap (demo-*, sin SSL, caché en memoria)
                                                   └─ .remote   → FirebaseBootstrap (GoogleService-Info.plist validado)
                     error ─────────────────────────► ConfigurationErrorView (sin conexión simulada)
```

En los entornos Firebase del Sprint 001-B1:

- La identidad es `PendingIdentityProvider`: sin sesión QSym, y el cierre de sesión no está disponible.
- La mensajería es `UnavailableMessageStore`: falla de forma explícita.
- La conectividad es `FirestoreConnectivityProbe`: lee del servidor, y la respuesta «permiso denegado» de las reglas cuenta como servidor alcanzable.

La identidad QSym (QSym ID, perfil, nombre de usuario) llega en el 001-B2.

Guía de configuración: [docs/FIREBASE-SETUP.md](docs/FIREBASE-SETUP.md).

## Proyecto Xcode

- `QSym.xcodeproj` usa un grupo sincronizado con el sistema de archivos (formato de objeto 77), así que los archivos nuevos en `QSym/` se incluyen sin editar el proyecto.
- `Packages/QSymKit` es un paquete local referenciado por el proyecto.
- El esquema compartido `QSym` compila la app y ejecuta las pruebas de los seis módulos.
- Info.plist generado (`GENERATE_INFOPLIST_FILE`). Bundle ID `com.lfaz.qsym`, versión 0.1.0 (1), solo iPhone y en vertical.

## Identidad visual

| Token | Hex | Uso |
| --- | --- | --- |
| Midnight Blue | `#0B1D3B` | Fondo principal |
| Teal | `#00A7C6` | Acento, botón principal, lema |
| Silver | `#C8D1E0` | Texto secundario |
| White | `#FFFFFF` | Texto principal |

Las pruebas verifican que Teal, Silver y White sobre Midnight Blue, y Midnight Blue sobre Teal, cumplen el contraste WCAG AA (≥ 4,5:1).

El icono es un **recurso provisional** (recuadro discontinuo con el texto «QSym PROVISIONAL»). No reinterpreta el icono oficial y se sustituirá cuando esté disponible el archivo definitivo.
