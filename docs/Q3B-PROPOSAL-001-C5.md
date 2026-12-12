# Q3b · Propuesta — protecciones de GitHub para First Connection (C5 de 001-C)

> **Estado:** propuesta. **No aplicada.** No se ha modificado nada en GitHub; todo lo de §1 se obtuvo con
> lecturas (`gh api`, `verify-protections.sh` y el script de §3 en modo plan).
> **Autoriza:** LF’AZ. **Aplica:** LF’AZ, con la cuenta propietaria `lffelinx-web`.
> **Precede a:** Q4 (build 0.2.0 y etiqueta `first-connection/v1`), que necesita su propia autorización y,
> antes, la investigación de I-1, I-2 e I-3.

## 1. Estado actual (leído el 2026-12-10)

| Elemento | Estado |
| --- | --- |
| Repositorio | Público; rama por defecto `main` |
| Ruleset «Protección de main» | Sin borrado ni reescritura; PR obligatorio (0 aprobaciones, conversaciones resueltas, aprobaciones obsoletas descartadas); exige «Build & Test (iOS Simulator)» con la rama actualizada; sin bypass |
| Rulesets `identity-preview/v*` | «inmutables» (`update`, `deletion`, `non_fast_forward`; sin bypass) y «creación» (`creation`; bypass solo del rol Admin) |
| Rulesets `first-connection/v*` | **No existen** |
| Rama `sprint/001-c-first-connection` | **Sin protección**: se puede borrar o reescribir (*force push*) |
| Entorno `testflight` | Revisor obligatorio `lffelinx-web`; `can_admins_bypass=false`; **única política `tag:identity-preview/v*`** |
| Secretos de `testflight` | 7 (solo se leyeron los nombres); ninguno a nivel de repositorio |
| Variables de `testflight` | `APPLE_SIGNING_ENABLED=true`, **`APPLE_UPLOAD_ENABLED=false`** |
| Etiquetas | `identity-preview/v1`…`v7`; ninguna `first-connection/*` |
| Actions | Permisos por defecto de solo lectura; Actions no puede aprobar PR. Todas las acciones de los workflows están fijadas por SHA, pero la fijación **no es obligatoria** (`sha_pinning_required=false`) |
| Seguridad | Secret scanning y *push protection* activados |
| `distribute.yml` | Solo `workflow_dispatch`; el trabajo exige `refs/tags/first-connection/v*`, y `verify-ref.sh` exige `first-connection/vN` |

**Verificador:**
- `verify-protections.sh` con `QSYM_EXPECT_SECRETS=7`: **14/14**. El estado de F1 está intacto.
- Con `QSYM_TAG_PREFIX=first-connection`: **13/16**. Fallan exactamente P1, P2 y P3.

**Barreras de una ejecución de distribución desde `first-connection/v*`, hoy:**
1. el trabajo solo corre desde etiquetas `first-connection/v*`;
2. `verify-ref.sh` lo vuelve a comprobar;
3. el entorno **rechaza** esas etiquetas, porque solo admite `identity-preview/v*`.

La tercera es la que hoy impide Q4 y la que Q3b debe sustituir **sin dejar un intervalo sin restricción**.

## 2. Protecciones propuestas

### Necesarias para Q4

| # | Protección | Configuración | Por qué |
| --- | --- | --- | --- |
| **P1** | Ruleset «first-connection tags: inmutables» | `refs/tags/first-connection/v*`; reglas `update`, `deletion` y `non_fast_forward`; **sin bypass** | La etiqueta de la 0.2.0 no se podrá mover ni borrar, igual que `identity-preview/v1…v7` |
| **P2** | Ruleset «first-connection tags: creación» | Mismo patrón; regla `creation`; bypass **solo** del rol Admin (`RepositoryRole:5`) | Solo LF’AZ crea etiquetas de distribución |
| **P3** | Entorno `testflight` | **Primero** se añade `tag:first-connection/v*` y **después** se retira `tag:identity-preview/v*`. Revisor, `can_admins_bypass=false`, secretos y variables sin cambios | El entorno solo entrega secretos a etiquetas de la 0.2.0, y nunca queda sin restricción |

