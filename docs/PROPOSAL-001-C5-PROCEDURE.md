# Propuesta de procedimiento para C5 · Distribución y validación física (Sprint 001-C)

> **Propuesta. NO se ha ejecutado ningún paso.** Cada paso requiere una autorización explícita de
> LF’AZ. Hasta entonces: sin reglas ni índices remotos nuevos, sin builds, `APPLE_UPLOAD_ENABLED=false`
> y Firebase en Spark.

**Objetivo (SPEC-001-C §10, C5):** llevar la mensajería individual a `lfaz-qsym-dev` y validarla en el
iPhone 15 Pro y el iPhone 11 con las identidades `@lfaz_prueba_a` y `@lfaz_prueba_b`, sin tocar sus
QSym ID ni la identidad de humo existente.

## Punto de partida (al cerrar C4)

| Elemento | Estado |
| --- | --- |
| Reglas remotas actuales | Identidad sola, `firebase/firestore.rules`, SHA-256 `e5bd7ff5…c35d` (publicadas el 2026-12-07) |
| Reglas candidatas 001-C | `firebase/drafts/001-c/firestore.rules`, SHA-256 `8a4c51d9…be31f` = reglas de identidad **sin cambios** + bloque de mensajería |
| Reversión | A la identidad sola (`e5bd7ff5…c35d`) o a la denegación total (`61a677f4…dbff5`); ensayadas en el emulador con estado (C4) |
| Índices | `firebase/drafts/001-c/firestore.indexes.json`: compuesto `conversations` (`members` CONTAINS + `createdAt` DESC) y exención de `messages.body` |
| Pruebas de humo | `smoke-test.sh --expect messaging` (identidad + mensajería), `--expect identity` (comprueba también que la mensajería está deshabilitada) y `--expect deny-all` |
| Distribución | `distribute.yml` solo acepta etiquetas `identity-preview/v*` (ver decisión D1) |

## Secuencia propuesta

```
Q0 Verificaciones sin red ─► Q1 Índices (consola) ─► Q2 Reglas 001-C (consola) ─► Q3 Humo remoto
                                                                                     │ ❌ ─► reversión a identidad (Q-R)
Q4 Build 0.2.0 (N) ─► Q5 Validación física (2 iPhone) ─► Q6 Comprobación de solo lectura y cuota ─► informe C5
```

### Q0. Verificaciones previas, sin red (yo, en la estación Windows)

- Huellas en PowerShell (`Get-FileHash`) de las reglas candidatas, las de identidad y la denegación total.
- `smoke-test.sh --self-test` y `test-smoke-guards.sh`.
- CI en verde sobre el commit que se vaya a usar, y etiqueta propuesta (D1).
- Captura de *Firebase → Uso* (lecturas, escrituras y almacenamiento del día) **antes** de empezar.

### Q1. Índices (LF’AZ, consola de Firebase, sin CLI)

1. *Firestore → Índices → Compuestos → Crear*: colección `conversations`, `members` *Arrays*,
   `createdAt` *Descendente*, ámbito *Colección*.
2. *Exenciones de campo*: colección `messages`, campo `body`, sin índices.
3. Esperar a que el compuesto esté **«Habilitado»** (§15 P6) antes de Q3. Anotar la hora.

Los índices no conceden acceso a nada: se pueden crear con las reglas actuales.

### Q2. Publicación de las reglas 001-C (LF’AZ, consola)

- Pegar `firebase/drafts/001-c/firestore.rules` en *Firestore → Reglas* y publicar.
- Antes, comprobar la huella `8a4c51d9…be31f`. Después, anotar la hora UTC y la entrada del historial.
- Las reglas de identidad no cambian ni una línea: la CI lo comprueba en cada commit.

### Q3. Pruebas de humo remotas (yo, desde la estación Windows)

```bash
bash scripts/remote/smoke-test.sh --remote "/c/Users/luisl/Downloads/GoogleService-Info.plist" --expect messaging
```

- **Comprueba:** la regresión de identidad (P2 12/12, ahora 16 aserciones), la apertura canónica, la
  lectura «no existe» de una propia, la lista con el índice compuesto (**sin `FAILED_PRECONDITION`**),
  el envío con ULID y hora del servidor, la lectura exacta, las dos consultas de mensajes
  (ascendente y descendente), y 7 negativas (suplantación, edición, borrado, sin sesión, ajena,
  consulta de grupo).
- **Residuo (no se borra):** 2 cuentas anónimas, 2 identidades `@smoke_…`, 1 conversación entre ellas
  y 1 mensaje ficticio. Se registran en el informe.
- **Parada:** cualquier ❌ o `000`. Entonces se aplica Q-R.

### Q-R. Reversión (en cualquier momento)

