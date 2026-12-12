# C5 · Plan de recuperación de First Connection (001-C)

> **Estado:** propuesta para aprobación de LF’AZ. **No se ha aplicado nada.**
> - Q3b sigue suspendido y Q4 no está autorizado.
> - Firebase sigue en Spark y `APPLE_UPLOAD_ENABLED=false`.
> - **Ningún criterio de aceptación existente cambia sin aprobación expresa.** Lo que, de aprobarse, cambiaría cómo se evalúa un criterio está marcado **[requiere aprobación de criterio]**.
>
> Fuentes:
> - `SPEC-001-C-FIRST-CONNECTION.md` §10 (criterios de cada etapa);
> - `PROPOSAL-001-C5-PROCEDURE.md` (Q0–Q6);
> - `Q3B-PROPOSAL-001-C5.md`;
> - `Q2-RESULTS-001-C5.md` §6 (incidencias);
> - `I3-COMPARATIVE-001-C5.md` §18 (clasificación) y §19 (corrección de I-8).

## 1. Punto de partida

**Hecho:**
- Q0–Q3: índices, reglas 001-C publicadas y humo remoto 36/36 sin reversión.
- Q3b (protecciones de GitHub para `first-connection/v*`): propuesto y suspendido.

**Pendiente:**
- Q4: build 0.2.0 desde la etiqueta `first-connection/v1`.
- Q5: validación física con los dos iPhone.
- Q6: comprobación de solo lectura y cuota.

**Criterio común de todas las etapas (SPEC §10):** CI en verde, un informe por etapa y autorización para pasar a la siguiente.

**Defecto de producto demostrado:** I-8, un bloqueo del hilo principal al cancelar el flujo en vivo de mensajes durante una entrega. Su corrección está en `investigation/i3-tcp-proxy` (§19). En la ejecución 48893519272 la variante anterior se bloqueó en 5 de 5 y la corregida pasó 5 de 5 (I3-COMPARATIVE §19.6).

**Mismo patrón, no corregido (fuera de la autorización):** `FirestoreConversationRepository.conversations(of:)`, `:159`.

**Verificador de lo compilado:** la versión de `2023f23` resultó no válida (su control positivo falló en las 7 comprobaciones de la ejecución 48893519272). La versión corregida, con `swift demangle`, quedó validada en `compcheck` (ejecución 48909019198, I3-COMPARATIVE §19.7): distingue las 5 configuraciones con sus controles positivo y negativo. La ejecución de R3/R4 sigue pendiente de su trabajo.

## 2. Incidencias: qué bloquea Q4

### 2.1 Bloqueantes obligatorias

| # | Por qué bloquea | Condición verificable para dejar de bloquear |
|---|---|---|
| **I-8** | Defecto demostrado en el código de producción, con efecto posible en la app: hilo principal bloqueado | Las tres condiciones siguientes |
| | | (1) §19 en verde: 7/7 unitarias; `cancelDuringDelivery` en verde en las 5 ejecuciones corregidas, mientras la variante anterior se bloquea en al menos 1 de 5; 30/30 `accumulatedThreeHundred`; el trabajo `ios` sin omisiones |
| | | (2) La corrección está integrada en First Connection con las condiciones de §4 |
| | | (3) Pasa la prueba física F-1 de §7 |
| **Patrón de I-8 en `conversations(of:)`** | Es el mismo código que causó I-8 (`remove()` síncrono en `onTermination`) en un flujo de producción: la lista de conversaciones. No se ha visto colgarse, pero no hay nada que lo impida | Corrección equivalente (mismo `LiveListenerLifecycle`) con su prueba de regresión. **Requiere una autorización nueva**, porque es otro archivo de producción. *Propuesta: tratarlo como bloqueante* |
| **I-3 / I-11** | La infraestructura de pruebas (`TCPToggleProxy` e `I3EchoServer`, ambos con `NWListener`) falla de forma intermitente, así que **la CI no queda en verde**, que es criterio común. R3 y R4 siguen siendo obligatorias para aceptar I-3 | La propuesta de §3 aplicada y aceptada: R1–R7 en verde y R3/R4 compiladas y ejecutadas en el mismo trabajo. No afecta al producto: la app no usa `NWListener` |
| **I-6** (motor de sincronización, `SyncEngineTests`) | En la ejecución 48893519272 reapareció en 7 pruebas (y en 48909019198, en otras 3 con otra firma) y, en una de ellas (línea 231), el doble registró **una llamada a `store` de más con el mismo MessageID** donde la prueba exige que no se lance otro intento. Según el límite que este plan proponía para I-6, una aparición en una prueba que compruebe duplicados bloquea. No hay evidencia de duplicado en un servidor: la prueba usa un doble | Que se explique la llamada de más con evidencia (instrumentación como la de I-9, **requiere autorización**) y que se demuestre que no puede producir un duplicado ni una pérdida en el servidor. No se declara resuelta por su ausencia |