Los rulesets de `identity-preview/v*` **se conservan**: las etiquetas v1…v7 siguen siendo inmutables.
Tras P3, la 0.1.0 ya no se puede volver a distribuir desde ellas, lo que es intencionado.

### Recomendadas (independientes, a decisión de LF’AZ)

| # | Protección | Configuración | Por qué | Efecto en el trabajo |
| --- | --- | --- | --- | --- |
| **P4** | Ruleset «ramas sprint: sin borrado ni reescritura» | `refs/heads/sprint/**`; reglas `deletion` y `non_fast_forward`; sin bypass | La rama First Connection contiene todo C0–C5 y el commit que se etiquetará en Q4, y no está fusionada. Hoy podría borrarse o reescribirse | Ninguno: solo se hacen *push* normales y el *force push* ya está prohibido. Para borrar la rama al cerrar el sprint habría que retirar P4 |
| **P5** | Fijación obligatoria de acciones por SHA | Ajuste de Actions `sha_pinning_required=true` | Hace obligatorio lo que ya se cumple: un workflow futuro no podrá usar una acción por etiqueta movible | Ninguno hoy: las 2 acciones que usan los workflows (`actions/checkout` y `actions/upload-artifact`) ya están fijadas por SHA. Comprobado |

### Fuera de esta propuesta, conscientemente

- **Revisor distinto del autor** (`prevent_self_review`): LF’AZ es el único revisor; activarlo bloquearía
  toda distribución.
- **Aprobaciones obligatorias en `main`:** no hay un segundo revisor. Sigue en 0, con la CI obligatoria.
- **Restringir las acciones permitidas** (*selected actions*): más mantenimiento que beneficio mientras
  P5 garantice la fijación por SHA.
- **Dependabot:** fuera del alcance de C5.

## 3. Aplicación

**Herramienta:** `scripts/github/Set-QSymFirstConnectionProtections.ps1`, preparada en Q0.
- Sin `-Apply` solo lee y muestra el plan. Comprobado de nuevo hoy:

  ```
  · (plan) Ruleset «first-connection tags: inmutables»
  · (plan) Ruleset «first-connection tags: creación»
  · (plan) Entorno testflight: añadir tag:first-connection/v*
  · (plan) Entorno testflight: retirar tag:identity-preview/v*
  ```

- Se detiene si `APPLE_UPLOAD_ENABLED` no es `false`.
- No carga secretos.
- Es idempotente: lo que ya existe no se duplica.

**Si LF’AZ aprueba P4 o P5:** antes de aplicar, se añaden al script como pasos opcionales (`-SprintBranches`
y `-RequireShaPinning`), y `verify-protections.sh` se amplía para comprobarlos. Ese cambio de scripts se
revisa en su propio commit, con CI, antes de ejecutar nada.

**Orden de aplicación (LF’AZ, en la estación Windows):**

1. Plan, de nuevo, inmediatamente antes:
   `powershell -ExecutionPolicy Bypass -File scripts\github\Set-QSymFirstConnectionProtections.ps1`
2. Aplicar: el mismo comando con `-Apply`. El orden interno es P1 → P2 → P3 (añadir) → P3 (retirar).
3. P4 y P5, si se aprobaron, con sus opciones.

## 4. Verificación

1. Ejecutar `QSYM_TAG_PREFIX=first-connection QSYM_EXPECT_SECRETS=7 bash scripts/github/verify-protections.sh`.
   Esperado: **16/16**, con los rulesets P1 y P2 sin exclusiones, la única política del entorno
   `tag:first-connection/v*`, revisor sin bypass, 7 secretos y `APPLE_UPLOAD_ENABLED=false`.
2. Lectura directa con `gh api`:
   - rulesets: los dos de `first-connection`, los dos de `identity-preview` y el de `main`;
   - políticas del entorno;
   - P4 y P5, si se aplicaron.