- **Preferente: a la identidad sola.** LF’AZ publica `firebase/firestore.rules` (`e5bd7ff5…c35d`) y
  yo verifico con `smoke-test.sh --remote … --expect identity` (comprueba que la mensajería queda
  denegada). Las identidades siguen funcionando.
- **Extrema: denegación total** (`61a677f4…dbff5`), verificada con `--expect deny-all`.
- No se borra nada: conversaciones y mensajes quedan guardados e inaccesibles. Ensayado en C4
  (candidata → identidad → denegación total → candidata, sin pérdida de datos).

### Q4. Build interna 0.2.0 (N)

Mismo procedimiento de referencia que la 0.1.0 (4): firma local, validación de Apple antes de subir,
el mismo IPA con su SHA-256, `APPLE_UPLOAD_ENABLED=true` **solo** durante esa ejecución y `false`
comprobado al terminar. Requiere resolver D1 y D2.

### Q5. Validación física (LF’AZ, con los dos iPhone)

Con `@lfaz_prueba_a` (iPhone 15 Pro) y `@lfaz_prueba_b` (iPhone 11), solo textos ficticios:

| # | Prueba | Criterio |
| --- | --- | --- |
| 1 | Abrir la conversación desde la búsqueda en A y en B | El mismo `cid`; 1 documento |
| 2 | 10 mensajes alternos A ↔ B | Llegan en tiempo real; ≤ 3 s; el mismo orden en los dos |
| 3 | 5 mensajes simultáneos desde cada lado | El mismo orden en los dos iPhone |
| 4 | Modo avión en A, 10 mensajes, quitar el modo avión | Se ven «Enviando…» al instante; llegan una vez y en orden |
| 5 | Modo avión en A con pendientes, cerrar la app, quitar el modo avión, abrir | Se envían solos al abrir; sin duplicados |
| 6 | Reiniciar el iPhone B con mensajes por recibir | Al abrir, se pone al día sin huecos |
| 7 | Sin red en B: abrir la conversación | Historial desde la caché propia y aviso «sin conexión» |
| 8 | Historial antiguo («Cargar anteriores») | Páginas de 50, sin huecos ni repetidos |
| 9 | 4G en un iPhone y Wi-Fi en el otro, y después al revés | Igual que en la prueba 2 |
| 10 | Mensajes con emoji, banderas, RTL y acentos | Se ven idénticos en los dos |
| 11 | Regresión de identidad (perfil, búsqueda, QR, relanzamiento) | Sin cambios respecto a F1 |
| 12 | Reinstalación (informativa) | Comportamiento documentado; nunca se crea otra identidad |

**Detención:** un duplicado, una pérdida, un orden distinto o un acceso indebido detienen la
validación y se aplica Q-R.

### Q6. Comprobación de solo lectura y cuota

- *Firestore → Datos* (solo lectura): número de mensajes de la conversación A–B igual al enviado,
  sin duplicados por ID.
- *Firebase → Uso*: captura después de las pruebas, comparada con Q0 y con la proyección de C4
  (≈ 10 lecturas por mensaje, estimadas: ≈ 4 % solo la mensajería; ≈ 6 % la validación completa con humo, paginación, arranques y consola; ver Q0-RESULTS-001-C5.md §8.4).

## Decisiones previas para LF’AZ

| # | Decisión | Opciones |
| --- | --- | --- |
| D1 | Etiqueta de la build 0.2.0 | (a) Ampliar `distribute.yml` y la verificación de etiquetas para aceptar `first-connection/v*` (cambio de CI, revisable); (b) reutilizar `identity-preview/v*`, que se prestaría a confusión |
| D2 | Variante de la build | La variante `identity` (sin diagnóstico) ya incluye la mensajería; no hace falta otra |
| D3 | Orden Q2/Q4 | Recomendado: la build después del humo remoto, como en F1, para que nadie la pruebe con reglas sin validar |

## Fuera de esta propuesta

Fusionar ramas, Blaze, App Check, borrar datos de prueba, distribución externa, Conexiones,
Vínculos, QSYK, publicaciones, QSym Pulse y criptografía experimental.

## Autorizaciones que se solicitarían

| Paso | Qué se autoriza | Quién lo ejecuta |
| --- | --- | --- |
| Q1 | Crear el índice compuesto y la exención de `messages.body` en `lfaz-qsym-dev` | LF’AZ |
| Q2 | Publicar las reglas 001-C (`8a4c51d9…be31f`) | LF’AZ |
| Q3 | Humo remoto `--expect messaging`, con su residuo, y la verificación de la reversión si hiciera falta | Claude |
| Q4 | Build 0.2.0 (N) y su subida a TestFlight interno | Claude lanza; LF’AZ aprueba el entorno |
| Q5–Q6 | Validación física y comprobación de solo lectura | LF’AZ prueba; Claude documenta |
