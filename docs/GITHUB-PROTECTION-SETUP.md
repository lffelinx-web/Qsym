# Configuración manual de las protecciones de GitHub para la distribución interna

> **Estado: PROCEDIMIENTO, NO APLICADO.** Code no ha modificado permisos, entornos, *rulesets* ni protecciones. Cada paso lo ejecuta LF’AZ en la web de GitHub, o lo autoriza de forma específica. **No se carga ningún secreto hasta superar el §6.**

## 0. Estado actual (lectura del 6 de diciembre de 2026)

| Elemento | Estado |
| --- | --- |
| Repositorio | `lffelinx-web/Qsym`, **público**, cuenta personal |
| Entornos | **Ninguno**. Lanzar `distribute.yml` crearía `testflight` sin protección (hoy sin secretos, así que no expondría nada) |
| *Rulesets* | Ninguno |
| Protección de `main` | Ninguna (propuesta en [BRANCH-PROTECTION-PROPOSAL.md](BRANCH-PROTECTION-PROPOSAL.md), pendiente) |
| `distribute.yml` en `main` | **No está**: solo existe en `sprint/001-b-identity` |

## 1. Barreras de la distribución

1. **Código:** `distribute.yml` solo se ejecuta si `github.ref_type == 'tag'` y la referencia empieza por `refs/tags/identity-preview/v`.
   - Su primer paso, `scripts/dist/verify-ref.sh`, rechaza ramas, etiquetas ajenas y malformadas, y commits sin CI en verde.
   - La CI pública lo comprueba en cada ejecución (`check-distribution.sh`).
2. **Entorno `testflight`:**
   - solo admite etiquetas `identity-preview/v*`;
   - exige aprobación de la dirección de LF’AZ;
   - guarda los secretos, que la CI pública no ve.
3. **Ruleset de etiquetas:** solo la persona administradora puede crear, mover o borrar `identity-preview/v*`. Así nadie puede apuntar una etiqueta autorizada a otro commit.
4. **Protección de `main`:** lo que se etiqueta procede de PR revisados con la CI en verde.

## 2. `workflow_dispatch` y la rama predeterminada

GitHub solo permite lanzar a mano un workflow cuyo archivo **exista en la rama predeterminada** (`main`). Cuando se lanza sobre una referencia, por ejemplo la etiqueta `identity-preview/v1`, usa la versión del workflow **y del código** de esa referencia.

Opciones (cada una requiere **autorización específica**):

| Opción | Qué entra en `main` | Ventajas | Inconvenientes |
| --- | --- | --- | --- |
| **A. PR mínimo** (recomendada para F0) | Solo `.github/workflows/distribute.yml` | Habilita el botón sin fusionar el PR #2. La etiqueta apunta a un commit verificado de `sprint/001-b-identity` | `main` tiene un workflow cuyos scripts aún no están en `main`. No afecta: siempre se usa la versión de la etiqueta |
| B. Fusionar el PR #2 | Todo el 001-B | Estado coherente | Requiere aprobar la fusión del PR #2 |

Con la opción A, la etiqueta se crea sobre el commit aprobado:

```powershell
git tag -a identity-preview/v1 <SHA aprobado> -m "QSym 0.1.0 — Identity Preview (F0)"
git push origin identity-preview/v1
```

## 3. Entorno `testflight`

*Settings → Environments → New environment* → nombre `testflight`:

1. **Required reviewers:** `lffelinx-web`.
2. **Prevent self-review:** desactivado. En una cuenta personal, el propietario es el único revisor posible; si se activa, nadie podría aprobar.
3. **Allow administrators to bypass configured protection rules:** **desactivado**.
4. **Deployment branches and tags → Selected branches and tags → Add deployment branch or tag rule:**
   - tipo **Tag**, patrón `identity-preview/v*`;
   - **ninguna rama**.
5. **No añadir secretos todavía.**

## 4. Ruleset de etiquetas

*Settings → Rules → Rulesets → New ruleset → New tag ruleset*:

| Campo | Valor |
| --- | --- |
| Nombre | `identity-preview tags` |
| Enforcement status | **Active** |
| Target tags | *Include by pattern*: `identity-preview/v*` |
| Bypass list | Solo el rol **Repository admin** |
| Rules | ✅ Restrict creations · ✅ Restrict updates · ✅ Restrict deletions · ✅ Block force pushes |

## 5. Protección de `main`

Aplicar [BRANCH-PROTECTION-PROPOSAL.md](BRANCH-PROTECTION-PROPOSAL.md):

- PR obligatorio y CI obligatoria;
- rama actualizada antes de fusionar;
- sin *force push* ni borrado;
- conversaciones resueltas.

Si la opción A se hace **después**, el PR mínimo también tendrá que pasar la CI.

## 6. Verificación efectiva, sin secretos

Todo esto se hace **antes** de cargar secretos. Las órdenes son de solo lectura, salvo los lanzamientos indicados.

| # | Comprobación | Orden o acción | Resultado esperado |
| --- | --- | --- | --- |
| 1 | El entorno existe y está protegido | `gh api repos/lffelinx-web/Qsym/environments/testflight --jq '.protection_rules[].type, .deployment_branch_policy'` | `required_reviewers` y `custom_branch_policies: true` |
| 2 | Solo admite la etiqueta | `gh api repos/lffelinx-web/Qsym/environments/testflight/deployment-branch-policies --jq '.branch_policies[] \| [.type,.name]'` | Únicamente `["tag","identity-preview/v*"]` |
| 3 | Sin secretos | `gh api repos/lffelinx-web/Qsym/environments/testflight/secrets --jq .total_count` | `0` |
| 4 | Ruleset activo | `gh api repos/lffelinx-web/Qsym/rulesets --jq '.[] \| [.name,.target,.enforcement]'` | `["identity-preview tags","tag","active"]` |
| 5 | Una rama no puede distribuir | `gh workflow run distribute.yml --repo lffelinx-web/Qsym --ref sprint/001-b-identity -f variant=diagnostics` | El trabajo queda **omitido** (*skipped*) por la condición de etiqueta. No pide aprobación ni toca secretos |
| 6 | La etiqueta autorizada espera aprobación | `gh workflow run distribute.yml --repo lffelinx-web/Qsym --ref identity-preview/v1 -f variant=diagnostics` | *Waiting for review*. Al aprobar, pasa «Verificar referencia» y **falla en «Instalar firma»** con «Falta QSYM_DIST_CERT_P12_BASE64», lo que demuestra que no hay secretos y que la cadena funciona |
| 7 | Captura de *Settings → Environments → testflight* y del ruleset | Manual | Para el informe |

**Límites de la verificación:**

- No es posible comprobar desde la cuenta propietaria que una cuenta **sin** permisos no puede crear o mover etiquetas, porque la propietaria puede saltarse el ruleset. Se verifica por la configuración (punto 4). Si en el futuro hay colaboradores, se repite con su cuenta.
- La política del entorno (punto 2) es una segunda barrera detrás de la condición del workflow. No se puede ejercitar por separado sin debilitar la primera, así que se verifica por la API.

Solo con las siete comprobaciones correctas se cargan los secretos ([INTERNAL-DISTRIBUTION-PLAN.md](INTERNAL-DISTRIBUTION-PLAN.md) §5), y la subida a TestFlight sigue necesitando su autorización propia.