3. **Prueba manual de inmutabilidad:** no puede hacerse en Q3b, porque exigiría crear una etiqueta
   `first-connection/v*` y eso no está autorizado. Se hará en Q4, justo después de crear `first-connection/v1`:
   mover o borrar la etiqueta debe ser rechazado.
4. **Equivalencia ya probada:** el mecanismo es idéntico al de `identity-preview/v*`, cuya prueba de
   inmutabilidad (prueba 7: «GH013 … Cannot delete this tag») se superó en F1 ([GITHUB-PROTECTION-SETUP](GITHUB-PROTECTION-SETUP.md)).
5. **Distribución:** no se lanza ninguna. Los permisos de lectura de la CI no cambian; la CI del commit
   que publique los resultados lo confirma.

## 5. Reversión

| Protección | Reversión | Riesgo |
| --- | --- | --- |
| P1 y P2 | Borrar los dos rulesets `first-connection` | Ninguno: solo añaden restricciones |
| P3 | Añadir de nuevo `tag:identity-preview/v*` y, después, retirar `tag:first-connection/v*` | El entorno nunca queda sin política |
| P4 | Borrar el ruleset de ramas `sprint/**` | Ninguno |
| P5 | `sha_pinning_required=false` | Ninguno |

Ninguna reversión toca secretos, variables ni las etiquetas `identity-preview/v1…v7`.

## 6. Qué no hace Q3b

- No crea etiquetas.
- No lanza `distribute.yml` ni genera builds.
- No toca secretos ni `APPLE_UPLOAD_ENABLED`, que sigue en `false`.
- No modifica `main` ni fusiona ramas.
- No toca Firebase: Spark, reglas, índices.

## 7. Decisiones para LF’AZ

| # | Decisión | Recomendación |
| --- | --- | --- |
| E1 | Aplicar P1, P2 y P3 | **Sí**: son condición necesaria para Q4 |
| E2 | Aplicar P4 (ramas `sprint/**`) | **Sí**: protege el trabajo de 001-C sin coste |
| E3 | Aplicar P5 (fijación por SHA obligatoria) | **Sí**: sin efecto sobre los workflows actuales |
| E4 | Quién ejecuta `-Apply` | **LF’AZ**, como en F1. Las protecciones son ajustes de administración de su cuenta |

## 8. Incidencias pendientes antes de Q4 (sin cambios de criterio)

| # | Apariciones |
| --- | --- |
| I-1 | 48340860970 · 1; 48458496729 · 1 |
| I-2 | 48372319812 · 2 |
| I-3 | 48466675076 · 1 (4 pruebas); **48489344284 · 1** (segunda aparición: `NetworkInterruptionTests.swift:28`) |

**Detalle de la segunda aparición de I-3:**
- **Dónde falló:** en el alta inicial `createIdentity`, que pasa por `TCPToggleProxy` en modo normal
  (`forward`), antes de simular ningún corte.
- **Error:** `.temporarilyUnavailable`. En la primera aparición fue `.timedOut`.
- **Patrón común:** el tráfico normal a través del proxy de las pruebas no llegó al emulador.
- **Alcance:** es una pista, no una conclusión. No se atribuye todavía al entorno.

La investigación de I-1, I-2 e I-3 sigue siendo **obligatoria antes de Q4**.

## 9. Procedimiento definitivo (C5, tras la integración de la PR #4)

> **Estado:** scripts ampliados para P4 y P5 (autorizado por LF’AZ). **Protecciones no aplicadas**: nada de
> GitHub ha cambiado. La aplicación la realiza LF’AZ personalmente desde Windows. Q4 sigue sin autorización.

### 9.1 Cambios en los scripts

| Script | Cambio |
| --- | --- |
| `verify-protections.sh` | Con `QSYM_TAG_PREFIX=first-connection` comprueba también **P4** (ruleset «ramas sprint: sin borrado ni reescritura»: `refs/heads/sprint/**`, `deletion` y `non_fast_forward`, sin bypass y sin exclusiones) y **P5** (permisos de Actions `true/all/true`: habilitado, todas las acciones, fijación por SHA obligatoria). Exige además que el número de correctas sea exactamente el esperado |
| `Set-QSymFirstConnectionProtections.ps1` | Opciones `-SprintBranches` (P4) y `-RequireShaPinning` (P5). Sin `-Apply` solo muestra el plan. P5 conserva `enabled` y `allowed_actions` y se detiene si Actions no está habilitado. Sigue deteniéndose si `APPLE_UPLOAD_ENABLED` no es `false` y no carga secretos |

