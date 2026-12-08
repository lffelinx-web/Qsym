# Instrucciones para LF’AZ: protecciones de GitHub y secretos

> **Estado: PROTECCIONES APLICADAS Y VERIFICADAS (7 de diciembre de 2026).** LF’AZ configuró a mano el entorno, los tres rulesets y la protección de `main`. Code verificó la configuración por la API, fusionó el PR #3 con autorización y completó las siete comprobaciones sin secretos (§3.1). **Secretos: pendientes de carga por LF’AZ (§4).**

Requisitos en la estación Windows:

- **Git for Windows:** ya instalado.
- **GitHub CLI** (`gh`) autenticado como `lffelinx-web`: `gh auth status`.
- **PowerShell:** Windows PowerShell 5.1 o PowerShell 7.

## 0. Estado de partida (6 de diciembre de 2026, antes de aplicar las protecciones)

`bash scripts/github/verify-protections.sh` devuelve hoy **0 correctas, 5 fallidas**:

- no existe el entorno `testflight`;
- no hay ningún ruleset;
- `distribute.yml` no está en `main`.

Si alguien lanzara el workflow ahora, GitHub crearía `testflight` **sin protección**. Por eso las protecciones van primero.

## 1. Llevar `distribute.yml` a `main`

GitHub solo permite lanzar a mano un workflow que exista en `main`. Al lanzarlo sobre una etiqueta, usa el workflow **y el código de esa etiqueta**.

Code ha preparado un PR mínimo con **solo** `.github/workflows/distribute.yml`, en borrador.

**Para fusionarlo:**

1. Revisar el diff: un único archivo.
2. Esperar la CI en verde.
3. Marcarlo como listo y fusionarlo.

Si la protección de `main` (§2.D) ya está activa, GitHub exigirá la CI en verde y la rama actualizada.

**Orden recomendado:** aplicar §2 primero, con `-SkipMainProtection` si se prefiere fusionar antes el PR mínimo. Fusionar el PR y aplicar después la protección de `main`.

## 2. Protecciones

### Opción rápida: script (recomendada)

```powershell
cd <carpeta del repositorio Qsym>
git fetch origin; git checkout sprint/001-b-identity; git pull
powershell -ExecutionPolicy Bypass -File scripts\github\Set-QSymProtections.ps1
```

El script hace exactamente lo descrito en A–D, no carga secretos y es idempotente: no duplica nada si se repite. Revisa su contenido antes de ejecutarlo.

### Opción manual (equivalente)

**A. Entorno `testflight`:** *Settings → Environments → New environment* → `testflight`.

1. **Required reviewers:** `lffelinx-web`.
2. **Prevent self-review:** desactivado. Eres el único revisor posible; si lo activas, nadie podría aprobar.
3. **Allow administrators to bypass configured protection rules:** **desactivado**.
4. **Deployment branches and tags → Selected branches and tags → Add rule:**
   - tipo **Tag**, patrón `identity-preview/v*`;
   - ninguna rama.
5. **Environment variables:**
   - `APPLE_SIGNING_ENABLED` = `true`
   - `APPLE_UPLOAD_ENABLED` = `false`
6. **No añadir secretos todavía.**

**B. Ruleset «identity-preview tags: inmutables»:** *Settings → Rules → Rulesets → New tag ruleset*.

- **Enforcement:** Active.
- **Target:** *Include by pattern* `identity-preview/v*`.
- **Bypass list:** vacía. Nadie, ni la administración, puede mover ni borrar estas etiquetas sin desactivar antes el ruleset, que es una acción deliberada.
- **Rules:** ✅ Restrict updates · ✅ Restrict deletions · ✅ Block force pushes.

**C. Ruleset «identity-preview tags: creación»:** *New tag ruleset*.

- **Enforcement:** Active.
- **Target:** `identity-preview/v*`.
- **Bypass list:** rol **Repository admin**, modo *Always*.
- **Rules:** ✅ Restrict creations. Solo la administración puede crear etiquetas autorizadas.

**D. Ruleset «Protección de main»:** *New branch ruleset*.

- **Enforcement:** Active.
- **Target:** `main`.
- **Bypass list:** vacía.
- **Rules:**
  - ✅ Restrict deletions;
  - ✅ Block force pushes;
  - ✅ Require a pull request before merging, con 0 aprobaciones, *Dismiss stale approvals* y *Require conversation resolution*;
  - ✅ Require status checks to pass, con *Require branches to be up to date* y el check `Build & Test (iOS Simulator)`.

