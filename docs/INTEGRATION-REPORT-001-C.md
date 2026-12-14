# Informe de integración: First Connection (001-C) en `main`

> **Integrado el 2026-12-14 a las 05:31 UTC** con *merge commit* (PR #9), con la autorización expresa de LF’AZ (Resolución K2-MERGE-001).
> **Estado del sprint: COMPLETED · INTERNAL PROTOTYPE.** First Connection es un **prototipo interno validado** entre dos iPhone de prueba ([C5-REPORT-001-C5.md](C5-REPORT-001-C5.md) §9).
> **No es un producto listo para distribución pública** ni está certificado para producción. No tiene cifrado de extremo a extremo y quedan pendientes los de §8.

## 1. Referencias (SHA completos)

| Referencia | SHA |
| --- | --- |
| `main` antes de la integración | `c0e137edae9f4f8d9464a9ca745da18bcadf42ed` |
| Etiqueta `first-connection/v1` (objeto `tag`) | `07785558c7a0b848b6c3610b3129e8db1a3cee0a` → commit `429aeca69e80c59001c3f30b060e14607d7c572d` |
| K1 · Q3b-1 (`Set-QSymFirstConnectionProtections.ps1`, UTF-8 sin BOM) | `ddadd9b8bcfc4b80bc0076f1de9aea6f668a9263` |
| K1 · Q4-1 (`verify-protections.sh`, 19 comprobaciones) | `f0214b3f8be41d3714e5bc30dcd4a6d3dff5c071` |
| K1 · documentación de cierre (Q3b–Q6, C5, ROADMAP, CHANGELOG) | `426f5d10dabdc984f73f47daa20b9eb936dbf785` |
| K1 · fusión de la PR #8 en `sprint/001-c-first-connection` | `e41fa56438dd4403b8f3f6e19176ecff9be91e3f` |
| K2 · fusión de la PR #9 en `main` | **`45c9996c0db3b3c9c6e066a5daec8c3dde2288d7`** |
| Árbol de `main` = árbol de `e41fa56` = árbol de `426f5d1` | `482a528aadba9bf3f4592104e5ca480a1516c099` |

## 2. K1 · Consolidación de 001-C (PR #8 → `sprint/001-c-first-connection`)

| Paso | Resultado |
| --- | --- |
| Contenido | 3 commits, 10 archivos, +898 −6. Corrección Q3b-1, comprobación Q4-1 y documentación de cierre saneada |
| CI 49173431773, intento 1 | ❌ `test01a` se interrumpió tras un arranque agotado. Hubo 4 reinicios del ejecutor de XCUITest, y `test01b`–`01d` fallaron porque dependen del estado de `test01a`. Registrado como **I-19**, distinta de I-16 |
| CI 49173431773, intento 2 (único relanzamiento autorizado) | ✅ 308/308. Las 8 pruebas de interfaz completas. Fases 1d y 2 de `test01a`. 0 reinicios, 0 arranques agotados, 0 «Expected Failure» y 0 pruebas omitidas |
| Fusión | Merge commit `e41fa56`, vinculado a `426f5d1` (`--match-head-commit`). Árbol idéntico a `426f5d1` |
| CI 49203198300 (push al sprint) | ✅ Primer intento. Mismos criterios estrictos |

## 3. K2 · Integración en `main` (PR #9)

| Paso | Resultado |
| --- | --- |
| Ascendencia | `main` (`c0e137e`) es antecesor directo del sprint: 68 commits del sprint y 0 solo en `main` |
| Diff | 126 archivos (85 añadidos, 36 modificados y 5 eliminados), +17 726 −490. Sin binarios. Sin secretos: solo señuelos sintéticos de las pruebas de guardarraíles. Sin rutas personales. `check-doc-privacy.sh` ✅ |
| Firebase de producción | `firebase.json` y `firebase/firestore.rules` no cambian en este diff. Las reglas 001-C están en `firebase/drafts/001-c/` (ver §7) |
| CI 49210445920 (`pull_request`, `refs/pull/9/merge` = `22dec1a`) | ✅ Primer intento. Árbol compilado idéntico al aprobado. Criterios estrictos cumplidos |
| Revisión | 0 hilos, 0 revisiones y 0 comentarios pendientes. Estado `CLEAN` |
| Fusión | Merge commit `45c9996`, vinculado a `e41fa56`. Sin *squash* ni *rebase*, y sin borrar ramas |
| Autoría del commit de fusión | Dirección `noreply` de GitHub de la cuenta. Committer: GitHub, firma verificada |
| CI 49220062206 (push a `main`) | ✅ Primer intento. Criterios estrictos cumplidos |

## 4. Resultados de CI con criterios estrictos

Criterios de K1-RERUN-001:
- las 308 pruebas superadas;
- 0 fallos, 0 omitidas y 0 «Expected Failure»;
- las 8 pruebas de interfaz completas;
- `test01a` con sus fases 1d (verificación administrativa) y 2 (relanzamiento con restauración);
- un solo proceso del ejecutor, sin reinicios ni arranques agotados;
- pasos de validación superados: despliegue y reversión de reglas, C0–C4 y detención inmediata del humo;
- `QSYM_REQUIRE_NO_SKIPS=1`.

| Ejecución | Evento · commit | Pruebas | Interfaz | `test01a` 1d / 2 | Ejecutor | Resultado |
| --- | --- | --- | --- | --- | --- | --- |
| 49173431773 #2 | `pull_request` · `426f5d1` | 308/308 | 8/8 (380,0 s) | 3,8 s / 9,8 s | 1 proceso, 0 reinicios | ✅ |
| 49203198300 | push · `e41fa56` | 308/308 | 8/8 (450,5 s) | 3,3 s / 10,1 s | 1 proceso, 0 reinicios | ✅ |
| 49210445920 | `pull_request` · `22dec1a` | 308/308 | 8/8 (338,7 s) | 3,7 s / 12,5 s | 1 proceso, 0 reinicios | ✅ |
| 49220062206 | push · `45c9996` | 308/308 | 8/8 (340,0 s) | 3,5 s / 9,8 s | 1 proceso, 0 reinicios | ✅ |

**Composición de las 308 pruebas:**
- 12 + 30 + 37 + 111 + 6 + 39 de paquete;
- 65 de integración contra Firebase Emulator Suite;
- 8 de interfaz.

## 5. Protecciones

**Verificador:** `verify-protections.sh` con `QSYM_TAG_PREFIX=first-connection` y `QSYM_EXPECT_SECRETS=7`. Dio **19 correctas, 0 fallidas** antes y después de cada fusión.

**Entorno `testflight` (comprobaciones 1–3c):**
- exige un revisor y no admite que los administradores lo salten;
- solo admite la referencia `first-connection/v*`;
- tiene los 7 secretos esperados;
- `APPLE_SIGNING_ENABLED=true` y `APPLE_UPLOAD_ENABLED=false`;
- hay **0 variables a nivel de repositorio**.

**Reglas del repositorio (comprobaciones 4–4b):**
- las etiquetas `identity-preview/*` y `first-connection/*` son inmutables, y solo los administradores pueden crearlas;
- las ramas `sprint/**` no se pueden borrar ni reescribir;
- `main` exige PR, conversaciones resueltas y «Build & Test (iOS Simulator)» con la rama actualizada;
- Actions exige fijar las acciones por SHA.

## 6. Historial, etiquetas y ramas conservados

| Etiqueta | Commit |
| --- | --- |
| `first-connection/v1` | `429aeca` (QSym 0.2.0 (5)) |
| `identity-preview/v1` … `v7` | `7fa68ad`, `674482f`, `d25d011`, `5395312`, `2c4f96e`, `50a4bda` y `daf2413` |

- No se ha creado ni modificado ninguna etiqueta. Todas apuntan a commits contenidos en `main`.
- Se conservan las ramas `sprint/001-c-first-connection` (`e41fa56`) y `docs/001-c-closure` (`426f5d1`).
- No se ha reescrito el historial.

## 7. Distribución y Firebase

**Última distribución:**
- ejecución **49063464277** (`workflow_dispatch` desde `first-connection/v1`, 2026-12-13, de 03:49 a 04:03 UTC);
- generó QSym **0.2.0 (5)** para TestFlight interno, que caduca hacia el 13 de marzo de 2027. La 0.1.0 (4) caduca el 7 de marzo de 2027;
- `APPLE_UPLOAD_ENABLED=false` desde las 04:07:25 UTC del mismo día;
- K1 y K2 no han generado ninguna distribución.

**Firebase (`lfaz-qsym-dev`, plan Spark):** K1 y K2 no lo han consultado ni modificado.

**Último estado remoto confirmado:**
- **reglas (confirmadas en Q5):** las 001-C publicadas en Q2 (2026-12-09, 22:21 UTC, huella `8a4c51d9…be31f`), sin publicaciones posteriores;
- **índices (confirmados por última vez en Q3):** el índice compuesto de `conversations` y la exención de `messages.body`, configurados en Q1.

**El estado actual no se ha vuelto a verificar.**

**Desfase conocido:** `firebase.json` apunta a `firebase/firestore.rules`, que solo contiene las reglas de identidad (`e5bd7ff5…c35d`). Las reglas publicadas están en `firebase/drafts/001-c/`. Su alineación se trata aparte, en K3-B, sin despliegues.

## 8. Pendientes e incidencias abiertas

- **I-19:** interrupción de `test01a` y reinicios del ejecutor en 49173431773 #1. Causa indeterminada.
- **I-18:** escrituras en *Uso* sin documento correspondiente. Causa indeterminada, sin impacto observado en la integridad durante Q6.
- **K1-P3 (deuda prioritaria):** las pruebas de interfaz dependen de estado estático entre `test01a` y `test01b`–`01d`. Además, una prueba puede acabar como «Expected Failure» sin evaluar todas sus comprobaciones.
- **K1-P1:** saneado retroactivo de documentos ya publicados.
- **K1-P2:** `Set-QSymProtections.ps1` tiene la misma codificación ASCII latente.
- **CI:** I-1/I-7, I-2, I-6, I-10, I-12, I-13, I-15 e I-16.
- **Pruebas físicas:** prueba 12 (reinstalación), 9b (datos móviles) y O-4 (paginación física).
- **Distribución pública:**
  - Q4-2: clasificación de exportación e `ITSAppUsesNonExemptEncryption`;
  - Q4-3: SDK de iOS 27 desde abril de 2027;
  - política de privacidad;
  - revisión de Apple.

## 9. Siguiente etapa

**001-D · First Experience**, en especificación (FE-07). FE-08A queda pendiente de autorización expresa.
