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
