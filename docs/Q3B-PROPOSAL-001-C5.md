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