## 3. Verificación sin secretos (las siete comprobaciones)

```powershell
bash scripts/github/verify-protections.sh --dispatch
```

| # | Comprobación | Cómo | Esperado |
| --- | --- | --- | --- |
| 1 | Entorno protegido | Script | Revisores obligatorios, sin bypass de administradores, política personalizada |
| 2 | Solo etiquetas autorizadas | Script | Únicamente `tag:identity-preview/v*` |
| 3 | Sin secretos; variables correctas | Script | 0 secretos; `APPLE_SIGNING_ENABLED=true`, `APPLE_UPLOAD_ENABLED=false` |
| 4 | Rulesets activos | Script | Inmutables (update, deletion, non_fast_forward; sin bypass), creación (solo Admin) y protección de `main` |
| 5 | Una rama no puede distribuir | `--dispatch` lanza el workflow desde `sprint/001-b-identity` | En *Actions*, el trabajo aparece **skipped**, sin pedir aprobación |
| 6 | Etiqueta autorizada: espera aprobación y no hay secretos | Crear `identity-preview/v1` (§4 de INTERNAL-DISTRIBUTION-PLAN.md) y lanzar con `build_number=1` | *Waiting for review*. Al aprobar, pasa «Verificar referencia» (etiqueta y CI en verde) y **falla en «Configuración de Firebase»** con «Falta QSYM_GOOGLE_SERVICE_INFO_BASE64». Eso demuestra que no hay secretos |
| 7 | Etiquetas inmutables | `git push --delete origin identity-preview/v1`, o `git tag -f` y `git push -f` | **Rechazado** por el ruleset, también para la propietaria |

El script de la comprobación 1–5 debe terminar con **0 fallidas**. Code puede ejecutar las comprobaciones 1–5 cuando LF’AZ avise de que las protecciones están aplicadas, y comprobar la 6 en el registro de *Actions*.

**Límite de la verificación:** la creación de etiquetas por una cuenta **sin** permisos de administración no se puede probar desde la cuenta propietaria, que tiene bypass. Se verifica por la configuración (comprobación 4).

### 3.1 Resultado: las siete comprobaciones superadas (7 de diciembre de 2026)

**Configuración aplicada por LF’AZ:**

- entorno `testflight` con revisor obligatorio y *bypass* desactivado;
- solo la etiqueta `identity-preview/v*`;
- `APPLE_SIGNING_ENABLED=true` y `APPLE_UPLOAD_ENABLED=false`;
- tres rulesets activos.

**Actuación de Code:**

