# Informe — Sprint 001-B1 · Integración de infraestructura

| Campo | Valor |
| --- | --- |
| Rama | `sprint/001-b-identity`, creada desde `main` en `2957adf` (fusión del PR #1, CI de main [#47603362360](https://github.com/lffelinx-web/Qsym/actions/runs/47603362360) ✅) |
| Último commit de código validado | `2c8af9a3661e902112e8e4bb1f88ff0e42f5c016` |
| CI final | [#47607072080](https://github.com/lffelinx-web/Qsym/actions/runs/47607072080) ✅ |
| Toolchain | Xcode 26.6 · Swift 6.3.3 (mínimo declarado del paquete Swift 6.2; Firebase 13.2.0 exige 6.2.3) |
| Estado | **Entregado para revisión.** Detenido al terminar el 001-B1: no se ha iniciado el 001-B2 |

## 0. Cierre del Sprint 001-A

| Paso | Resultado |
| --- | --- |
| HEAD del PR #1 = `36887565c1ceefc469f1c4f739b15fb6625ee623` | ✅ Verificado antes de fusionar |
| Checks aprobados | ✅ Los 2 checks de *Build & Test (iOS Simulator)* en `success` (#47602721237 y #47602744652). `main` no tiene protección de rama, así que GitHub no marca ningún check como «obligatorio» |
| PR listo para revisión y fusionado | ✅ Fusión con commit `2957adf`, usando `--match-head-commit` para garantizar el SHA |
| CI de `main` | ✅ [#47603362360](https://github.com/lffelinx-web/Qsym/actions/runs/47603362360): compilación y pruebas correctas |
| Rama `sprint/001-b-identity` desde `main` validado | ✅ |

## 1. Evidencia de validación (CI final)

| Paso | Resultado |
| --- | --- |
| Verificar Xcode y Swift | ✅ Xcode 26.6 · Swift 6.3.3 |
| Guardrails | ✅ Sin credenciales, Firebase confinado, reglas sin accesos incondicionales y sin proveedores no anónimos |
| Resolver dependencias desde `Package.resolved` | ✅ `-onlyUsePackageVersionsFromResolvedFile` |
| Dependencias autorizadas | ✅ firebase-ios-sdk declarado 13.2.0 = resuelto 13.2.0. Solo `QSymInfrastructure` (y sus pruebas) usan Firebase, y solo los productos Core, Auth y Firestore |
| Compilar para simulador (sin firma) | ✅ `** BUILD SUCCEEDED **` |
| SDK enlazados | ✅ 122 clases ObjC de Firebase y Google: están FIRApp, FIRAuth y FIRFirestore. No hay Analytics, Messaging, Crashlytics, Storage, RTDB, Remote Config, Functions, Installations ni App Check |
| Pruebas unitarias e integración con Emulator Suite | ✅ `** TEST SUCCEEDED **`: **49 pruebas aprobadas** (60 ejecuciones con parámetros), **0 fallidas, 0 omitidas** |
| Avisos del compilador en código QSym | ✅ 0 |
| Emulador | ✅ firebase-tools 15.38.1 · OpenJDK 21.0.13 · Node 24.22.3. Auth y Firestore en `demo-qsym` |

## 2. Componentes implementados

### Dependencias
- `firebase-ios-sdk` **13.2.0**, fijado con `exact:`. Es la última versión estable a 2026-12-06 y exige Xcode 26.2 o posterior (Swift 6.2.3). Es compatible con el toolchain validado.
- `Package.resolved` versionado en `QSym.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/`. Fija 14 paquetes por revisión:

| Paquete | Versión | ¿Enlazado en la app? |
| --- | --- | --- |
| firebase-ios-sdk | 13.2.0 | Sí: Core, Auth y Firestore |
| abseil-cpp-binary | 1.2025051202.0 | Sí (Firestore) |
| grpc-binary | 1.83.1 | Sí (Firestore) |
| leveldb | 1.22.5 | Sí (Firestore) |
| nanopb | 2.30910.1 | Sí |
| GoogleUtilities | 8.1.6 | Sí |
| gtm-session-fetcher | 5.3.1 | Sí (Auth) |
| interop-ios-for-google-sdks | 101.0.0 | Sí (protocolos de interoperabilidad) |
| app-check | 12.1.0 | Solo la interfaz `AppCheckInterop`; el SDK App Check **no** se enlaza |
| promises | 2.4.1 | Lo resuelve el grafo |
| GoogleDataTransport | 10.1.1 | Lo resuelve el grafo |
| GoogleAppMeasurement | 13.2.0 | **No** (Analytics no se usa) |
| google-ads-on-device-conversion-ios-sdk | 3.8.0 | **No** |

> SwiftPM descarga todos los paquetes que declara `firebase-ios-sdk`, aunque solo se enlazan los productos usados. La CI lo demuestra inspeccionando el binario.

### Código (`QSymInfrastructure`)
- `BackendConfigurationResolver`: entornos `local` (por defecto), `emulator` y `remote` mediante `QSYM_BACKEND`.
  - El emulador solo admite proyectos `demo-*`, valida el host y los puertos.
  - El modo remoto valida que exista `GoogleService-Info.plist` y que tenga las 5 claves obligatorias.
- `FirebaseBootstrap`: configuración única por proceso (`Mutex`).
  - Emulador: opciones sintéticas que no son credenciales, sin SSL y con caché en memoria.
  - Detecta configuraciones en conflicto.
- `FirestoreConnectivityProbe`: lectura real desde el servidor con tiempo límite. Solo informa «accesible» si el servidor respondió.
- `FirebaseAnonymousAuthGateway`: primitiva interna de sesión anónima. El UID de Firebase no sale de Infrastructure.
- `PendingIdentityProvider` y `UnavailableMessageStore`: en Firebase, la identidad y la mensajería fallan o se muestran de forma honesta hasta el 001-B2. No se simula nada.
- Los proveedores locales (`LocalIdentityProvider`, `InMemoryMessageStore`) se conservan para las pruebas.

### Otros módulos
- `QSymCore`: contrato `ConnectivityChecking` y `ConnectivityStatus`.
- `QSymFeatures`: `WelcomeViewModel` muestra la conectividad real (empieza en «Comprobando…», nunca en «accesible»). `ConfigurationErrorView` presenta los errores de configuración.
- App: si la configuración falla, muestra el error. No existe ninguna alternativa simulada.
- **Independencia:** Core, Identity, Messaging, Features y DesignSystem **no** importan Firebase. Lo verifican el guardrail y `check-dependencies.sh`.

### Emulator Suite y reglas
- `firebase.json` (Auth en el puerto 9099, Firestore en el 8080, sin UI) y `.firebaserc` (`demo-qsym`).
- `firebase/firestore.rules`: **denegación total**. Las reglas de identidad llegarán en el 001-B3.

### Pruebas alojadas
- `QSymIntegrationHost`: app mínima firmada en ad hoc (`-`, sin certificado), solo para el simulador, sin dependencias.
- `QSymIntegrationTests`: bundle de pruebas alojado en ella. Es la única copia de Firebase en el proceso de pruebas: 0 avisos de «class implemented in both».

### CI
- Nuevos pasos: verificación de dependencias, inspección de los SDK enlazados, pruebas con `emulators:exec` y fallo si hay pruebas omitidas.
- `workflow_dispatch` con `allow_package_update` para actualizar `Package.resolved` de forma deliberada.
- La compilación de la app QSym sigue **sin firma**.

### Documentación
- Nuevo `docs/FIREBASE-SETUP.md`: emulador, proyecto remoto paso a paso, restricción de la API key y lo que nunca se versiona.
- Actualizados README, ARCHITECTURE, SECURITY, ROADMAP y CHANGELOG.

## 3. Pruebas aprobadas (49)

| Suite | Nº | Tipo |
| --- | --- | --- |
| Core | 4 | Unitaria (001-A) |
| Identity | 2 | Unitaria (001-A) |
| MessageDraft | 3 | Unitaria (001-A) |
| Infrastructure | 5 | Unitaria (001-A; 1 aserción actualizada, ver §5) |
| DesignSystem | 4 | Unitaria (001-A) |
| WelcomeViewModel | 3 | Unitaria (001-A) |
| **Subtotal 001-A** | **21** | **Sin regresiones** |
| BackendConfiguration | 12 | Unitaria: local por defecto, backend desconocido, emulador por defecto y personalizado, rechazo de proyectos no `demo-`, puertos (4 casos) y hosts inválidos, remoto sin plist, ilegible, incompleto y completo, mensajes |
| FirestoreConnectivityProbe.classify | 3 | Unitaria: respuestas del servidor (3 casos), errores de red (3 casos), tiempo agotado y errores ajenos |
| Entornos Firebase sin servidor | 3 | Unitaria: identidad pendiente, mensajería no disponible, el entorno local no configura Firebase |
| WelcomeViewModel · conectividad | 3 | Unitaria: sin comprobador, el estado inicial nunca es «accesible», refleja el resultado real |
| Firebase Emulator (integración) | 7 | **Integración**: configuración idempotente y conflicto, sesión anónima de ida y vuelta (con llavero), sonda accesible, sonda **sin conexión** ante un puerto cerrado, lectura y escritura sin autenticar **denegadas**, escritura y lectura autenticadas **denegadas** |

## 4. Pruebas pendientes

- **Persistencia de sesión tras reiniciar la app** (requisito del 001-B3): exige relanzar el proceso, por ejemplo con XCUITest. Hoy solo se prueba dentro del mismo proceso.
- **Recuperación ante errores temporales de red** (001-B3): la sonda detecta la falta de conexión, pero aún no hay lógica de reintento que probar.
- Batería de reglas del 001-B3 (perfiles, nombres de usuario, asociación privada y concurrencia). Hoy solo se prueba la denegación total.
- Ejecución contra un **proyecto remoto real**: no existe todavía y requiere que LF’AZ lo cree siguiendo `docs/FIREBASE-SETUP.md`.
- Revisión visual humana de la pantalla inicial y de la pantalla de error.

## 5. Errores encontrados y su resolución

| # | Error | Causa | Resolución |
| --- | --- | --- | --- |
| 1 | La comprobación de SDK enlazados marcó `FIRAnalyticsConfiguration` | Falso positivo: esa clase pertenece a FirebaseCore, no a Analytics | El filtro se ajustó a nombres exactos de clase |
| 2 | `FIRAuthErrorDomain 17995` / `SecItemAdd -34018` en 2 pruebas de integración | Los bundles de pruebas de SwiftPM sin app anfitriona no tienen acceso al llavero en el simulador | Se añadieron `QSymIntegrationHost` (firma ad hoc, sin certificado) y `QSymIntegrationTests` alojado. Las 7 pruebas pasan |
| 3 | La pantalla mostraba el texto literal «(reason)» (aviso del compilador: variable sin usar) | Se perdió la barra de la interpolación al editar | Corregido en `2c8af9a3661e902112e8e4bb1f88ff0e42f5c016`. No había otros casos |
| 4 | El primer `git push` desde la estación de trabajo devolvió 403 (heredado del 001-A) | Credenciales de otra cuenta en Git Credential Manager | Configuración solo en el clon local. Sin efecto en el repositorio |

**Cambio deliberado en una prueba del 001-A:** `BackendKind.isAvailable` se sustituyó por `requiresConfiguration`, porque Firebase ya está integrado. La prueba «El entorno local usa backend local…» se actualizó en consecuencia. Las 21 pruebas del 001-A siguen existiendo y pasan.

## 6. Limitaciones

- **FirebaseAuth incluye código de todos los proveedores** (teléfono, correo, OAuth y TOTP) porque forma parte del mismo binario del SDK. Se mitiga así:
  - Un guardrail de la CI prohíbe usar esas APIs en el código de QSym.
  - `FIREBASE-SETUP.md` indica habilitar solo el proveedor anónimo en la consola.
- **Firma ad hoc en la fase de pruebas:** la app anfitriona de integración (y las demás apps que compila la acción de pruebas) se firman «Sign to Run Locally», que no requiere certificado. La compilación de QSym para simulador sigue sin firma, como exige el 001-A.
- **El guardrail de imports** revisa `QSym/` y `Packages/QSymKit/`, pero no `IntegrationTests/`, que importa Firebase legítimamente.
- **Opciones sintéticas del emulador:** el emulador acepta `apiKey` y `googleAppID` ficticios. No son credenciales y están documentados en el código.
- **`firebase-tools` se instala con `npx`** en la versión exacta 15.38.1, pero sin un lockfile npm propio. Los binarios del emulador (unos 60 MB) se descargan en cada ejecución porque no hay caché, lo que añade 1–2 minutos.
- **`@unchecked Sendable`** en `FirebaseServices` y los adaptadores: son inmutables y Firebase documenta `Auth` y `Firestore` como seguros entre hilos. Lo revisará el 001-B3.
- Sin Mac local: todo se ha validado en la CI y no se ha abierto el proyecto en Xcode de forma interactiva.
- Los commits de esta rama todavía no tienen PR. Se abrirá cuando LF’AZ lo indique.

## 7. Restricciones respetadas

Sin mensajería real · sin plan Blaze · sin autenticación por correo ni por teléfono · sin criptografía propia (`SecRandom` y el QSym ID llegan en el 001-B2) · sin eliminación automática de cuentas anónimas · sin credenciales administrativas · Isocaus sin modificar · sin TestFlight · sin reglas permisivas (denegación total, vigilada por la CI) · 001-B2, 001-B3 y 001-C no iniciados.

## 8. Decisiones solicitadas a LF’AZ

1. Aprobar el Sprint 001-B1.
2. Indicar si se abre ya un PR en borrador de `sprint/001-b-identity` hacia `main`, o si las tres subfases se acumulan en la rama.
3. Autorizar el inicio del 001-B2.
4. Opcional: crear el proyecto Firebase remoto siguiendo `docs/FIREBASE-SETUP.md`. No hace falta para el 001-B2, que puede desarrollarse íntegramente contra el emulador.