### 9.2 Número de comprobaciones esperadas

| Modo | Esperadas | Desglose |
| --- | --- | --- |
| `identity-preview` (estado actual, F1) | **14** | 8 del entorno · 3 rulesets (2 de `identity-preview` y el de `main`) · 2 de detalle de `main` · `distribute.yml` en `main` |
| `first-connection` (tras Q3b) | **18** | las 14 · P1 y P2 (2 rulesets) · P4 (1 ruleset) · P5 (1). P3 se comprueba en la n.º 2, que pasa a exigir `tag:first-connection/v*` |
| Con `--dispatch` | +1 | No se usa en Q3b: lanzaría `distribute.yml` |

**Lectura previa, sin cambios (2026-12-12):**
- `identity-preview`: **14/14**.
- `first-connection`: **13/18**. Fallan exactamente P1, P2, P3 (comprobación 2), P4 y P5.
- Plan del script con `-SprintBranches -RequireShaPinning`: los seis pasos previstos, sin cambios.
- Comprobado antes de proponer P5: las 8 ramas remotas usan solo `actions/checkout` y `actions/upload-artifact`, fijadas por SHA.

### 9.3 Aplicación (LF’AZ, en la estación Windows, desde la raíz del repositorio actualizado)

1. Lectura previa: `QSYM_EXPECT_SECRETS=7 bash scripts/github/verify-protections.sh` → **14/14**.
2. Plan: `powershell -ExecutionPolicy Bypass -File scripts\github\Set-QSymFirstConnectionProtections.ps1 -SprintBranches -RequireShaPinning`.
   Deben aparecer los seis pasos: P1, P2, P3 (añadir), P3 (retirar), P4 y P5.
3. Aplicar: el mismo comando con `-Apply`. Orden interno: P1 → P2 → P3 (añadir) → P3 (retirar) → P4 → P5.
   Si un paso falla, el script se detiene y los siguientes no se aplican. Se corrige y se vuelve a ejecutar:
   lo que ya existe no se duplica.
4. Verificación: `QSYM_TAG_PREFIX=first-connection QSYM_EXPECT_SECRETS=7 bash scripts/github/verify-protections.sh` → **18/18**.
5. Se comprueba que no cambiaron los siete secretos, el revisor obligatorio, `can_admins_bypass=false` ni
   `APPLE_UPLOAD_ENABLED=false`. Todos están incluidos en las 18 comprobaciones.
6. La siguiente ejecución de la CI en First Connection confirma que P5 no afecta a los workflows.

### 9.4 Reversión (LF’AZ, con la cuenta propietaria)

Se listan los identificadores sin modificar nada:
- rulesets: `gh api repos/lffelinx-web/Qsym/rulesets --jq '.[] | [.id, .name] | @tsv'`;
- políticas del entorno: `gh api repos/lffelinx-web/Qsym/environments/testflight/deployment-branch-policies --jq '.branch_policies[] | [.id, .type, .name] | @tsv'`.

| Protección | Reversión |
| --- | --- |
| P5 | `gh api --method PUT repos/lffelinx-web/Qsym/actions/permissions -F enabled=true -f allowed_actions=all -F sha_pinning_required=false` |
| P4 | `gh api --method DELETE repos/lffelinx-web/Qsym/rulesets/<id de «ramas sprint: sin borrado ni reescritura»>` |
| P3 | **Primero** `gh api --method POST repos/lffelinx-web/Qsym/environments/testflight/deployment-branch-policies -f name='identity-preview/v*' -f type=tag`; **después** `gh api --method DELETE repos/lffelinx-web/Qsym/environments/testflight/deployment-branch-policies/<id de tag:first-connection/v*>`. El entorno nunca queda sin política |
| P1 y P2 | `gh api --method DELETE repos/lffelinx-web/Qsym/rulesets/<id>` de cada ruleset `first-connection` |

