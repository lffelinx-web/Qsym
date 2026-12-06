# Instrucciones para LF’AZ: protecciones de GitHub y secretos

> **Estado: PREPARADO, NO APLICADO.** Code no ha modificado entornos, rulesets, protecciones ni secretos. Cada paso lo ejecuta LF’AZ con la cuenta propietaria `lffelinx-web`. Los secretos se cargan **solo** después de superar el §3.

Requisitos en la estación Windows:

- **Git for Windows:** ya instalado.
- **GitHub CLI** (`gh`) autenticado como `lffelinx-web`: `gh auth status`.
- **PowerShell:** Windows PowerShell 5.1 o PowerShell 7.

## 0. Estado de partida (6 de diciembre de 2026)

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

## 4. Secretos (solo con las siete comprobaciones en verde)

Se cargan los **cuatro secretos habituales de LF’AZ** (mismos nombres y formato que en Galería y Horizonte), más el plist de Firebase. `-TeamId` vale `DQ8GKWMTSV` por defecto. Los valores viajan por stdin: nunca aparecen en pantalla, en el historial ni en la línea de órdenes.

```powershell
powershell -ExecutionPolicy Bypass -File scripts\github\Set-QSymSecrets.ps1 `
  -P8Path C:\privado\AuthKey_XXXXXXXXXX.p8 `
  -KeyId XXXXXXXXXX `
  -IssuerId xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx `
  -GoogleServiceInfoPath C:\privado\GoogleService-Info.plist
```

El script se niega a cargar nada en estos casos:

- el entorno no existe;
- el entorno no exige revisores o no está restringido a etiquetas;
- el plist no es de `lfaz-qsym-dev` y `com.lfaz.qsym`;
- la `.p8` tiene un tamaño anómalo.

Después:

```powershell
gh secret list --env testflight --repo lffelinx-web/Qsym
$env:QSYM_EXPECT_SECRETS = "5"; bash scripts/github/verify-protections.sh; Remove-Item Env:QSYM_EXPECT_SECRETS
```

Deben aparecer exactamente `APPLE_TEAM_ID`, `ASC_ISSUER_ID`, `ASC_KEY_ID`, `ASC_KEY_P8` y `QSYM_GOOGLE_SERVICE_INFO_BASE64`: los cuatro habituales de Galería y Horizonte, más Firebase.

## 5. Reversión

| Elemento | Cómo deshacerlo |
| --- | --- |
| Secretos | `gh secret delete <NOMBRE> --env testflight --repo lffelinx-web/Qsym` |
| Entorno | *Settings → Environments → testflight → Delete* (borra también sus secretos) |
| Rulesets | *Settings → Rules → Rulesets* → desactivar o borrar |
| Clave de API comprometida | Revocarla en App Store Connect (afecta también a las apps que la usen) |
