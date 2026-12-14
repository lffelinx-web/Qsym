# Changelog

Formato basado en [Keep a Changelog](https://keepachangelog.com/es-ES/1.1.0/). Versionado [SemVer](https://semver.org/lang/es/).

## [Unreleased]

### Añadido — Sprint 001-C «First Connection» (0.2.0 (5), prototipo interno)
- Mensajería directa en tiempo real entre dos identidades: conversaciones `dm1_` idempotentes, mensajes con ULID, outbox persistente con reintentos sin duplicados, caché propia por identidad, puesta al día por páginas, recepción en vivo e historial bajo demanda (`ConversationSynchronizer`, `MessageSyncEngine`).
- Reglas 001-C publicadas en `lfaz-qsym-dev` (Q2) e índices compuestos (Q1); humo remoto 36/36 (Q3).
- Protecciones de la distribución `first-connection/v*` (P1–P5): etiquetas inmutables, creación solo por administradores, entorno `testflight` limitado a esas etiquetas, ramas `sprint/**` protegidas y fijación por SHA obligatoria en Actions.
- Distribución interna 0.2.0 (5) desde `first-connection/v1` (Q4) y validación física en dos iPhone (Q5) con comprobación de integridad en el servidor (Q6).
- Estado: **COMPLETED · INTERNAL PROTOTYPE**. No apto para distribución pública ni certificado para producción; sin cifrado de extremo a extremo. Informes: `docs/C5-REPORT-001-C5.md` y los documentos Q3b–Q6.

### Corregido — Consolidación de 001-C
- `Set-QSymFirstConnectionProtections.ps1` escribe el cuerpo JSON en UTF-8 sin BOM (Q3b-1: con ASCII, «creación» llegaba como «creaci?n»).
- `verify-protections.sh` comprueba también que no hay variables de repositorio (Q4-1): 19 comprobaciones con `first-connection`.

### Añadido — F0 (diagnóstico interno) y 001-B4.0 (prototipo de reglas)
- Pantalla de diagnóstico para compilaciones internas (`QSymDiagnostics`): versión, red, sesión anónima de Auth (restaurada o creada), identificador parcial y huella, acceso a Firestore (solo lectura) y reintento.
- `distribute.yml` restringido a etiquetas `identity-preview/vN` con CI en verde (`verify-ref.sh`) y la variante `diagnostics`/`identity`. Procedimiento `docs/GITHUB-PROTECTION-SETUP.md`.
- `prototypes/b4`: 11 capacidades de reglas verificadas en el emulador (workflow `b4-prototype.yml`). Informe `docs/SPRINT-001-B4.0-REPORT.md`.

### Añadido — Protecciones y preparación de la distribución interna
- `smoke-test.sh`: modo remoto solo con `--remote`, transporte simulado obligatorio en `--mock`, lista de destinos por modo, emulador solo en el bucle local y parada en la primera petición sin respuesta. Arnés `test-smoke-guards.sh` (16 casos, sin red) en la CI.
- `BuildBackendPolicy` y `Config/QSym-Info.plist`: Release usa `lfaz-qsym-dev` sin variables del esquema.
- `distribute.yml` (manual, entorno `testflight`, sin subida por defecto) y `scripts/dist/`. Documentado en `docs/INTERNAL-DISTRIBUTION-PLAN.md`.
- Compatibilidad con bash 3.2 (macOS) en los scripts.

### Cambiado — Correcciones previas al despliegue (resolución del 001-B3)
- U+061C (ARABIC LETTER MARK) se rechaza en el cliente y en las reglas. La lista cubre ahora toda la propiedad Unicode `Bidi_Control`, y una prueba lo comprueba.
- Huella de `firestore.rules`: `e5bd7ff55c3d2a28bc0873118b16a32ac5bdd433bda44dc5f4a1e6d79df7c35d` (sustituye a `9e58064c…ab85e`).
- `smoke-test.sh`:
  - El segundo registro usa otro QSym ID y otro usuario, ambos libres, con y sin precondición.
  - Archivos temporales privados (`mktemp -d`, `umask 077`) con limpieza garantizada. La clave y el token van en cabeceras desde archivo.
  - Verificación de la reversión con lecturas y escrituras, con y sin sesión.
  - Modos `--self-test` y `--emulator`.
- Reversión por CLI con `firebase.deny-all.json`, sin `jq` ni `/tmp`. Procedimientos por consola y PowerShell para Windows.
- La CI ensaya el despliegue y la reversión en el emulador con el mismo script de humo. Las capturas se publican como un artefacto independiente.

### Añadido — Sprint 001-B3 (seguridad, persistencia y resiliencia)
- `RetryPolicy` (espera exponencial, jitter, cancelación) y `ResilientIdentityRepository` (reintentos y reconciliación de registros con resultado incierto, sin duplicados).
- Taxonomía de errores: `offline`, `timedOut`, `temporarilyUnavailable`, `permissionDenied`, `outcomeUnknown` y `cancelled`. Tiempo máximo por operación (20 s).
- Restauración sin conexión desde la caché persistente de Firestore (`.cachedIdentity`), con aviso en la interfaz.
- Política Unicode del nombre visible aplicable en el servidor (`toUtf8().size()`, espacios, Cc y bidi).
- Pruebas: XCUITest con relanzamientos reales y arranque sin conexión, proxy TCP con cortes reales, auditoría ampliada de reglas y capturas del simulador como artefacto de CI.
- Preparados, **no ejecutados**: plan de despliegue y reversión de reglas, pruebas de humo, plan de validación física y propuesta de protección de `main`.

### Cambiado
- `deadlineExceeded` y `NSURLErrorNotConnectedToInternet` se clasifican ahora como `timedOut` y `offline`. Se actualizaron 2 aserciones del 001-B2.
- La caché de Firestore del modo emulador pasa a ser persistente, como en producción.
- La app QSym se firma en ad hoc en el simulador (con el entitlement de llavero); en dispositivo sigue con firma automática.

### Añadido — Sprint 001-B2 (QSym Identity, contra el emulador)
- Dominio en `QSymIdentity`: `QSymID` (80 bits de `SecRandomCopyBytes` en Crockford Base32, independiente del UID), `Username` (normalizado, ASCII, único, con nombres reservados), `DisplayName`, `IdentityProfile` y `QSymContactCode` (QR solo con el QSym ID).
- Contrato `IdentityRepository`, con implementaciones `InMemoryIdentityRepository` y `FirebaseIdentityRepository` (transacción atómica de reserva, perfil y asociación privada, y reintento ante colisión de ID).
- Pantallas: creación de identidad, perfil propio con QR y búsqueda exacta. Estados bloqueantes ante restauración no resuelta o registro incompleto. Sin cierre de sesión.
- Reglas de Firestore de identidad **propuestas**, probadas solo en el emulador, con huella aprobada (`firestore.rules.sha256`).
- Pruebas: dominio, repositorio, ViewModels, QR, coherencia cliente-reglas, integración (dos identidades, persistencia, colisiones y concurrencia) y pruebas negativas de reglas.
- CI: guardrails de huella de reglas, denegación final, ausencia de `list` y `delete`, y compilación de reglas en el emulador.
- AppIcon V2 oficial y recurso `QSymMark`.

### Documentado
- Swift 6.2.3 como mínimo efectivo (Firebase 13.2.0), distinto del mínimo declarado (6.2) y de la versión probada (6.3.3).
- Estado y validación preliminar del proyecto remoto `lfaz-qsym-dev`.

### Corregido
- Las reglas no compilaban por un escape `\s` en la expresión regular del nombre visible. El emulador lo detectó y ahora la CI lo comprueba antes de las pruebas.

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
