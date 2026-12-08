# Informe de integración: Identity Preview (PR #2) en `main`

> **Integrado el 2026-12-08 a las 04:33 UTC** con *merge commit*, con la autorización expresa de LF’AZ.
> F1 se cierra con las 4 reservas de [F1-CLOSURE-REPORT.md](F1-CLOSURE-REPORT.md) §8.

## 1. Condiciones comprobadas antes de fusionar

| Condición | Resultado |
| --- | --- |
| CI del último commit del PR (`6acd01e`) | ✅ Build & Test y herramienta de Windows, en *push* y en *pull_request* |
| Conversaciones del PR | ✅ 0 hilos, 0 sin resolver |
| Protecciones (`QSYM_EXPECT_SECRETS=7 verify-protections.sh`) | ✅ 14 correctas, 0 fallidas; `APPLE_UPLOAD_ENABLED=false` |
| Rama al día con `main` | ✅ `main` (`999d259`) ya estaba contenida en la rama; estado `CLEAN` |
| Fusión ligada al commit revisado | ✅ `gh pr merge --merge --match-head-commit 6acd01e…` |

Secuencia: el PR pasó de borrador a *Ready for review* y después se fusionó.

## 2. Resultado

| Dato | Valor |
| --- | --- |
| **Merge commit** | **`c0e137edae9f4f8d9464a9ca745da18bcadf42ed`** |
| Padres | `999d259` (`main` anterior) y `6acd01e` (último commit de la rama) |
| Árbol de `main` | Idéntico al de `6acd01e`: no entró ningún cambio no revisado |
| Commits en `main` | 81 |
| Rama `sprint/001-b-identity` | **Conservada** en `6acd01e` |

## 3. Conservación del historial, las etiquetas y la evidencia

- **Historial:** el *merge commit* conserva todos los commits de la rama, sin *squash* ni *rebase*.
- **Etiquetas:** las 7 etiquetas `identity-preview/v1…v7` siguen en el remoto, sin cambios, y todas apuntan a commits contenidos en `main`.

  | Etiqueta | Commit |
  | --- | --- |
  | v1 | `7fa68ad` |
  | v2 | `674482f` |
  | v3 | `d25d011` |
  | v4 | `5395312` |
  | v5 | `2c4f96e` |
  | v6 | `50a4bda` |
  | v7 | `daf2413` (builds 3 y 4) |

- **Distribución:** `distribute.yml` y `scripts/dist/` de `main` son idénticos a los de `identity-preview/v7`.
- **Evidencia en `main`:** SPRINT-001-F0-REPORT, REMOTE-SMOKE-RESULTS-F1, DISTRIBUTION-RESULTS-F1-P3, PHYSICAL-RESULTS-001-B, F1-CLOSURE-REPORT y SPEC-001-C.

## 4. CI de `main` después de la integración

✅ **CI en verde sobre `c0e137e`** ([47987471035](https://github.com/lffelinx-web/Qsym/actions/runs/47987471035)):
- Build & Test (iOS Simulator): compilación, pruebas unitarias e integración en el emulador, ensayo de despliegue y reversión de reglas, y comprobación de integridad;
- herramienta de Windows del certificado de distribución.

El workflow «B4.0 prototipo (emulador)» también terminó en verde sobre el mismo commit.

## 5. Lo que no cambió

- Reglas remotas: sin cambios (siguen las de identidad publicadas el 2026-12-07).
- Índices remotos: ninguno desplegado.
- Distribución: ninguna build nueva; `APPLE_UPLOAD_ENABLED=false`.
- Firebase en Spark, sin facturación.
- Identidades existentes (`lfaz_prueba_a`, `lfaz_prueba_b` y `smoke_cq8v9opo`): intactas.

## 6. Siguiente rama

`sprint/001-c-first-connection`, creada desde `main` (`c0e137e`), solo para C0 de
[SPEC-001-C](SPEC-001-C-FIRST-CONNECTION.md). Resultados en [C0-RESULTS-001-C.md](C0-RESULTS-001-C.md).
