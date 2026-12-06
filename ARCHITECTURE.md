# Arquitectura de QSym

## Principios

1. **MVVM modular.** Las vistas SwiftUI solo leen estado de ViewModels `@Observable`. Los ViewModels solo hablan con protocolos.
2. **Backend sustituible.** El dominio, los contratos y la interfaz no conocen Firebase ni ningún otro SDK. Las implementaciones concretas viven en `QSymInfrastructure` y se inyectan desde la raíz de composición (`QSym/QSymApp.swift`).
3. **Swift 6 estricto.** Mínimo declarado: Swift 6.2 (`swift-tools-version: 6.2`). Probado en CI: Swift 6.3.3 con Xcode 26.6. Modo de lenguaje Swift 6 con comprobación completa de concurrencia: los modelos son `Sendable`, los contratos son `Sendable` y `async`, y el estado mutable compartido vive en `actor`s. Los ViewModels son `@MainActor`.
4. **Sin dependencias externas** en el Sprint 001-A.

## Módulos

| Módulo (target SPM) | Responsabilidad | Depende de |
| --- | --- | --- |
| `QSymCore` | Modelos de dominio (`UserProfile`, `Conversation`, `Message`, IDs tipados), `QSymError`, marca | — |
| `QSymIdentity` | Contrato `IdentityProviding`, `AuthenticationState`, `IdentitySession` | Core |
| `QSymMessaging` | Contratos `ConversationRepository` y `MessageRepository`, validación `MessageDraft` | Core |
| `QSymInfrastructure` | Implementaciones: `LocalIdentityProvider`, `InMemoryMessageStore`, `QSymEnvironment`, `BackendKind` | Core, Identity, Messaging |
| `QSymDesignSystem` | `QSymPalette`, contraste WCAG, espaciado, tipografía, `ProvisionalMark`, `QSymPrimaryButtonStyle`, `StatusBadge` | — (SwiftUI) |
| `QSymFeatures` | Pantallas y ViewModels (`WelcomeView`, `WelcomeViewModel`) | Core, Identity, Messaging, DesignSystem |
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

## Cómo se integrará Firebase

1. Añadir `firebase-ios-sdk` como dependencia **solo** del target `QSymInfrastructure`, o de un target nuevo `QSymFirebase`.
2. Implementar `FirebaseIdentityProvider: IdentityProviding` y `FirestoreMessageStore: ConversationRepository, MessageRepository`, traduciendo los tipos de Firebase a modelos de `QSymCore`.
3. Añadir `QSymEnvironment.firebase()` y activar `BackendKind.firebase`.
4. Inyectar la configuración (`GoogleService-Info.plist`) fuera del repositorio.

Ni `QSymFeatures`, ni `QSymCore`, ni los contratos necesitan cambios.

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
