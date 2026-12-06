# Informe — Sprint 001-A · Fundación del proyecto

| Campo | Valor |
| --- | --- |
| Proyecto | QSym (Quantum Symmetry) · *Connected by Design* |
| Rama | `sprint/001-a-foundation` |
| Último commit de código validado | `567482c118fa7f7913ba9725061b1f62552a252e` |
| Ejecuciones de CI | [#47600991274](https://github.com/lffelinx-web/Qsym/actions/runs/47600991274) · [#47601407062](https://github.com/lffelinx-web/Qsym/actions/runs/47601407062) · [#47602360063](https://github.com/lffelinx-web/Qsym/actions/runs/47602360063) (final): **success** en las tres |
| Toolchain validado | Xcode 26.6 (17F113) · Swift 6.3.3 · mínimo declarado Swift 6.2 |
| Fecha | 2026-12-06 |
| Estado | **Aprobación técnica preliminar de LF’AZ.** Pendiente de aprobación definitiva. PR en borrador, sin fusionar. 001-B no iniciado. |

## 1. Evidencia de validación

### Ejecución final — #47602360063 (commit `567482c`)

| Paso | Resultado |
| --- | --- |
| Verificar Xcode y Swift | ✅ «Xcode 26.6 · Swift 6.3.3 — toolchain compatible» |
| Guardrails | ✅ «sin credenciales versionadas ni Firebase fuera de Infrastructure» |
| Resolver dependencias | ✅ |
| Compilar para simulador | ✅ `** BUILD SUCCEEDED **` |
| Pruebas unitarias | ✅ `** TEST SUCCEEDED **`: 21/21 en 6 suites (4 + 2 + 3 + 5 + 4 + 3), 0 fallos |
| Registro de resultados | ✅ Artefacto `qsym-ci-47602360063-1` |

### Ejecución inicial — #47600991274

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

- **Versión de Swift (resuelto):** el mínimo declarado es Swift 6.2 (`swift-tools-version: 6.2`). LF’AZ adoptó como toolchain validado **Xcode 26.6 con Swift 6.3.3**. No se prueba en la CI ninguna versión entre 6.2 y 6.3.3. Documentado en README y ARCHITECTURE.
- **Sin Mac local:** el proyecto se escribió y validó exclusivamente a través de la CI. No se ha abierto en Xcode de forma interactiva.
- **`project.pbxproj` escrito a mano** (formato 77 con grupo sincronizado). Xcode puede reformatearlo la primera vez que se abra; es normal.
- **Firma:** `DEVELOPMENT_TEAM` vacío. No se puede instalar en un dispositivo sin configuración local.
- **Isocaus, revisión técnica (solo lectura):** su interfaz (`IsocausApp.swift`, `IdentityDevelopmentView.swift`) está acoplada a `CryptoCore`, Keychain y la validación física, y no contiene componentes visuales desacoplados. **No se reutilizó ningún código ni recurso de Isocaus**, tampoco su icono. La línea visual se trasladó solo mediante la paleta aprobada. Isocaus no se modificó.
- **Contratos mínimos:** no hay inicio de sesión, flujos en tiempo real ni paginación. Se definirán en sprints posteriores.
- **Descripción del repositorio (resuelto):** ahora es «Quantum Symmetry — Connected by Design».

## 7. Restricciones respetadas

Sin mensajería real · sin autenticación real · sin criptografía personalizada · sin notificaciones push · sin servicios de pago · sin credenciales publicadas · sin distribución por TestFlight · Isocaus sin modificar · 001-B no iniciado.

## 8. Resolución de LF’AZ y su ejecución

| # | Decisión | Estado |
| --- | --- | --- |
| 1 | Abrir un PR en borrador de `sprint/001-a-foundation` hacia `main` | ✅ Abierto como borrador, sin fusionar |
| 2 | Mantener Xcode 26.6 / Swift 6.3.3 como toolchain validado | ✅ Fijado en la CI (`DEVELOPER_DIR`) |
| 3 | Distinguir el Swift mínimo declarado del probado | ✅ README, ARCHITECTURE, ROADMAP y CHANGELOG |
| 4 | Descripción del repositorio: «Quantum Symmetry — Connected by Design» | ✅ Aplicada |
| 5 | Mantener Isocaus intacto | ✅ Solo se leyó; sin cambios |
| 6 | Reconstruir después los componentes visuales sin dependencias criptográficas ni infraestructura | 📋 Registrado en ROADMAP para un sprint posterior |
| 7 | Mantener el icono provisional | ✅ Sin cambios |
| 8 | Volver a ejecutar la CI sobre los cambios finales | ✅ #47602360063 en verde |
| 9 | Revisar el diff completo | ✅ Ver la sección 9 |
| 10 | Actualizar este informe | ✅ |

No se ha fusionado el PR, no se ha iniciado el 001-B, no se han activado servicios de pago y no se ha distribuido nada.

## 9. Revisión del diff completo (`main...sprint/001-a-foundation`)

Son 44 archivos, todos de texto salvo el PNG del icono provisional.

| Comprobación | Resultado |
| --- | --- |
| Patrones de credenciales (API keys de Google y AWS, tokens de GitHub y Slack, claves privadas PEM, contraseñas) | ✅ Ninguna. Las únicas coincidencias son palabras de la documentación de SECURITY |
| Archivos sensibles (`GoogleService-Info.plist`, `.p12`, `.p8`, `.mobileprovision`, `.env`…) | ✅ Ninguno (`check-guardrails.sh`) |
| Datos privados: correos, nombres de usuario y rutas locales | ✅ Ninguno en el contenido. Los commits usan el correo *noreply* de GitHub |
| Metadatos del PNG (texto, EXIF, fecha) | ✅ Ninguno |
| Dependencias de Swift Package Manager | ✅ Cero externas. Sin `Package.resolved` |
| Imports | ✅ Solo Foundation, Observation, SwiftUI, Testing, PackageDescription y módulos QSym |
| Acciones de GitHub | ✅ Solo `actions/checkout` (v7.0.1) y `actions/upload-artifact` (v7.0.2), fijadas por SHA |
| Código o recursos de Isocaus | ✅ Ninguno |