### 2.2 Susceptibles de aceptación controlada de riesgo **[requiere aprobación de criterio]**

No se declaran resueltas: siguen abiertas, registradas y vigiladas en cada ejecución. Aceptar el riesgo significaría que su aparición aislada, **con la misma firma ya registrada**, no impide Q4 si se cumplen todas las demás condiciones.

| # | Justificación | Límite de la aceptación |
|---|---|---|
| **I-1, I-7** (`.outcomeUnknown` contra el emulador) | `.outcomeUnknown` es un estado diseñado y visible del producto: el reintento usa el mismo `MessageID`, y el servidor lo deduplica en la transacción (`alreadyStored`). No hay pérdida ni duplicado por diseño. Cero apariciones en 40 y 79 ejecuciones con traza (fase 4) | Que el mensaje acabe duplicado, perdido o mostrado a otra identidad deja de ser aceptable y pasa a bloquear |
| **I-2** (más intentos abandonados de lo esperado) | Cero apariciones en 30 ejecuciones con límite. El servidor no tuvo duplicados en ninguna aparición | Más de un documento por `MessageID` en el servidor bloquea |
| **I-9** (llamadas a `store` distintas tras el relanzamiento) | El servidor tenía exactamente los 20 mensajes, en orden. La instrumentación de §19.3 dirá si fue una llamada de más o un orden distinto | **Bloquea mientras no se sepa.** Solo podría aceptarse si el detalle de I-9 muestra una llamada extra deduplicada (`alreadyStored`) sin efecto en el servidor. Un orden distinto o un mensaje sin enviar bloquean |
| **I-10** (espera de `SyncEngineTests.foreignNeverSent`) | Prueba unitaria del motor con un doble. Usa una pausa fija de 200 ms (hecho, no causa) | Una aparición en una prueba que compruebe duplicados o pérdidas bloquea |
| **I-4, I-5, I-12** (XCUITest: asertos de segundo plano, `.timedOut` de 63–67 s y captura de pantalla que no vuelve) | Infraestructura de interfaz y de red del emulador, sin efecto demostrado en el producto | Bloquea si aparece en la validación física |

**Cómo se evaluaría «CI en verde» [requiere aprobación de criterio]:**
- El commit que se etiquete debe tener **una ejecución completa en verde en un solo intento**.
- Si un intento falla solo por una incidencia de 2.2 con la misma firma, se registra en la tabla de incidencias, no se oculta, y se permite **un único intento más** de la ejecución completa.
- Cualquier otro fallo, o dos intentos fallidos, bloquean.

Hoy esta regla no existe. Sin su aprobación, el criterio sigue siendo el actual: CI en verde, sin excepciones.

## 3. Propuesta acotada para I-3 e I-11 (solo infraestructura de pruebas)

**Qué se sabe:**
- Los dos fallos son de componentes que **solo existen en las pruebas**: el proxy y el servidor de eco.
- La espera que falla es la llegada de `NWListener` a `.ready`.
- Los fallos masivos son episódicos tanto en R3 como en R3X corregido.
- No se ha demostrado su causa (§18.3).

