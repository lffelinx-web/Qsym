# Arquitectura de QSym

## Principios

1. **MVVM modular.** Las vistas SwiftUI solo leen estado de ViewModels `@Observable`. Los ViewModels solo hablan con protocolos.
2. **Backend sustituible.** El dominio, los contratos y la interfaz no conocen Firebase ni ningún otro SDK. Las implementaciones concretas viven en `QSymInfrastructure` y se inyectan desde la raíz de composición (`QSym/QSymApp.swift`).
3. **Swift 6 estricto.** Mínimo declarado: Swift 6.2 (`swift-tools-version: 6.2`). Mínimo efectivo: **Swift 6.2.3**, que exige Firebase 13.2.0. Probado en CI: Swift 6.3.3 con Xcode 26.6. Modo de lenguaje Swift 6 con comprobación completa de concurrencia: los modelos son `Sendable`, los contratos son `Sendable` y `async`, y el estado mutable compartido vive en `actor`s. Los ViewModels son `@MainActor`.
4. **Dependencias externas mínimas:** solo `firebase-ios-sdk` 13.2.0 (FirebaseCore, FirebaseAuth y FirebaseFirestore), y solo en `QSymInfrastructure`, desde el Sprint 001-B1.

## Módulos

| Módulo (target SPM) | Responsabilidad | Depende de |
| --- | --- | --- |
| `QSymCore` | Modelos de dominio (`UserProfile`, IDs tipados `UserID` y `ConversationID`), `QSymError`, marca y contrato `ConnectivityChecking` | — |
| `QSymIdentity` | Contratos `IdentityProviding` e `IdentityRepository`. Dominio `QSymID`, `Username`, `DisplayName`, `IdentityProfile` y `QSymContactCode` | Core (y Security, para `SecRandomCopyBytes`) |
| `QSymMessaging` | Contratos de SPEC-001-C §3 (`ConversationRepository`, `MessageRepository`, `OutboxStore`, `MessageCache`) con errores tipados `MessagingError` y `MessagingStream`; dominio `DirectConversationID`, `MessageID` (ULID), `MessageBody` y orden canónico `MessageTimeline` | Core, Identity |
| `QSymInfrastructure` | Implementaciones: locales (`LocalIdentityProvider`, `InMemoryConversationRepository`, `InMemoryMessageRepository`) y Firebase (`FirebaseBootstrap`, `FirestoreConnectivityProbe`, `FirebaseAnonymousAuthGateway`, `FirestoreConversationRepository`, `FirestoreMessageRepository`), más la configuración de entornos (`BackendConfigurationResolver`) y `QSymEnvironment` | Core, Identity, Messaging, **Firebase 13.2.0** |
| `QSymDesignSystem` | `QSymPalette`, contraste WCAG, espaciado, tipografía, `ProvisionalMark`, `QSymPrimaryButtonStyle`, `StatusBadge` | — (SwiftUI) |
| `QSymFeatures` | Pantallas y ViewModels: identidad (`IdentityRootView`, `CreateIdentityView`, `ProfileView`, `IdentitySearchView`), conversaciones provisionales (`ConversationListView`, `ConversationView`), estado y `ConfigurationErrorView` | Core, Identity, Messaging, DesignSystem |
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
    func openDirectConversation(me: QSymID, with other: QSymID) async throws(MessagingError) -> DirectConversation
    func conversations(of me: QSymID) -> MessagingStream<[DirectConversation]>
}

public protocol MessageRepository: Sendable {
    func store(_ message: OutgoingMessage) async throws(MessagingError) -> StoreReceipt
    func page(in id: ConversationID, after: MessageCursor?, limit: Int) async throws(MessagingError) -> MessagePage
    func page(in id: ConversationID, before: MessageCursor?, limit: Int) async throws(MessagingError) -> MessagePage
    func live(in id: ConversationID, after: MessageCursor?) -> MessagingStream<[ServerMessage]>
}
```

Los contratos de mensajería son los de SPEC-001-C §3 (C0–C2). Ninguno expone tipos de un SDK.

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

## QSym Identity (Sprint 001-B2)

### Modelo

| Concepto | Tipo | Regla |
| --- | --- | --- |
| QSym ID | `QSymID` | 80 bits de `SecRandomCopyBytes` en 16 caracteres Crockford Base32. Permanente, independiente del UID de Firebase. Se muestra como `XXXX-XXXX-XXXX-XXXX` |
| Nombre de usuario | `Username` | NFKC, sin `@` inicial, minúsculas, solo ASCII `^[a-z][a-z0-9_]{2,19}$`, sin nombres reservados. Único |
| Nombre visible | `DisplayName` | 1–40 grafemas, espacios colapsados, sin caracteres de control ni bidireccionales. Admite emoji |
| Código QR | `QSymContactCode` | `qsym://id/<QSYMID>`: solo el ID público, sin tokens ni UID |

### Firestore

```
profiles/{qsymId}     { qsymId, username, displayName, createdAt }   get: con sesión · sin list
usernames/{username}  { qsymId }                                     get: con sesión · sin list
accounts/{uid}        { qsymId, createdAt }                          get: solo el propietario (privado)
```

La creación es **una transacción** (`FirebaseIdentityRepository.createIdentity`):

1. Inicia una sesión anónima solo si no existe ninguna.
2. Lee `accounts/{uid}`. Si ya existe, devuelve `alreadyHasIdentity` y no escribe nada.
3. Lee `usernames/{username}`. Si ya existe, devuelve `usernameTaken`.
4. Prueba hasta 5 QSym ID candidatos hasta encontrar uno sin perfil.
5. Escribe los tres documentos con `createdAt = serverTimestamp()`.
6. Al terminar, vuelve a leer el perfil desde el servidor.

Las reglas (`firebase/firestore.rules`) validan cada documento y su coherencia con los otros dos mediante `getAfter()`. Una transacción incompleta, manipulada o en carrera se rechaza entera.

### Flujo en la app (`IdentityViewModel`)

```
restoring ──► needsIdentity ──(crear)──► ready(perfil)
    │              ▲
    ├─► ready      └── solo si la restauración se resolvió: sin sesión, o sesión sin identidad
    ├─► unresolved (error transitorio): solo «Reintentar». Nunca se crea una identidad
    └─► incomplete (registro roto): no se crea otra; se pide soporte
```

No hay cierre de sesión: sin recuperación de cuentas, cerrar la sesión anónima destruiría la identidad.

### Pruebas alojadas

Firebase Auth guarda la sesión en el llavero, que en el simulador solo es accesible desde una app firmada. Por eso las pruebas de integración se ejecutan en `QSymIntegrationTests`, alojado en `QSymIntegrationHost`: una app mínima firmada en ad hoc, sin certificado y solo para el simulador.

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

El icono oficial es el **AppIcon V2** entregado por LF’AZ (`QSym_AppIcon_1024.png`, 1024×1024 RGB sin transparencia), sin modificaciones. La app lo muestra dentro de la interfaz con el recurso `QSymMark`, que es una copia idéntica.
