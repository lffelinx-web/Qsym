# Informe de F0 — Pantalla de diagnóstico de QSym 0.1.0 — Identity Preview

> **Alcance:** pantalla de diagnóstico para compilaciones internas y endurecimiento de la distribución. **No se ha distribuido ninguna compilación, no se han cargado secretos ni modificado protecciones, y Firestore remoto sigue con denegación total.**

Evidencia: CI [47705456339](https://github.com/lffelinx-web/Qsym/actions/runs/47705456339) sobre `5099299073823299cfecc46edddba224a556dec8`.

- **Pruebas:** 221 de la app y 162 de los paquetes, sin fallos ni omitidas.
- **Registro:** ninguna línea con ❌.
- **Capturas:** artefacto `qsym-capturas-47705456339-1`, con las 11 anteriores y las 3 nuevas de diagnóstico.

## 1. Qué muestra la pantalla

| Requisito de LF’AZ | Implementación | Verificación |
| --- | --- | --- |
| Versión y número de compilación | `0.1.0 (N)` desde `CFBundleShortVersionString` y `CFBundleVersion`. En TestFlight, N es el número de ejecución del workflow | [CI, UI] `0.1.0 (1)` en el simulador |
| Estado de conectividad | Red del dispositivo con `NWPathMonitor`: «Disponible» o «Sin conexión» | [CI, unitaria y UI] |
| Estado de autenticación | «Sin sesión», «Restaurada del llavero» o «Creada en este arranque» | [CI, UI] Crear, relanzar y restaurar |
| Identificador de sesión parcialmente oculto | 3 primeros y 2 últimos caracteres del UID (`otG…s8`), más una **huella** de 8 caracteres hexadecimales (SHA-256 con separación de dominio) para comparar entre arranques | [CI, unitaria] Nunca contiene el UID completo. [CI, UI] Misma huella tras relanzar y sin servidor |
| Estado de acceso a Firestore | Lectura del documento de sondeo **desde el servidor**: «Servidor accesible · lectura permitida», «· denegado por reglas» (esperado con denegación total) o «Sin respuesta del servidor» | [CI, UI] Con las reglas del producto: «denegado por reglas». Con el servidor caído: «Sin respuesta» |
| Reintentar la conexión | Botón «Reintentar conexión» | [CI, UI] |
| Icono V2 e identidad visual | `QSymMark`, paleta Midnight Blue y Teal, tipografía de QSym | Capturas 12–14 revisadas |

## 2. Separación entre Firebase Auth y Firestore

- **Auth:** «Iniciar sesión anónima» es la **única** acción que escribe. Crea una cuenta en **Firebase Authentication**, y la pantalla lo dice textualmente: «Se creó una cuenta en Firebase Authentication. No se escribió nada en Firestore.»
- **Firestore:** el diagnóstico **solo lee** el documento de sondeo. Nunca escribe.
  - Comprobado en la CI: el número de asociaciones en Firestore no cambia durante toda la prueba (**37 → 37**).
- **Tokens:** no se leen, no se almacenan y no se muestran. `FirebaseDiagnostics` solo consulta `Auth.currentUser.uid`.
- **Sin cierre de sesión:** la pantalla no ofrece cerrar la sesión (sería irreversible en una cuenta anónima).

## 3. Exclusiva de compilaciones internas de diagnóstico

| Compilación | `QSymDiagnostics` | Comportamiento |
| --- | --- | --- |
| Debug (esquema local y CI) | `NO`. Solo `QSYM_DIAGNOSTICS=1` del entorno la activa, porque Debug admite anulación | Flujo de identidad. Las pruebas de UI activan el diagnóstico de forma explícita |
| Release pública | `NO`. El entorno **no** puede activarla | Flujo de identidad. [CI] `check-release-config.sh`: `QSymDiagnostics = NO` |
| Distribución, variante `diagnostics` (por defecto) | `YES`, fijado al archivar | Pantalla de diagnóstico. `archive.sh` verifica el valor en el archivo firmado antes de exportar |
| Distribución, variante `identity` | `NO` | Flujo de identidad (F1, cuando se publiquen las reglas) |

[CI, unitaria] `DiagnosticsGate`: Release con `NO` no se activa ni con la variable de entorno; la variante interna se activa por la compilación; Debug solo con `QSYM_DIAGNOSTICS=1` exacto.

## 4. Persistencia tras reinstalar (experimental)

La huella permite comprobar en los iPhone si la sesión sobrevive a cerrar la app, reiniciar, al modo avión y a reinstalar.

**La reinstalación es una prueba experimental:**

- iOS puede conservar el llavero de la app tras desinstalarla, pero **no lo garantiza**, y Firebase Auth puede decidir no reutilizarlo.
- Una huella distinta tras reinstalar **no es un fallo**.
- No es una vía de recuperación de cuentas.

## 5. Distribución endurecida (sin aplicar protecciones)

| Cambio | Verificación |
| --- | --- |
| `distribute.yml` solo se ejecuta desde etiquetas `identity-preview/vN` (nunca ramas) | [CI] `check-distribution.sh` |
| Primer paso, `verify-ref.sh`: etiqueta autorizada **y** CI en verde para ese commit (`actions: read`) | [CI] Rechaza ramas, etiquetas ajenas y malformadas |
| Entrada `variant` (`diagnostics` por defecto) y `QSymDiagnostics` verificado en el archivo firmado | [CI] Variante por defecto comprobada; la verificación en el archivo se ejecutará en la primera distribución autorizada |
| Permisos mínimos `contents: read` y `actions: read` | [CI] |
| Procedimiento manual de protecciones y su verificación **sin secretos** | [GITHUB-PROTECTION-SETUP.md](GITHUB-PROTECTION-SETUP.md) |

**`workflow_dispatch` y la rama predeterminada:** GitHub solo permite lanzar a mano un workflow que exista en `main`, y hoy `distribute.yml` solo está en `sprint/001-b-identity`. Opciones, que requieren autorización:

- **A**, recomendada: un PR mínimo a `main` con solo `distribute.yml`. Al ejecutarse sobre la etiqueta se usa el código de la etiqueta.
- **B:** fusionar el PR #2.

Detalle en GITHUB-PROTECTION-SETUP.md §2.

## 6. Errores encontrados y resolución

| # | Error | Causa | Resolución |
| --- | --- | --- | --- |
| 1 | El botón «Iniciar sesión anónima» no aparecía (CI 47699955416) | `if case .none = snapshot?.session` coincidía con el `nil` de `Optional`, no con el caso `Session.none` | Caso renombrado a `.absent`. Lo detectaron las pruebas unitarias y de UI |
| 2 | Fallaba la subida de artefactos | XCTest adjunta descripciones de depuración con comillas en el nombre, y `upload-artifact` las rechaza | `export-screenshots.sh` deja solo `[A-Za-z0-9._-]` |
| 3 | `test01` intermitente: «Neither element nor any descendant has keyboard focus» | Foco del teclado en XCUITest | `typeReliably`: tocar, esperar el foco y reintentar |
| 4 | Ejecuciones canceladas | Subí commits mientras la CI anterior seguía en curso (`cancel-in-progress`) | Sin efecto en el resultado: la ejecución final cubre todo el código |

## 7. Limitaciones

- **Motivo de error en inglés:** el detalle de «Sin respuesta del servidor» es el mensaje del SDK de Firebase («Failed to get document because the client is offline»). Es útil para diagnosticar, aunque esté en inglés.
- **Arranque en frío sin red:** igual que en el 001-B3, Firestore puede tardar hasta 10 s en declararse sin respuesta.
- **Sin pruebas en dispositivos:** nada de esto se ha verificado en un iPhone, porque requiere la distribución autorizada.

## 8. Para instalar F0 en los dos iPhone (todo pendiente de autorización)

1. Aplicar GITHUB-PROTECTION-SETUP.md §3–§5 y pasar las 7 verificaciones sin secretos (§6).
2. Llevar `distribute.yml` a `main` (opción A o B).
3. Crear la etiqueta `identity-preview/v1` sobre el commit aprobado.
4. Cargar los secretos de Apple y el plist de Firebase (INTERNAL-DISTRIBUTION-PLAN.md §5).
5. Lanzar la variante `diagnostics` y revisar el informe de verificación.
6. Autorizar la subida a TestFlight e instalar en el iPhone 15 Pro y el iPhone 11.
7. Fase F0 del plan físico. Con la denegación total, la pantalla debe mostrar «Servidor accesible · denegado por reglas».

## 9. Primera compilación firmada (7 de diciembre de 2026)

[Ejecución 47722991435](https://github.com/lffelinx-web/Qsym/actions/runs/47722991435) desde `identity-preview/v1` (`7fa68addc99d6bf388b7f533ff31f3e542294195`).

- **Entradas:** variante `diagnostics`, compilación `1`, sin autorización de subida.
- **Aprobación del entorno:** la dio LF’AZ.
- **Secretos:** los cuatro de Apple los cargó LF’AZ. Code cargó **solo** `QSYM_GOOGLE_SERVICE_INFO_BASE64`, por stdin, tras verificar que el plist es de `lfaz-qsym-dev` y `com.lfaz.qsym`.
- **Protecciones:** comprobadas antes del lanzamiento (13 de 13, con 5 secretos).

| Verificación del IPA firmado | Resultado |
| --- | --- |
| `com.lfaz.qsym` · `0.1.0 (1)` · `MinimumOSVersion 26.0` | ✅ |
| `QSymBackend=remote`, `QSymBackendOverridable=NO`, `QSymExpectedFirebaseProject=lfaz-qsym-dev`, **`QSymDiagnostics=YES`** | ✅ |
| Plist incrustado: `lfaz-qsym-dev` / `com.lfaz.qsym` | ✅ |
| `application-identifier` `DQ8GKWMTSV.com.lfaz.qsym`, equipo `DQ8GKWMTSV`, sin `get-task-allow`, grupo de llavero propio | ✅ |
| Firma válida, **Apple Distribution** (firma en la nube) | ✅ |
| Perfil «iOS Team Store Provisioning Profile: com.lfaz.qsym», de App Store, sin dispositivos. Caduca el 31-10-2027 | ✅ |
| Catálogo de recursos (icono V2) | ✅ |
| Subida a TestFlight | **Omitida** (`uploaded: false`) |

- **SHA-256 del IPA:** `af8e3721c1902933a7302bd5a480a811e6841c2ce0b7c6a6c722eb697fdae81a`.
- **El IPA no se publicó:** se eliminó al terminar el trabajo. Para subirlo habrá que recompilarlo con autorización, y saldrá con otra huella.
- **Revisión del informe público y de los registros:**
  - sin la clave privada `.p8` ni la clave de API de Firebase;
  - la única coincidencia con «AuthKey» son nombres de archivos fuente del SDK de Firebase.

**Observación de privacidad:** `verification.txt` (artefacto público) y el registro muestran la autoridad del certificado, que incluye el **nombre de la persona titular** de la cuenta de desarrollador. No es un secreto, porque figura en cualquier IPA firmado, pero es un dato personal en un repositorio público. Para la próxima etiqueta se propone mostrar solo «Apple Distribution (DQ8GKWMTSV)». `v1` es inmutable y no se modifica.

## 10. Preparación de la distribución interna (build 2)

### 10.1 Titular del certificado oculto

- **`archive.sh`:** valida que la autoridad sea «Apple Distribution: … (DQ8GKWMTSV)» **sin imprimirla**. El informe dice «Firmado con Apple Distribution (equipo DQ8GKWMTSV)».
- **`scripts/dist/redact.sh`:** sustituye el nombre por «[titular oculto]» en cualquier identidad de Apple (Distribution, Development, Developer ID). Se aplica a:
  - la verificación;
  - las colas de los registros cuando algo falla;
  - `upload.log`;
  - todo el informe, en el paso de limpieza que se ejecuta **siempre**, incluso si la compilación falla.
- **[CI 47725143141](https://github.com/lffelinx-web/Qsym/actions/runs/47725143141)** sobre `674482fcfd958294edca4b7f0dacf75648749718`, sin ❌:
  - el filtro funciona con el `sed` de macOS, con nombres con «n», tildes y apóstrofos;
  - `archive.sh` no imprime la autoridad;
  - el informe y `upload.log` se redactan.

**Etiqueta protegida `identity-preview/v2`** (objeto `→ 674482f`): un intento de borrado fue rechazado por el ruleset.

### 10.2 Propuesta de limpieza (no ejecutada)

Revisión por la API, contando coincidencias sin mostrar el nombre. **Solo una ejecución** contiene el nombre de la persona titular.

| Elemento | Contenido con el nombre | Propuesta |
| --- | --- | --- |
| Registro de la ejecución [47722991435](https://github.com/lffelinx-web/Qsym/actions/runs/47722991435) | 1 línea («Firmado con …») | Borrar **solo los registros**: `gh api -X DELETE repos/lffelinx-web/Qsym/actions/runs/47722991435/logs`. La ejecución, su estado y sus pasos se conservan como evidencia |
| Artefacto `16018587250` (`qsym-identity-preview-report-47722991435`) | `verification.txt` (1 línea) | Borrar: `gh api -X DELETE repos/lffelinx-web/Qsym/actions/artifacts/16018587250` |
| Ejecuciones 47719948093, 47717645101 y 47717563514 | Ninguno | Conservar |

La evidencia necesaria (verificación línea a línea y SHA-256 del IPA) ya está en el §9 de este informe, sin datos personales. Una copia local del informe descargado se eliminó.

### 10.3 Parámetros de la distribución autorizada

| Parámetro | Valor |
| --- | --- |
| Referencia | `identity-preview/v2` (`674482f`) |
| Versión y build | `0.1.0` (`2`) |
| Variante | `diagnostics` (F0) |
| Destino | **Solo TestFlight interno**: `testFlightInternalTestingOnly=true` en la exportación |
| Subida | `authorization=UPLOAD_INTERNAL_TESTFLIGHT` **y** `APPLE_UPLOAD_ENABLED=true` (lo activa LF’AZ justo antes y se desactiva después) |

## 11. Intento de subida de la build 2: rechazado por Apple (7 de diciembre de 2026)

[Ejecución 47728192652](https://github.com/lffelinx-web/Qsym/actions/runs/47728192652), desde `identity-preview/v2` (`674482f`): variante `diagnostics`, build `2`, autorización `UPLOAD_INTERNAL_TESTFLIGHT`. LF’AZ activó `APPLE_UPLOAD_ENABLED=true` y aprobó el entorno.

| Paso | Resultado |
| --- | --- |
| Referencia, toolchain, guardrails, dependencias y Firebase | ✅ |
| Archivo, firma en la nube y verificación local del IPA | ✅ Todas las comprobaciones. SHA-256 `f319b8c258a4972785a58a7f6c49fe270f6d4499994a5fbb0e53c9b6ffee1c62` |
| **Subida (`altool`)** | ❌ **UPLOAD FAILED with 6 errors**: ITMS-90035 «Invalid Signature. Code failed to satisfy specified code requirement(s)» |
| `APPLE_UPLOAD_ENABLED` | Restablecida a `false` y verificada justo al terminar |
| Datos personales en el registro y el informe públicos | Ninguno (titular, clave privada y clave de Firebase: 0 coincidencias) |

**Binarios rechazados:**

- `QSym.app/QSym`;
- `Frameworks/FirebaseFirestoreInternal.framework`;
- `absl.framework`, `grpc.framework`, `grpcpp.framework` y `openssl_grpc.framework`.

Apple **no aceptó ninguna compilación**: no hay build en App Store Connect.

Hay además un aviso informativo: desde abril de 2027, App Store Connect exigirá el SDK de iOS 27 (Xcode 27).

### 11.1 Análisis

1. **Hueco en la verificación (corresponde a Code):** `codesign --verify --deep --strict` y la autoridad del ejecutable principal no garantizan lo que Apple exige a **cada** binario anidado. El IPA pasó la verificación local y Apple lo rechazó.
2. **Causa probable:**
   - El archivo se genera **sin firmar** (`CODE_SIGNING_ALLOWED=NO`, como en Nexum). Así no se ejecuta la firma al copiar los frameworks binarios de Firebase y gRPC, distribuidos como XCFrameworks firmados por su proveedor.
   - Nexum no incrusta frameworks binarios. En QSym, la firma en la nube de la exportación no dejó esos binarios, ni el ejecutable principal, conformes con el requisito de Apple.

   Es una hipótesis **por confirmar**: el IPA no se conserva y no se puede inspeccionar a posteriori.

### 11.2 Plan de corrección (pendiente de aprobación)

| # | Cambio | Comprobación |
| --- | --- | --- |
| A | **Verificación por binario:** para cada Mach-O del IPA (app y cada framework), firma estricta, `TeamIdentifier = DQ8GKWMTSV`, autoridad Apple Distribution (validada, nunca impresa) y requisito de Apple. Si falla uno, no hay subida | CI, con un IPA ficticio mal firmado |
| B | **Diagnóstico sin secretos en la CI pública:** archivo Release de dispositivo e informe de la firma de cada framework embebido | CI |
| C | **Archivo firmado en lugar de sin firmar:** firma automática con la clave de API (`-allowProvisioningUpdates`), para que Xcode firme cada framework al copiarlo, y exportación con la firma en la nube como ahora. Alternativa: archivo con firma ad hoc. Puede requerir al menos un dispositivo registrado en el equipo | Ejecución sin subida |
| D | **Validación previa con Apple:** `xcrun altool --validate-app`, que hace las mismas comprobaciones del servidor **sin crear una compilación**. Envía el IPA a Apple, así que necesita autorización | Ejecución sin subida |

Después: nueva etiqueta protegida (`identity-preview/v3`), ejecución **sin subida** con A + C + D, y solo con todo en verde, una nueva subida autorizada. Un envío rechazado no consume el número de build. Se intentaría la build 2 y, si App Store Connect la rechaza por duplicada, la 3.

## 12. Causa raíz del ITMS-90035: confirmada (discrepancia de normalización Unicode NFC/NFD)

### 12.1 Evidencia

**Ejecuciones:**

- [47739823143](https://github.com/lffelinx-web/Qsym/actions/runs/47739823143) (v3).
- [47746088822](https://github.com/lffelinx-web/Qsym/actions/runs/47746088822) (v4, `identity-preview/v4` → `5395312`).

Las dos son sin subida y con `APPLE_UPLOAD_ENABLED=false`. Las comparaciones se hicieron en el entorno protegido y solo se publicaron indicadores (no el nombre, sus bytes, su hexadecimal ni hashes).

| IPA | Binarios | Firma | Verificación estricta | CN del certificado | CN del requisito designado (DR) | Apple |
| --- | --- | --- | --- | --- | --- | --- |
| Control: archivo sin firmar, Xcode 26.6 | 6 | Apple Distribution `DQ8GKWMTSV`, cadena WWDR → Apple Root CA | ❌ «does not satisfy its designated Requirement» | NFC · 1 car. no ASCII · 0 marcas combinantes | **NFD** · 1 marca combinante | ❌ ITMS-90035, los 6 binarios |
| Candidato: archivo ad hoc, Xcode 26.6 | 6 | Ídem | ❌ Ídem | NFC | **NFD** | No enviado (bloqueado por la verificación local) |
| Variante: archivo ad hoc, **Xcode 26.3** | 6 | Ídem | ❌ Ídem | NFC | **NFD** | ❌ ITMS-90035, los 6 binarios |

**Veredicto en los 18 binarios:** CN del certificado y del DR **equivalentes tras normalizar, pero con bytes distintos**. El certificado está en NFC y el DR en NFD.

**Por qué explica el rechazo simultáneo de los seis binarios:**

- La firma en la nube escribe en cada binario un DR que compara `certificate leaf[subject.CN]` byte a byte.
- Ese DR lleva el nombre del titular en NFD. Su único carácter no ASCII queda descompuesto en letra más marca combinante, mientras que el certificado lo guarda en NFC.
- Ningún binario satisface su propio DR. Apple lo comprueba en cada binario y rechaza los seis con «Code failed to satisfy specified code requirement(s)».
- Coincide con el hilo del foro de Apple [855975](https://developer.apple.com/forums/thread/855975) (caso «İ» turca, certificado gestionado en la nube, FB24633162).

**Qué hipótesis quedan descartadas:**

- **La firma de proveedor de los frameworks:** el archivo ad hoc no cambia nada.
- **La versión de Xcode:** 26.3 y 26.6 fallan igual.
- **`unzip`:** con `ditto` el resultado es el mismo.

**Contraste (solo lectura, sin modificar otras apps):** Galería subió con éxito a TestFlight el 28-11-2026 ([ejecución 46198480821](https://github.com/lffelinx-web/Galer-a-FV-Nas/actions/runs/46198480821): «Successfully uploaded the new binary to App Store Connect»).

- Usa el mismo método de credenciales y un IPA con frameworks embebidos, pero firma con un **certificado Apple Distribution local** (fastlane match), no con la firma en la nube.
- Es una fuerte indicación de que el defecto está en la **firma en la nube**. No se ha verificado que el Team ID sea el mismo, porque está en los secretos de Galería, ni el DR de sus binarios.

### 12.2 Incidencia de privacidad (corregida en `0c1f242`)

- **Qué pasó:** el informe de v4 (artefacto `16029785835`, ejecución 47746088822) incluyó los registros detallados de distribución de Xcode. Contienen el nombre del titular en formas que el filtro por patrón no cubría (p. ej., como nombre de equipo).
- **Lo que no se filtró:** el **registro** de la ejecución no contiene el nombre. Los de v2 y v3 tampoco.
- **Corrección:**
  - esos registros ya **no se publican**;
  - el nombre se obtiene del certificado durante el trabajo, en un archivo privado que se borra al terminar, y se elimina **literalmente, en NFC y en NFD**, de todo el informe;
  - un archivo que lo siga conteniendo se elimina del informe.

**Elementos públicos con el nombre (propuesta de borrado; no ejecutado):**

| Elemento | Orden propuesta |
| --- | --- |
| Artefacto `16029785835` (v4) | `gh api -X DELETE repos/lffelinx-web/Qsym/actions/artifacts/16029785835` |
| Artefacto `16018587250` (build 1) | `gh api -X DELETE repos/lffelinx-web/Qsym/actions/artifacts/16018587250` |
| Registro de la ejecución 47722991435 (build 1) | `gh api -X DELETE repos/lffelinx-web/Qsym/actions/runs/47722991435/logs` |

### 12.3 Opciones de corrección (requieren autorización de LF’AZ)

| # | Opción | Qué implica | Autorización necesaria |
| --- | --- | --- | --- |
| **1** | **Firma con un certificado Apple Distribution local** en un llavero temporal (como Galería), en lugar de la firma en la nube | 2 secretos más en `testflight` (`.p12` en Base64 y su contraseña) y un perfil App Store de `com.lfaz.qsym` asociado a ese certificado. Origen del certificado: (a) LF’AZ exporta por su vía habitual un certificado vigente del equipo, o (b) se genera uno nuevo para QSym, con CSR desde Windows y un cupo limitado por equipo. Antes de subir nada se exigen la verificación por binario (incluida la comparación NFC/NFD) y la validación de Apple | Usar o generar el certificado, crear el perfil y cargar los secretos |
| 2 | Transliteración ASCII del nombre de la cuenta (la vía que indica DTS en el foro) | Gestión con Developer Support: corrige la firma en la nube para todas las apps. Plazo incierto | Modificar datos de la cuenta |
| 3 | Notificar a Apple (Feedback) con FB24633162 y el foro 855975 | Informativa; no desbloquea por sí sola | LF’AZ como titular |

**Recomendación técnica:** la opción 1 para desbloquear QSym, combinable con la 2 y la 3 a medio plazo. La firma en la nube seguirá fallando mientras el nombre lleve ese carácter. La verificación local detecta ahora ese fallo antes de cualquier envío.

**CI de la corrección de privacidad:** [47749808882](https://github.com/lffelinx-web/Qsym/actions/runs/47749808882) sobre `0c1f242`, en verde en el segundo intento. El primero falló por «Timed out while evaluating UI query» en `test01`, un fallo intermitente del simulador sin relación con el cambio, que solo toca scripts de distribución.

## 13. Firma local aprobada (opción 1): implementación para `identity-preview/v5`

LF’AZ aprobó la opción 1 con estas condiciones:
- reutilizar un certificado vigente del mismo equipo cuya clave privada esté legítimamente disponible;
- no generar ni revocar certificados;
- no tocar otras apps ni el nombre de la cuenta;
- usar solo secretos del entorno `testflight`;
- borrar el llavero y el material de firma al terminar.

### 13.1 Certificado elegido

- **Certificado:** Galería y Horizonte (solo lectura) firman con el mismo certificado Apple Distribution, ID `KU44C648PA`.
- **Almacén:** fastlane match, rama `certificados` de sus repositorios. Formato v2, AES-256-GCM, con contraseña igual a SHA-256 de la `.p8` de App Store Connect.
- **Clave privada:** la tiene LF’AZ, titular de ese almacén. No hace falta un certificado nuevo, así que el cupo del equipo queda intacto.
- **Comprobación de equipo, doble y bloqueante en cada ejecución:**
  1. Localmente: OU del certificado = `DQ8GKWMTSV`.
  2. En App Store Connect: el certificado tiene que figurar, con el mismo DER, entre los de distribución vigentes del equipo de la clave de API. Esto descarta un certificado revocado o de otro equipo.
- **Observación de seguridad, sin acción** (no se modifican otras apps): ese almacén cifrado está en repositorios públicos. Su seguridad depende por completo de que la `.p8` siga siendo secreta.

### 13.2 Funcionamiento (`scripts/dist/signing.sh`, `asc-profile.py`)

1. **Validación del `.p12`:** se decodifica el secreto y se verifica que contiene exactamente un certificado y una clave. El certificado tiene que ser de distribución, del equipo `DQ8GKWMTSV`, emitido por WWDR, con la extensión de Apple, vigente y con una clave privada que le corresponda. Nunca se imprime el sujeto.
2. **Registro del nombre:** el nombre del titular se guarda en el archivo privado de `redact.sh` antes de compilar.
3. **Comprobación en App Store Connect:** API con la clave del equipo, solo lectura salvo la creación del perfil. Se confirma el certificado y que `com.lfaz.qsym` ya existe. Se reutiliza un perfil `IOS_APP_STORE` activo que incluya el certificado o, si no hay ninguno, se crea «QSym App Store CI KU44C648PA AAAAMMDD». Nunca se borra ni se modifica nada.
4. **Comprobación del perfil:** UUID, equipo, `application-identifier`, sin dispositivos, sin `get-task-allow`, vigente y con el certificado incluido.
5. **Llavero temporal:** se crea con contraseña aleatoria, se importa el `.p12` (el archivo se borra en el acto) y se autoriza `codesign`. Se valida la cadena de confianza y se exige exactamente una identidad.
6. **Exportación:** manual (`signingStyle=manual`, certificado por SHA-1, perfil por UUID) y **sin `-allowProvisioningUpdates`**, de modo que Apple no puede volver a firmar en la nube.
7. **Verificaciones sin cambios:** perfil incrustado = perfil preparado, inspección de cada binario (que ahora exige que el CN del DR coincida byte a byte con el del certificado) y validación de Apple con `altool --validate-app`. Sin subida.
8. **Limpieza:** se ejecuta siempre, en `archive.sh` y en el paso `always()`. Elimina el llavero, restaura la lista de llaveros, borra los perfiles instalados y el estado, y comprueba que no queda nada.

`signing_mode=cloud` se conserva solo para comprobar si Apple corrige el defecto; la verificación por binario lo bloquea mientras persista. Se retira el experimento de control de v4.

### 13.3 Pruebas sin secretos (CI pública)

- **macOS (`check-distribution.sh`):** siete secretos exactos; firma local por defecto; exportación sin firma en la nube; limpieza siempre; conversión de firma ECDSA a ES256; rechazo de entradas no válidas antes de tocar el llavero; `.p12` ficticio con tildes (acepta uno coherente; rechaza otro equipo y una contraseña errónea; no publica el nombre).
- **Windows (`windows-signing-tools`):** Ruby cifra un almacén match v2 ficticio con el algoritmo literal de fastlane. Windows PowerShell 5.1 lo descifra con `Export-QSymDistributionCertificate.ps1`: clave PEM y PKCS#12; rechaza otra `.p8` y otro equipo; no publica el nombre y borra el material intermedio.

### 13.4 Privacidad

Inventario definitivo, evidencia sanitizada y borrado: [PRIVACY-INCIDENT-001](PRIVACY-INCIDENT-001.md).
**Cerrada el 2026-12-07:** LF’AZ autorizó el borrado de los tres recursos; se ejecutó y la verificación posterior dio 404 en los tres.

## 14. Build 3 firmada localmente y validada por Apple (7 de diciembre de 2026)

**Resultado:** [ejecución 47912526492](https://github.com/lffelinx-web/Qsym/actions/runs/47912526492)
desde `identity-preview/v7` (`daf2413`), 0.1.0 (3), variante `diagnostics`, firma `local`.
**Apple valida el IPA** (`altool --validate-app`). **No se ha subido** a App Store Connect
(`APPLE_UPLOAD_ENABLED=false`).

| Comprobación | Resultado |
|---|---|
| Identidad del `.p12` | Apple Distribution `KU44C648PA`, equipo correcto, WWDR, vigente hasta 2027-10-31, clave correspondiente (SHA-1 `96AA164F…0F7`) |
| App Store Connect | certificado registrado en el equipo; `com.lfaz.qsym` (`6F94XKAV4C`) |
| Perfil | **creado** «QSym App Store CI KU44C648PA 20261207», UUID `73c283f3-37a0-44a1-9f08-4d8fe9c58e4b`, vence 2027-10-31; contenido verificado e idéntico al incrustado |
| Llavero temporal | exactamente una identidad; eliminado al terminar junto con el perfil y el material de firma |
| Binarios (6) | CN del certificado y del requisito designado **ambos en NFC**: 0 de 6 con discrepancia (causa del ITMS-90035 resuelta) |
| Entitlements | todos permitidos por el perfil; sin `get-task-allow` |
| IPA validado | SHA-256 `1629d2f00522dda459e50920040d8eec213236ed8de432913a71653f3aed006b` |
| Informe público | sin el nombre del titular (sustituciones `[oculto]`); el registro no contiene ninguna identidad de firma |

**Incidencias resueltas por el camino** (ninguna llegó a compilar ni a contactar con Apple de forma
incorrecta):

1. Ejecuciones `47845834177` (4 intentos) y CI: GitHub no asignó runner `macos-26` por capacidad.
2. `47885667564`: BOM UTF-8 en los secretos cargados desde Windows → corregido en `a787ebe`
   (secretos del `.p12` regenerados; los otros cinco intactos).
3. `47889766579`: `curl` tomaba `filter[...]` como rangos → `-g` en `50a4bda` (`identity-preview/v6`).
4. `47901172268`: la relación de certificados de un perfil gestionado devolvía 404 → reutilización
   decidida por el contenido del perfil en `daf2413` (`identity-preview/v7`).

Siguiente paso (requiere autorización explícita de LF’AZ): una ejecución con subida, que valida y sube **el mismo IPA** dentro del mismo trabajo (este IPA se eliminó del runner al terminar, como exige la limpieza).

## 15. Primera distribución interna a TestFlight (7 de diciembre de 2026)

Autorizada por LF’AZ (`UPLOAD_INTERNAL_TESTFLIGHT`, aprobación manual del entorno).
[Ejecución 47918295361](https://github.com/lffelinx-web/Qsym/actions/runs/47918295361) desde
`identity-preview/v7` (`daf2413`), 0.1.0 (3), `diagnostics`, firma `local`: **subida correcta**.

| Comprobación | Resultado |
|---|---|
| Procedimiento de firma | idéntico al validado: mismo `.p12`, perfil **reutilizado** `73c283f3-37a0-44a1-9f08-4d8fe9c58e4b` |
| Binarios | 6 de 6 con CN y requisito designado coincidentes (NFC) |
| Mismo IPA | validado por Apple y subido en el mismo trabajo, SHA-256 `46525e415fb0700b6bed3d0adba5c94dd9fb70560cb97472f704f07d8a2a66bd` (comprobado contra el manifiesto antes de subir) |
| Subida | `UPLOAD SUCCEEDED with no errors`; Delivery UUID `7e7f44a0-2523-49be-8496-8ff908033323` |
| Aviso de Apple (90725) | SDK iOS 26.5: desde abril de 2027 se exigirá compilar con el SDK de iOS 27 (Xcode 27) |
| Sanitización | nombre real del certificado aplicado en el entorno protegido (NFC y NFD) a los 9 archivos del informe y al registro de subida; 0 archivos retirados por contenerlo |
| Limpieza | llavero, perfil instalado, material de firma, nombre privado e IPA eliminados del runner |
| `APPLE_UPLOAD_ENABLED` | restablecida a `false` al terminar (21:27 UTC) |

Pendiente de comprobar en App Store Connect: procesamiento de la build y su disponibilidad para el
grupo de pruebas **interno**. No se ha configurado ningún grupo externo.

## 16. Cierre de F0: SATISFACTORIO (7 de diciembre de 2026)

LF’AZ confirma que QSym 0.1.0 (3), instalada por TestFlight, supera las **seis pruebas físicas** en el
iPhone 15 Pro y el iPhone 11: persistencia de la sesión, reinicio, cierre y reapertura, detección de
desconexión, recuperación de la conectividad y transición entre redes. Huellas de sesión de
referencia: `d86b·fcea` (15 Pro) y `d007·3134` (11). Detalle en [PHYSICAL-RESULTS-F0.md](PHYSICAL-RESULTS-F0.md).

| Objetivo de F0 | Estado |
|---|---|
| Firma de distribución aceptada por Apple | ✅ firma local con `KU44C648PA` (causa del ITMS-90035 resuelta: CN y requisito designado en NFC) |
| Validación y subida del mismo IPA en un único trabajo | ✅ ejecución 47918295361 |
| Instalación interna por TestFlight en los dos iPhone | ✅ |
| Sesión anónima persistente y conectividad en dispositivos reales | ✅ seis pruebas |
| Firestore intacto | ✅ denegación total; la app la detecta («denegado por reglas») |
| Privacidad de los informes públicos | ✅ incidencia 001 cerrada; sanitización con el nombre real en el entorno protegido |

**Estado al cerrar:**
- `APPLE_UPLOAD_ENABLED=false` (comprobado tras el cierre);
- `APPLE_SIGNING_ENABLED=true`;
- siete secretos en `testflight`;
- PR #2 en borrador;
- reglas remotas sin publicar.

El procedimiento de firma local y distribución queda fijado como **procedimiento de referencia** en
[INTERNAL-DISTRIBUTION-PLAN.md](INTERNAL-DISTRIBUTION-PLAN.md) §0.

Siguiente fase, pendiente de autorización: [PLAN-001-F1-IDENTITY-PREVIEW.md](PLAN-001-F1-IDENTITY-PREVIEW.md).