**Propuesta (requiere autorización):**
1. **Sustituir la escucha de `NWListener` por un socket BSD** en `TCPToggleProxy` e `I3EchoServer`, solo en `IntegrationTests/Support`:
   - `bind` a `127.0.0.1:0` y `listen` son síncronos: el puerto se conoce al volver y no hay que esperar a `.ready`;
   - el reenvío de datos y los modos `forward` y `refuse` no cambian.
   - No aumenta plazos, no reintenta y no reduce cobertura: elimina la espera que falla.
2. **Separar la clasificación sin ocultar nada.** El resumen de la CI etiquetaría «infraestructura de pruebas» cuando el error sea exactamente `Infraestructura de prueba: …`, y «producto» en el resto. **Las dos cuentan como fallo.**
3. **Aceptación de I-3**, tras el cambio:
   - R1–R7 en verde;
   - R3 (200 proxys) y R4 (100 reaperturas) compiladas y ejecutadas en el mismo trabajo, verificado por símbolos y por ejecución (1 prueba, 0 omitidas);
   - 5 repeticiones de R3 sin tiempos agotados;
   - una ejecución completa de la CI en verde.

   Si se reproduce un fallo con sockets BSD, I-3 vuelve a investigarse. No se acepta.

## 4. Condiciones verificables para integrar los cambios en First Connection

La integración en `sprint/001-c-first-connection` requiere autorización expresa. En `main` no se integra nada.

1. **Rama de integración limpia** creada desde la punta de First Connection, sin reescribir historial. Solo con:
   - la corrección de I-8 y sus pruebas;
   - el patrón de `conversations(of:)` si se autoriza;
   - la opción A (R3/R4 solo con `QSYM_I3_LOAD_TESTS`) y el verificador por símbolos;
   - la propuesta de §3 si se autoriza;
   - la instrumentación de I-9.

   No llevaría los modos ni los experimentos de la investigación (R3X, el proxy original ni las baterías).
2. **Diff acotado:** una lista cerrada de archivos, comprobada en la PR. `git diff --stat` de producción limitado a los archivos autorizados.
3. **R3/R4 siguen siendo obligatorias:** se añade a la CI de First Connection un trabajo que las compila y ejecuta, con la verificación por símbolos y por ejecución.
4. **CI de la PR en verde** según §2.2 (o sin excepciones, si no se aprueba):
   - `QSYM_REQUIRE_NO_SKIPS=1`;
   - guardrails, privacidad de la documentación, reglas del borrador y regresión de identidad P2 12/12;
   - las pruebas mínimas de §5.
5. **Revisión de LF’AZ en la PR** e incorporación con un commit de fusión, sin *force push*.

## 5. Pruebas mínimas de regresión

| Área | Pruebas |
|---|---|
| I-8 | `LiveListenerLifecycleTests` (7) · `LiveCancellationIntegrationTests.cancelDuringDelivery` · `accumulatedThreeHundred` · en la investigación, `i8cmp` como control (la variante anterior se bloquea) |
| Patrón de `conversations(of:)` (si se autoriza) | Equivalente a `cancelDuringDelivery` para la lista de conversaciones, con su control |
| C3 (sin cambios de criterio) | 50 sin red · cierre con pendientes, ya con la traza de I-9 · confirmación perdida · resultado tardío · 300 acumulados · historial sin red · aislamiento de caché |
| C1/C2/C4 | Las existentes, sin cambios: simetría y `cid`, 10 aperturas, 403 en lo ajeno, orden, batería negativa, P2 12/12 |
| Infraestructura | R1–R7; R3 y R4 en su trabajo; verificador de lo compilado en las 4 configuraciones |

## 6. Reanudar Q3b y criterios para autorizar TestFlight 0.2.0 (Q4)