- **Orden de reversión:** el inverso al de aplicación, P5 → P4 → P3 → P2 → P1. Se puede revertir una sola protección.
- **Verificación tras revertirlo todo:** `QSYM_EXPECT_SECRETS=7 bash scripts/github/verify-protections.sh` → **14/14**.
- Ninguna reversión toca secretos, variables ni las etiquetas `identity-preview/v1…v7`.

## 10. Candidato de distribución de Q4 y compatibilidad con P1–P5 (solo lectura, 2026-12-12)

> LF’AZ considera `b83588b` un candidato válido para una evaluación posterior. **No se crea ninguna etiqueta y Q4 no está autorizado.**

### 10.1 Equivalencia con `af4e35a`

- `git diff b83588b af4e35a`: vacío. Los dos tienen el mismo árbol, `079dd24`.
- `af4e35a` es la fusión de la PR #5 (padres `4d406a6` y `b83588b`).
- `b83588b` está en la historia de First Connection.

### 10.2 Procedencia de la CI satisfactoria

| Dato | Valor |
|---|---|
| Ejecución | 49011092834, evento `pull_request` (PR #5), intento 1 |
| Commit probado | `ccc12ee`, la fusión de prueba de `b83588b` sobre `4d406a6` que GitHub crea para la PR. La base no cambió antes de fusionar, así que su árbol es el de `b83588b` |
| Trabajos | Windows, iOS (unitarias, integración 65, interfaz 8, ensayo de reglas, detención inmediata) e I-3 · R3/R4: **todos en verde en la misma ejecución**, 0 omitidas con `QSYM_REQUIRE_NO_SKIPS=1` |
| Guardián `verify-ref.sh` | Cuenta las ejecuciones de `ci.yml` con éxito cuyo `head_sha` es el commit etiquetado: `b83588b` → **1**; `af4e35a` → **0** |

**Matiz:** la ejecución satisfactoria es de la PR, no de un `push` a First Connection (C5-EXPERIMENTAL-ACCEPTANCE §1).

### 10.3 `distribute.yml` frente a P1–P5

Con un lanzamiento a mano sobre una etiqueta, GitHub ejecuta el workflow **de esa etiqueta**. Basta con que exista en `main` para poder lanzarlo, y existe.
- **En `b83588b`:** el trabajo `first-connection` solo corre con etiquetas `refs/tags/first-connection/v*`, usa el entorno `testflight` y tiene permisos `contents: read` y `actions: read` (los que necesita `verify-ref.sh`).
- **En `main`:** sigue la versión 0.1.0, que no se usa con estas etiquetas.

| Protección | Efecto sobre la distribución desde `first-connection/v1` → `b83588b` | Compatible |
|---|---|---|
| P1 (etiquetas inmutables) | La etiqueta no se podrá mover ni borrar: si se crea por error, se pasa a `v2` | Sí |
| P2 (creación solo Admin) | La crea LF’AZ con la cuenta propietaria | Sí |
| P3 (entorno solo `tag:first-connection/v*`) | Es la protección que **permite** la ejecución: hoy el entorno la rechaza antes de entregar ningún secreto | Sí (necesaria) |
| P4 (ramas `sprint/**`) | Sin efecto: la distribución no escribe en ramas | Sí |
| P5 (acciones fijadas por SHA) | `distribute.yml`, `ci.yml` y `b4-prototype.yml` usan solo `actions/checkout@3d3c42e…` y `actions/upload-artifact@cf430e0…`, fijadas por SHA, en `b83588b` y en `main` | Sí |

**Barreras que quedan en Q4**, sin cambios:
- `APPLE_UPLOAD_ENABLED` (hoy `false`);
- la entrada `authorization = UPLOAD_INTERNAL_TESTFLIGHT`;
- el revisor obligatorio del entorno.