- **PR #3:** fusionado (`999d259`), con autorización y CI en verde. Un único archivo, idéntico al de la rama del sprint.
- **Etiqueta `identity-preview/v1`:** creada sobre `7fa68addc99d6bf388b7f533ff31f3e542294195`, con la CI [47717677239](https://github.com/lffelinx-web/Qsym/actions/runs/47717677239) en verde. Objeto de etiqueta `604ecd9d`.

| # | Comprobación | Evidencia | Resultado |
| --- | --- | --- | --- |
| 1 | Entorno protegido | API: `required_reviewers` = `lffelinx-web`, `can_admins_bypass=false`, `custom_branch_policies=true` | ✅ |
| 2 | Solo etiquetas autorizadas | API: única política `tag:identity-preview/v*` | ✅ |
| 3 | Sin secretos; variables correctas | API: 0 secretos; `APPLE_SIGNING_ENABLED=true`, `APPLE_UPLOAD_ENABLED=false` | ✅ |
| 4 | Rulesets activos | API, los tres activos y sin exclusiones:<br>• inmutables: update, deletion y non_fast_forward, sin *bypass*<br>• creación: solo el rol Admin<br>• `main`: PR con 0 aprobaciones, hilos resueltos, aprobaciones obsoletas descartadas y check `Build & Test (iOS Simulator)` estricto, emitido por GitHub Actions (`integration_id` 15368) | ✅ |
| 5 | Una rama no puede distribuir | [Ejecución 47717645101](https://github.com/lffelinx-web/Qsym/actions/runs/47717645101) desde `sprint/001-b-identity`: trabajo **skipped**, sin aprobación pendiente | ✅ |
| 6 | Etiqueta autorizada: aprobación obligatoria y sin secretos | [Ejecución 47719948093](https://github.com/lffelinx-web/Qsym/actions/runs/47719948093) desde `identity-preview/v1`:<br>• quedó en espera de `lffelinx-web` y LF’AZ la aprobó;<br>• pasaron la verificación de referencia (etiqueta y CI en verde), la toolchain, los guardrails y las dependencias;<br>• **falló en «Configuración de Firebase» con «Falta QSYM_GOOGLE_SERVICE_INFO_BASE64»**;<br>• archivado, firma y subida **omitidos**; la limpieza y el informe se ejecutaron. Verificado también por LF’AZ en los registros | ✅ |
| 7 | Etiquetas inmutables | `git push --delete` → «GH013 … Cannot delete this tag». `git push -f` a otro commit → «Cannot force-push to this tag / Cannot update this protected ref». La etiqueta sigue en `7fa68ad` | ✅ |

`bash scripts/github/verify-protections.sh --dispatch` termina con **14 correctas, 0 fallidas** (comprobaciones 1–5).

**Defectos del script de verificación corregidos durante el cierre** (commits `966e7c9` y `7fa68ad`):

- No comprobaba la identidad del revisor, los parámetros del PR de `main`, el check exigido ni las exclusiones.
- En la comprobación 5 leía los trabajos antes de que GitHub los publicara, y daba un falso «❌» con el trabajo en realidad omitido.

**Límite:** la creación de etiquetas por una cuenta sin permisos de administración no se ha podido ejercitar (no hay otras cuentas). Está verificada por la configuración (comprobación 4).

## 4. Carga de los cinco secretos (las siete comprobaciones ya están en verde)

Son los **cuatro secretos habituales de LF’AZ**, con los mismos nombres y formato que en Galería y Horizonte, más el de Firebase.

| Secreto | Valor | Dónde está |
| --- | --- | --- |
| `ASC_KEY_ID` | ID de la clave de API (10 caracteres) | App Store Connect → *Users and Access → Integrations → App Store Connect API* |
| `ASC_ISSUER_ID` | Issuer ID (UUID) | Misma página, arriba |
| `ASC_KEY_P8` | Contenido de `AuthKey_<ID>.p8` en texto | El `.p8` que LF’AZ conserva (el mismo que usa en sus otras apps) |
| `APPLE_TEAM_ID` | `DQ8GKWMTSV` | Fijo: el script lo usa por defecto |
| `QSYM_GOOGLE_SERVICE_INFO_BASE64` | `GoogleService-Info.plist` de `lfaz-qsym-dev`, en Base64 | Consola de Firebase → proyecto `lfaz-qsym-dev` → app iOS `com.lfaz.qsym` |

**La clave de API** debe tener un rol que permita la firma en la nube: el mismo que usa Nexum con éxito, normalmente *Admin*. Con un rol menor, la compilación fallará en «Archivar, firmar en la nube…», sin exponer nada.

### 4.1 Ejecución (PowerShell, en la estación de LF’AZ)

El script se ejecuta desde la **etiqueta inmutable** `identity-preview/v1`: es exactamente la versión revisada y no puede haberse modificado.

```powershell
# 1. Copia del repositorio en la versión etiquetada (solo lectura del código).
gh repo clone lffelinx-web/Qsym C:\Proyectos\Qsym-secretos -- --branch identity-preview/v1 --depth 1
cd C:\Proyectos\Qsym-secretos

# 2. Carga de los cinco secretos (los valores van por stdin; nada aparece en pantalla).
powershell -ExecutionPolicy Bypass -File scripts\github\Set-QSymSecrets.ps1 `
  -P8Path "C:\ruta\privada\AuthKey_XXXXXXXXXX.p8" `
  -KeyId XXXXXXXXXX `
  -IssuerId xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx `
  -GoogleServiceInfoPath "C:\ruta\privada\GoogleService-Info.plist"
```

- `-KeyId` es el ID de 10 caracteres (también forma parte del nombre del archivo `.p8`).
- `-IssuerId` es el UUID.
- Las rutas deben estar **fuera** de cualquier repositorio.

El script **se niega a cargar nada** en estos casos:

- el entorno no existe, no exige revisores o no está restringido a etiquetas;
- el `.p8` no es una clave PEM (`-----BEGIN PRIVATE KEY-----`) o tiene un tamaño anómalo;
- el plist no es de `lfaz-qsym-dev` y `com.lfaz.qsym`;
- `KeyId` o `IssuerId` tienen un formato no válido.

Al terminar escribe: «Cinco secretos (los cuatro habituales + Firebase) cargados…».

### 4.2 Comprobación (solo nombres; los valores no se pueden volver a leer)

```powershell
gh secret list --env testflight --repo lffelinx-web/Qsym
gh variable list --env testflight --repo lffelinx-web/Qsym
```

Esperado:

- **Secretos:** exactamente `APPLE_TEAM_ID`, `ASC_ISSUER_ID`, `ASC_KEY_ID`, `ASC_KEY_P8` y `QSYM_GOOGLE_SERVICE_INFO_BASE64`.
- **Variables:** `APPLE_SIGNING_ENABLED=true` y `APPLE_UPLOAD_ENABLED=false`, que **no se toca**.

Con Git Bash también se puede ejecutar `QSYM_EXPECT_SECRETS=5 bash scripts/github/verify-protections.sh`.

Después, borrar la carpeta temporal `C:\Proyectos\Qsym-secretos`. No contiene secretos, solo código público.

### 4.3 Si algo sale mal

| Situación | Qué hacer |
| --- | --- |
| Un secreto con un valor erróneo | Volver a ejecutar el script, que sobrescribe los cinco |
| Hay que retirarlos | `gh secret delete <NOMBRE> --env testflight --repo lffelinx-web/Qsym` |
| Sospecha de filtración de la `.p8` | Revocar la clave en App Store Connect (afecta a las demás apps que la usen) y crear otra |

### 4.4 Secretos 6 y 7: identidad de distribución para la firma local (informe F0 §13)

| Secreto | Contenido |
| --- | --- |
| `APPLE_DIST_CERT_P12_BASE64` | `.p12` (certificado Apple Distribution `KU44C648PA` del equipo + su clave privada) en Base64 |
| `APPLE_DIST_CERT_P12_PASSWORD` | contraseña aleatoria de 256 bits de ese `.p12`, generada por el script |

Se obtienen del almacén de fastlane match que ya usan Galería y Horizonte (rama `certificados`,
cifrado AES-256-GCM con SHA-256 de la `.p8`). El script solo lee ese almacén.

```powershell
powershell -ExecutionPolicy Bypass -File scripts\github\Export-QSymDistributionCertificate.ps1 -P8Path C:\privado\AuthKey_XXXXXXXXXX.p8
```

Requisitos y pasos:

1. Usa Git para Windows (incluye OpenSSL) y `gh` autenticado.
2. El script descifra el almacén en una carpeta temporal accesible solo para tu usuario.
3. Comprueba el certificado (distribución, equipo `DQ8GKWMTSV`, emisor WWDR, vigencia ≥ 30 días y clave correspondiente).
4. Genera un `.p12` nuevo con una contraseña aleatoria.
5. Carga los dos secretos por stdin en `testflight` y borra todo el material intermedio.

No muestra el sujeto del certificado ni valores, y se niega a sobrescribir los secretos salvo con `-Replace`.
Después: `QSYM_EXPECT_SECRETS=7 bash scripts/github/verify-protections.sh`.

## 5. Primera compilación firmada de F0 (sin subida)

Cuando LF’AZ confirme que los cinco secretos están cargados:

```powershell
gh workflow run distribute.yml --repo lffelinx-web/Qsym --ref identity-preview/v1 -f variant=diagnostics -f build_number=1
```

- Sin el parámetro `authorization`, y con `APPLE_UPLOAD_ENABLED=false`, la subida es **imposible**. Se cumplen dos condiciones independientes.
- La ejecución queda en espera de `lffelinx-web`. Al aprobarla, el workflow:
  1. verifica la referencia;
  2. instala el plist;
  3. **archiva sin firmar y exporta con la firma en la nube**;
  4. verifica el IPA firmado: equipo, `com.lfaz.qsym`, `0.1.0 (1)`, `QSymDiagnostics=YES`, `lfaz-qsym-dev`, Apple Distribution, perfil App Store y sin `get-task-allow`;
  5. publica solo el informe `qsym-identity-preview-report-<id>`.
- El paso «Subir a TestFlight» aparecerá **omitido**, y «Subida a TestFlight omitida» se ejecutará.
- **El IPA no se publica:** se borra al terminar.

Code revisará el informe (`verification.txt`, `manifest.json`, `export.log`) y entregará el SHA-256 del IPA firmado.

## 6. Reversión

| Elemento | Cómo deshacerlo |
| --- | --- |
| Secretos | `gh secret delete <NOMBRE> --env testflight --repo lffelinx-web/Qsym` |
| Entorno | *Settings → Environments → testflight → Delete* (borra también sus secretos) |
| Rulesets | *Settings → Rules → Rulesets* → desactivar o borrar |
| Clave de API comprometida | Revocarla en App Store Connect (afecta también a las apps que la usen) |