**Reanudar Q3b** (protecciones de GitHub, aplicadas por LF’AZ):
1. Requisito previo: las bloqueantes de §2.1 resueltas y la integración de §4 hecha.
2. Lectura del estado actual con `verify-protections.sh`. Debe dar 14/14 con el prefijo de F1.
3. LF’AZ aplica P1 y P2 (rulesets de etiquetas `first-connection/v*`).
4. LF’AZ aplica P3 en este orden: **primero** añadir `tag:first-connection/v*` y **después** retirar `tag:identity-preview/v*`. Así nunca queda un intervalo sin restricción.
5. Verificación: `verify-protections.sh` con `QSYM_TAG_PREFIX=first-connection` debe dar **16/16**, con los siete secretos, el revisor obligatorio y `can_admins_bypass=false` sin cambios.
6. Informe de Q3b y autorización para Q4.

**Criterios para autorizar Q4** (todos verificables):
1. Q3b completado y verificado (16/16).
2. Commit candidato en First Connection con la CI en verde según §2.2 o sin excepciones, y `QSYM_REQUIRE_NO_SKIPS=1`.
3. Ninguna incidencia de §2.1 abierta. Las de §2.2, aceptadas por escrito y con su firma.
4. Etiqueta `first-connection/v1` creada por LF’AZ sobre ese commit.
5. Procedimiento de referencia de la 0.1.0:
   - firma local;
   - validación de Apple antes de subir;
   - el mismo IPA con su SHA-256;
   - `APPLE_UPLOAD_ENABLED=true` **solo** durante esa ejecución, y `false` comprobado al terminar;
   - aprobación manual en el entorno `testflight`.
6. Captura de *Firebase → Uso* antes de empezar (Spark).

## 7. Protocolo físico (Q5) con los dos iPhone

**Base:** la tabla Q5 de `PROPOSAL-001-C5-PROCEDURE.md` (12 pruebas), con `@lfaz_prueba_a` (iPhone 15 Pro) y `@lfaz_prueba_b` (iPhone 11) y solo textos ficticios.

**Cambio necesario en la prueba 12 (reinstalación).** Choca con la restricción vigente de no reinstalar QSym durante C5. Se propone **excluirla** salvo autorización expresa. Instalar la 0.2.0 desde TestFlight es una actualización, no una reinstalación.

**Pruebas añadidas por I-8:**

| # | Prueba | Criterio |
|---|---|---|
| F-1 | Con B enviando una ráfaga de 20 mensajes, A entra y sale de la conversación 20 veces seguidas | La interfaz de A nunca se congela (respuesta al toque inmediata). Al final, los 20 mensajes, una vez y en orden |
| F-2 | Igual que F-1, pero con A pasando la app a segundo plano y volviendo mientras llegan | Igual que F-1 |
| F-3 | Igual con la lista de conversaciones: abrir y cerrar la lista mientras llegan mensajes de otra conversación | Igual que F-1. Solo si se ha corregido el patrón de `conversations(of:)`; si no, se registra el riesgo |

## 8. Detención y reversión

**Se detiene de inmediato y se aplica Q-R si ocurre cualquiera de estas cosas:**
- un duplicado, una pérdida o un orden distinto entre los dos iPhone;
- un acceso indebido (mensaje o caché de otra identidad);
- un bloqueo o congelación de la interfaz;
- un `FAILED_PRECONDITION`.

**En la CI:** cualquier fallo fuera de §2.2 detiene el avance a la etapa siguiente. No se relanzan baterías sin una hipótesis o una corrección nueva.

**Cuota (Spark):** se detiene si el uso del día supera el 50 % de cualquier límite, frente al 4–6 % previsto.

**Reversión:**
- **Q-R (ensayado en C4):** reglas de identidad sola o denegación total, sin borrar datos.
- **Build:** LF’AZ retira la 0.2.0 en App Store Connect (o deja de distribuirla) y la 0.1.0 sigue instalada en los iPhone. `APPLE_UPLOAD_ENABLED=false` se comprueba después de cualquier ejecución.
- **Código:** nada se integra en `main`. First Connection solo cambia mediante una PR revisada, sin *force push*.
