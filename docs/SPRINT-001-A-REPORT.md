# Informe — Sprint 001-A · Fundación del proyecto

| Campo | Valor |
| --- | --- |
| Proyecto | QSym (Quantum Symmetry) · *Connected by Design* |
| Rama | `sprint/001-a-foundation` |
| Commit validado | `26bf023` |
| Ejecución de CI | [#47600991274](https://github.com/lffelinx-web/Qsym/actions/runs/47600991274): **success** |
| Fecha | 2026-12-06 |
| Estado propuesto | **Listo para aprobación.** No se inicia el 001-B sin aprobación. |

## 1. Evidencia de validación

Todos los pasos del workflow `CI` terminaron con éxito en el ejecutor estándar `macos-26` (imagen 20261130, macOS 26.7.2):

| Paso | Resultado | Evidencia |
| --- | --- | --- |
| Verificar Xcode y Swift | ✅ | Xcode 26.6 (17F113) · Swift 6.3.3 · «toolchain compatible» |
| Guardrails | ✅ | «sin credenciales versionadas ni Firebase fuera de Infrastructure» |
| Resolver dependencias | ✅ | «resolved source packages: QSymKit» |
| Compilar para simulador | ✅ | `** BUILD SUCCEEDED **`, sin firma (`CODE_SIGNING_ALLOWED=NO`) |
| Pruebas unitarias | ✅ | `** TEST SUCCEEDED **`: 21/21 pruebas (25 ejecuciones con parámetros), 0 fallos, 0 omitidas |
| Registro de resultados | ✅ | Resumen en la ejecución y artefacto `qsym-ci-47600991274-1` (logs y `.xcresult`, 30 días) |

Destino de pruebas: iPhone 17 Pro, iOS 26.5 (simulador, arm64).

## 2. Componentes implementados

- **Proyecto Xcode** `QSym.xcodeproj`: target `QSym`, esquema compartido, iOS 26.0, modo de lenguaje Swift 6, bundle ID `com.lfaz.qsym`, versión 0.1.0 (1).
- **Paquete SPM** `Packages/QSymKit` (tools 6.2) con seis módulos independientes:
  - `QSymCore`: IDs tipados, `UserProfile`, `Conversation`, `Message`, `DeliveryStatus`, `QSymError` y `QSymBrand`.
  - `QSymIdentity`: contrato `IdentityProviding`, `AuthenticationState` e `IdentitySession`.
  - `QSymMessaging`: contratos `ConversationRepository` y `MessageRepository`, y validación `MessageDraft`.
  - `QSymInfrastructure`: `LocalIdentityProvider` (actor), `InMemoryMessageStore` (actor), `QSymEnvironment` y `BackendKind` (Firebase previsto, deshabilitado).
  - `QSymDesignSystem`: paleta, cálculo de contraste WCAG, espaciado, tipografía, `ProvisionalMark`, `QSymPrimaryButtonStyle` y `StatusBadge`.
  - `QSymFeatures`: `WelcomeView` y `WelcomeViewModel` (`@MainActor @Observable`).
- **Pantalla inicial provisional**: fondo Midnight Blue, marca provisional, «QSym / Quantum Symmetry / Connected by Design», estado del backend y de la identidad, y el botón «Comenzar» deshabilitado.
- **Icono provisional**: recuadro discontinuo con el texto «QSym PROVISIONAL». No reinterpreta el icono oficial.
- **CI**: `.github/workflows/ci.yml` y `scripts/ci/*.sh`. Permisos `contents: read`, acciones fijadas por SHA, `persist-credentials: false`, sin secretos y sin `pull_request_target`.
- **Documentación**: README, ARCHITECTURE, ROADMAP, SECURITY, CHANGELOG y este informe.

## 3. Pruebas aprobadas (21)

| Suite | Pruebas |
| --- | --- |
| Core (4) | lema oficial · igualdad de IDs · codificación de `Message` · estados de entrega |
| Identity (2) | `signedOut` sin sesión · `signedIn` expone la sesión |
| MessageDraft (3) | recorte de espacios · rechazo de vacíos (3 casos) · límite de 4 096 caracteres |
| Infrastructure (5) | entorno local y Firebase no disponible · `signOut` · orden de envío y reordenación · rechazo de no participantes · `notFound` |
| DesignSystem (4) | valores de la paleta · descomposición RGB · contraste AA de Teal, Silver y White sobre Midnight (3 casos) · contraste del botón |
| WelcomeViewModel (3) | estado inicial · sin sesión · con sesión |

## 4. Pruebas pendientes

- Pruebas de interfaz (XCUITest) e instantáneas de la pantalla inicial.
- Medición de cobertura de código en la CI.
- Compilación y ejecución en un **dispositivo físico** (requiere equipo de desarrollo; fuera del alcance).
- Revisión visual humana de la pantalla en el simulador. La CI compila y prueba la lógica, pero no captura la interfaz.
- Pruebas de contrato contra Firebase (cuando exista la implementación).

## 5. Errores

- **CI:** ninguno. La primera ejecución pasó todos los pasos.
- **Incidencia de entorno (resuelta, no afecta al repositorio):** el primer `git push` desde la estación de trabajo se rechazó (403) porque Git Credential Manager tenía guardada otra cuenta de GitHub. Se configuró **solo en el clon local** `gh auth git-credential` con la cuenta propietaria.
- **Avisos de compilación:** solo `appintentsmetadataprocessor: Metadata extraction skipped`, informativo porque la app no usa AppIntents. Ningún aviso del compilador Swift.

## 6. Limitaciones y desviaciones

- **Versión de Swift:** el requisito es Swift 6.2. Xcode 26.6, el predeterminado de la imagen `macos-26`, incluye **Swift 6.3.3**. El paquete declara `swift-tools-version: 6.2` y la CI exige como mínimo 6.2, así que el código es compatible con 6.2. Para compilar exactamente con 6.2.x habría que fijar un Xcode 26.0–26.3 (disponibles en la imagen). **Se pide decisión.**
- **Sin Mac local:** el proyecto se escribió y validó exclusivamente a través de la CI. No se ha abierto en Xcode de forma interactiva.
- **`project.pbxproj` escrito a mano** (formato 77 con grupo sincronizado). Xcode puede reformatearlo la primera vez que se abra; es normal.
- **Firma:** `DEVELOPMENT_TEAM` vacío. No se puede instalar en un dispositivo sin configuración local.
- **Isocaus, revisión técnica (solo lectura):** su interfaz (`IsocausApp.swift`, `IdentityDevelopmentView.swift`) está acoplada a `CryptoCore`, Keychain y la validación física, y no contiene componentes visuales desacoplados. **No se reutilizó ningún código ni recurso de Isocaus**, tampoco su icono. La línea visual se trasladó solo mediante la paleta aprobada. Isocaus no se modificó.
- **Contratos mínimos:** no hay inicio de sesión, flujos en tiempo real ni paginación. Se definirán en sprints posteriores.
- **Descripción del repositorio:** dice «Connect by Design». El lema oficial es «Connected by Design». **Se pide confirmación para alinearla.**

## 7. Restricciones respetadas

Sin mensajería real · sin autenticación real · sin criptografía personalizada · sin notificaciones push · sin servicios de pago · sin credenciales publicadas · sin distribución por TestFlight · Isocaus sin modificar · 001-B no iniciado.

## 8. Decisiones pendientes para LF’AZ

1. Aprobar el Sprint 001-A e integrar la rama en `main`.
2. Mantener Xcode 26.6 / Swift 6.3.3 o fijar un Xcode con Swift 6.2.x.
3. Alinear la descripción del repositorio con «Connected by Design».
4. Entregar el icono oficial.
5. Definir el alcance del Sprint 001-B.
