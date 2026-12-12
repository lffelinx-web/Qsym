# I-3 · Informe comparativo antes / después de la corrección (C1–C7)

Rama aislada: `investigation/i3-tcp-proxy` (decisiones H3 y H4). **No incorporada** a First Connection ni a `main`.
Todas las ejecuciones se lanzaron con `workflow_dispatch` en macOS (`macos-26`). Se registran todas, también las desfavorables.

## 1. Registro completo de ejecuciones

| Ejecución | Commit | Resultado | Motivo |
|---|---|---|---|
| 48612929792 | `3f5ea64` (fase 1) | Cancelada por mí | Error de compilación: `Thread.sleep` no se admite en funciones async (bloqueadores de R3) |
| 48617248722 | `836b47c` (fase 1) | Investigación completada; `ios` sin equipo («not acquired by Runner») | **Reproducción del defecto** (§2) |
| 48635334838 · 1 | `63d9343` (fase 2) | Sin equipo macOS | No se ejecutó ningún paso |
| 48635334838 · 2 | `63d9343` | Error de compilación | Llamadas sin adaptar en `SecurityIsolationIntegrationTests` (mi búsqueda previa solo cubrió dos archivos) |
| 48641648186 | `acd51ec` | Error de compilación | `NSLock.lock()/unlock()` no se admiten en funciones async |
| 48645862852 | `d206146` (fase 2) | Investigación: 1 fallo en R + 1 fallo en 20 repeticiones; `ios`: fallos; Windows: correcto | Resultados de la corrección (§3, §4) |

## 2. Comparativa R1–R7

| Prueba | Antes (fase 1, `836b47c`) | Después (fase 2, `d206146`), aislada | Después, dentro de la suite completa (`ios`) |
|---|---|---|---|
| R1 · `.ready` retenido > 5 s | **Defecto reproducido:** `startListener` vuelve a los 5005 ms con `listo=false` y el proxy se crea con **puerto 0** | Error explícito «Infraestructura de prueba: el proxy no llegó a .ready (timeout, 5068 ms)» a los 5089 ms | Mismo error explícito (5073 ms / 5086 ms); la prueba falla por R6 (abajo) |
| R6 · listeners liberados tras fallo | **Fuga:** 1 listener vivo (base 0) | 0 vivos (base 0) | 4 vivos (base 1) → **falla** (§5.1) |
| R1b · `.ready` a 1,5 s | No existía | Proxy creado a los 1506 ms, puerto real, eco correcto | Correcto |
| R2 · destino caído | Cierre en 458 ms | Cierre en 53 ms | Correcto |
| R3 · 200 proxys, pool saturado (3 núcleos) | 0 errores, 0 puerto 0; creación p50 2 / p95 28 / máx 826 ms | 0 errores, 0 puerto 0, 0 inalcanzables; creación p50 946 / p95 4064 / máx **4310 ms** | 0 errores; p50 741 / p95 1474 / máx 1500 ms |
| R4 · 100 reaperturas refuse→forward | 0 fallos; 100 de 100 primeros `bind` con EADDRINUSE **ocultados** por el bucle original; reapertura p50 113 / p95 165 / máx 236 ms | **Falla al empezar:** el servidor de eco auxiliar no llegó a `.ready` en 5 s (§5.2) | 0 fallos; reapertura p50 114 / p95 463 / máx 1066 ms; los EADDRINUSE quedan registrados y se reintentan dentro del límite de 5 s |
| R5 · 1 MiB byte a byte | 19 ms, idénticos | 26 ms, idénticos | Correcto |
| R7 · resolución única (100 × 100 señales) | No existía | Correcto: una sola resolución por ronda | Correcto |

## 3. Comparativa de las 10 + 10 repeticiones

| Indicador | Antes | Después |
|---|---|---|
| Red (`NetworkInterruptionTests`) | 10/10 | 10/10 |
| Persistencia (`PersistenceIntegrationTests`) | 10/10 | **9/10** (§4) |
| Proxys con puerto 0 | 0 | 0 |
| Reintentos del par («arranque en frío») | 0 | 0 |
| Reaperturas normales | 160, todas al 1.er intento | 158, todas al 1.er intento |
| Latencia de `.ready` en pruebas normales | máx ≈ 48 ms | máx 52 ms |

## 4. Fallo en persistencia-9: misma firma que I-2

`transactionAliveBeyondGrace` (`PersistenceIntegrationTests.swift:212`, `:224` y `:225`) falló así:
- `bothAlive` falso;
- `abandonedAttempts` 4 (esperado 2);
- `maxAliveTransactions` 4 (esperado 2).

Son exactamente los valores de I-2 (Q1, ejecución 48372319812). En esa repetición los indicadores del proxy fueron normales:
- `.ready` entre 0 y 6 ms;
- reaperturas al 1.er intento;
- sin puerto 0;
- sin reintentos del par.

**Registrada** como **I-2 (2.ª vez)** (aprobado por LF’AZ), con una frecuencia observada de 1 en 10 repeticiones, sin causa atribuida.

## 5. Puntos abiertos (sin resolver; no se ocultan)

### 5.1 R6 no es fiable dentro de la suite completa
El contador de listeners vivos es global. Con Swift Testing, otras suites corren en paralelo y sus proxys legítimos también cuentan (base 1 y, después, 4 vivos).

- **Aislada:** R6 dio 0 fugas.
- **En la suite completa:** no puedo descartar una fuga real sin medirla de forma aislada.

**Propuesta:** contar solo los listeners creados por la propia prueba.

### 5.2 R4 falló tras R3 (aislada)
- R3 terminó a las 21:22:29.53 sin cerrar explícitamente sus 200 proxys.
- Hubo **4,7 s sin ninguna línea de registro** (21:22:29.57 → 21:22:34.24), mientras se cancelaban sus conexiones.
- En ese intervalo, el servidor de eco de R4 no llegó a `.ready` en 5 s.

Que todo el proceso o el equipo se detuviera durante ese hueco no se puede descartar con este registro. No lo atribuyo.

**Propuesta:** que R3 cierre sus proxys y espere su liberación antes de terminar. Es un aislamiento correcto de recursos: no es un reintento ni un plazo mayor.

Este caso confirma el comportamiento esperado de la corrección: un proxy creado en esa ventana habría fallado con error explícito, no con puerto 0.

### 5.3 Margen de R3 respecto al límite de 5 s
El máximo aislado fue de 4310 ms. Antes era de 826 ms, pero las cifras no son comparables:
- **Antes:** la medición era síncrona.
- **Ahora:** incluye reanudar la tarea en un pool cooperativo saturado a propósito.

**Propuesta:** medir por separado la llegada de `.ready`, en la cola de red, y la reanudación de la tarea. Así se distingue la latencia de red de la del planificador. El límite de 5 s no se modifica.

### 5.4 Fallos de `SyncEngineTests` en el trabajo `ios` (propuesta: I-6)
Fallaron 6 pruebas unitarias del motor de sincronización (C3) de `Packages/QSymKit`, todas tras unos 29 s:

| Prueba | Línea |
|---|---|
| Tiempo agotado con transacción viva | 189 |
| Recibo tardío tras `failed` | 211 / 214 |
| Error tardío descartado | 228 / 232 |
| Confirmación vieja tras confirmación nueva | 427 / 431 |
| Confirmación vieja tras fallo definitivo | 515 |
| Mensajes posteriores en orden | 530 |

- La ejecución fue en el proceso de pruebas del paquete (21:15:47 UTC), **antes** de que empezaran las pruebas de integración (21:17).
- Ninguna usa el proxy.
- Esta rama no cambia `QSymKit`.

Pertenece, por su forma, a la misma familia de pruebas temporales de C3 que I-2. **Registrada** como **I-6** (aprobado por LF’AZ), sin causa atribuida.

## 6. Conclusión

**El defecto raíz de I-3 está corregido en los casos medidos:**
- en ninguna ejecución apareció un proxy con puerto 0;
- el `.ready` tardío produce ahora un error explícito de infraestructura dentro del límite de 5 s;
- la fuga tras un fallo de arranque desaparece en la medición aislada;
- los EADDRINUSE de la reapertura dejan de ocultarse.

**La corrección no está lista para incorporarse.** Quedan abiertos:
- los puntos 5.1–5.3 de mi propia batería de pruebas;
- la recurrencia de I-2;
- la nueva I-6.

Nada de lo anterior se ha resuelto aumentando plazos, desactivando pruebas ni añadiendo reintentos.

## 7. Fase 2b · Cambios aprobados (solo en la rama de investigación)

Aprobados por LF’AZ sobre este informe. Ninguno cambia plazos, desactiva pruebas ni añade reintentos.
No se modifica `QSymKit` ni el motor de sincronización.

| Punto | Cambio |
|---|---|
| 5.1 · R6 | Cada prueba pasa su propio recuento (`ledger`) al proxy. R6 comprueba que la prueba registró exactamente 1 listener y que su liberación se confirmó con `.cancelled`; ya no cuenta proxys de otras suites |
| 5.2 · R3 | R3 cierra explícitamente sus 200 proxys (`stop()`), espera la liberación confirmada de todos sus listeners y comprueba que ningún puerto cerrado siga reenviando |
| 5.3 · R3 | Cada creación mide por separado la llegada de `.ready` a la cola de red y la reanudación de la tarea; R3 informa ambas y su diferencia (espera del planificador). «listo en» conserva su significado anterior (reanudación) para mantener la comparación |
| Separación | R3 y R4 pasan a suites propias, activas solo con `QSYM_I3_EXPERIMENT=1`. El trabajo de investigación las ejecuta una tras otra, cada una en su propio proceso. Siguen siendo **obligatorias** para aceptar la corrección: si no llegan a ejecutarse, el resumen lo marca como fallo (`rc=99`). En la suite normal aparecen como omitidas, con el motivo |

Todos los resultados anteriores (§1–§5) se conservan sin cambios.

## 8. Relación temporal entre I-1, I-2, I-5 e I-6

Análisis descriptivo, sin presuponer una causa común. Todas las apariciones fueron en equipos macOS de GitHub (`macos-26-arm64`).
Como referencia de la carga del equipo se usa lo que tardaron dos ejecuciones de pruebas del paquete que no usan red ni emulador:
- la de 37 pruebas: 16–18 s cuando no hay fallos;
- la de 94 pruebas: 1,5–6,7 s cuando no hay fallos.

| Incidencia | Ejecución · intento | Hora del fallo (UTC) | Equipo | 37 pruebas | 94 pruebas |
|---|---|---|---|---|---|
| I-1 | 48340860970 · 1 | 09-12 16:16:34 | n.º 798 | 18,5 s | 1,5 s |
| I-2 | 48372319812 · 2 | 09-12 19:00:04 | n.º 813 | 16,6 s | 6,7 s |
| I-1 (2.ª) | 48458496729 · 1 | 10-12 03:03:08 | n.º 827 | **62,7 s** | 1,8 s |
| I-5 | 48466675076 · 1 | 10-12 04:07:17 | n.º 830 | **49,5 s** | 1,8 s |
| I-6 | 48645862852 · 1 (`ios`) | 10-12 21:15:47 | n.º 870 | 32,3 s | **44,9 s** |
| I-2 (2.ª) | 48645862852 · 1 (investigación) | 10-12 22:43–22:44 | n.º 873 | — | — |

**Observaciones:**
- Las seis apariciones fueron en equipos distintos. No se repite una franja horaria.
- En tres casos (I-1 2.ª, I-5 e I-6), alguna de las ejecuciones de referencia tardó bastante más de lo habitual. En otros dos (I-1 1.ª e I-2 1.ª) las referencias fueron normales. Por tanto, la lentitud del equipo **no** acompaña a todas las apariciones.
- I-2 e I-6 tienen la misma forma: pruebas de C3 que esperan un número de intentos o un estado dentro de un plazo, y agotan sus esperas internas (~30 s).
- I-1 e I-5 son pruebas de integración contra el emulador.

**Conclusión:** con estos datos no se puede afirmar ni descartar una causa común. Lo que sí está demostrado es que I-2 e I-6 se dan también con el proxy corregido y sin que intervenga.

## 9. Resultados de la fase 2b (ejecución 48686660163, commit `10f5c1a`)

| Trabajo | Resultado |
|---|---|
| Windows | Correcto |
| Investigación | **Falla por R3**; el resto, correcto |
| `ios` (suite completa) | **Falla** por una prueba de persistencia (§9.3) |

### 9.1 Suite normal y repeticiones (trabajo de investigación)

| Prueba | Fase 2 (`d206146`) | Fase 2b (`10f5c1a`) |
|---|---|---|
| R1 · `.ready` retenido > 5 s | Error explícito a los 5089 ms | Error explícito a los 5031 ms |
| R6 · liberación tras R1 | 0 vivos (base 0), con el recuento global | Recuento de la prueba: registrados 1, vivos 0, liberación en 0 ms. **También correcto dentro de la suite completa** (antes fallaba) |
| R1b · `.ready` a 1,5 s | Correcto (1506 ms) | Correcto (1515 ms) |
| R2 · destino caído | Cierre en 53 ms | Cierre en 23 ms (1683 ms en la suite completa; correcto) |
| R5 · 1 MiB | 26 ms, idénticos | 17 ms, idénticos |
| R7 · resolución única | Correcto | Correcto |
| Red (10 repeticiones) | 10/10 | 10/10 |
| Persistencia (10 repeticiones) | 9/10 (I-2, 2.ª vez) | **10/10**: I-2 no reapareció |
| Puerto 0 / reintentos del par | 0 / 0 | 0 / 0 |
| Reaperturas normales | 158, todas al 1.er intento | 160, todas al 1.er intento |

En la suite completa, las pruebas del paquete pasaron enteras (las 94, en 1,5 s): **I-6 no reapareció**.

### 9.2 R3 y R4 aisladas, cada una en su propio proceso

**R4: correcta.**
- 100 ciclos sin fallos; reapertura p50 113 / p95 142 / máx 271 ms.
- 99 de 100 reaperturas necesitaron un 2.º enlace (EADDRINUSE en el 1.º), ahora registrado y dentro del límite.
- Al cerrar: registrados 200, vivos 0, liberación en 103 ms.

**R3: falla.** 77 de las 200 creaciones terminaron con el error explícito «no llegó a .ready (timeout, ~5030 ms)».
- En ningún caso hubo puerto 0, y los 123 proxys creados fueron todos conectables.
- **Liberación:** se cerraron los 200 proxys. Quedaron registrados 200 y vivos 0, con la liberación confirmada en 2232 ms; ningún puerto siguió reenviando. **Tampoco hubo fugas en las creaciones fallidas.**
- **Medición separada:**

| Medida | p50 | p95 | Máx. |
|---|---|---|---|
| Llegada de `.ready` a la cola de red | 3659 ms | 4652 ms | 4825 ms |
| Reanudación de la tarea | 3659 ms | 4652 ms | 4825 ms |
| Espera del planificador (diferencia) | 0 ms | 1 ms | 87 ms |

**Lo que queda demostrado:** el tiempo no se pierde en el planificador de Swift, sino en la llegada misma de `.ready` desde Network.framework cuando se arrancan 200 listeners a la vez. Esto descarta la explicación de §5.3: aquella diferencia con la fase 1 no se debe al pool cooperativo.

**Lo que no está demostrado:** queda por explicar por qué en la fase 1 (código original) la mediana de creación era de 2 ms.

**Hipótesis, sin verificar:** el código original era síncrono. Cada creación bloqueaba un hilo del pool hasta `.ready`, así que en la práctica solo había unas pocas creaciones simultáneas (≈ número de núcleos). El código corregido es asíncrono y arranca las 200 a la vez. Si es así, la latencia depende de cuántos listeners arrancan simultáneamente, y no de un defecto de la corrección. Hay que comprobarlo con un experimento antes de afirmarlo (§10).

R3 es obligatoria para aceptar la corrección, así que **la corrección no se puede aceptar con este resultado**. El criterio de R3 no se ha cambiado.

### 9.3 Fallo nuevo en la suite completa: `.outcomeUnknown` en `PersistenceIntegrationTests.cacheIsolation`
- **Dónde:** `PersistenceIntegrationTests.swift:297`, a las 01:24:12 UTC, tras 58,7 s, en el trabajo `ios`.
- **Error:** `.outcomeUnknown`.
- **Proxy:** sus dos proxys se crearon con normalidad (`.ready` en 1 ms).
- **Repeticiones:** la misma suite pasó 10/10 en las repeticiones aisladas.
- **Relación con I-1:** el síntoma, un envío que termina en `outcomeUnknown`, es el de I-1, pero en otra prueba.
- **Propuesta:** registrarlo como **I-7**, con referencia a I-1 por el síntoma y sin atribuir una causa común. Queda pendiente de la decisión de LF’AZ.

## 10. Propuesta de investigación específica (pendiente de autorización)

**R3 · concurrencia de arranque.** Las mismas 200 creaciones, con el pool saturado igual que en R3, en tandas de 1, 3, 10, 50 y 200 simultáneas.
- Se medirían la llegada de `.ready` y los errores en cada tanda.
- Se repetiría con el código **original** (fase 1, incorporado solo como referencia de prueba en la rama de investigación, sin usarlo en ninguna otra prueba), en las mismas condiciones y con las mismas tandas.
- Esto distingue entre una limitación de Network.framework ante muchos arranques simultáneos y un defecto de la corrección.
- No cambia el límite de 5 s ni el criterio de R3. Cualquier cambio de criterio lo decidiría LF’AZ a la vista de los datos.

**I-2 (dos apariciones en 20+ ejecuciones).** Instrumentar `transactionAliveBeyondGrace` con marcas de tiempo:
- de cada llamada al transporte;
- de cada abandono y de cada confirmación tardía;
- de la duración real de cada transacción en el emulador.

Se ejecutaría 30 veces de forma aislada. Solo cambia la prueba de integración; no `QSymKit` ni el motor.

**I-6.** No reapareció. Se propone repetir 20 veces las pruebas del paquete en un trabajo aislado, registrando la duración y la carga del equipo (sin modificar `QSymKit`).

## 11. Fase 3 · Investigaciones específicas (aprobadas por LF’AZ sobre §10)

Solo en la rama de investigación. No se modifica `QSymKit` ni el código de producción. No se aumentan plazos, no se ocultan errores, no se reduce la cobertura y no se reintentan pruebas. **La corrección de I-3 sigue sin aceptar.** Que una incidencia no aparezca en ejecuciones nuevas **no** la da por resuelta.

### 11.1 Registro de I-7
Queda registrada en la tabla de incidencias, con referencia a I-1 por el síntoma (`outcomeUnknown`) y sin atribuirles una causa común (§9.3).

### 11.2 Hallazgo propio: la separación de R3/R4 hace fallar el control de pruebas omitidas
Desde `10f5c1a`, el paso «5 · Resumen de resultados» del trabajo `ios` falla con «Hay 2 pruebas omitidas; en CI todas deben ejecutarse». El trabajo exige que no haya pruebas omitidas (`QSYM_REQUIRE_NO_SKIPS=1`), y R3/R4 aparecen como omitidas en la suite normal. **Lo causó mi cambio de la fase 2b y no lo detecté en el análisis de §9.** En esta fase seguirá ocurriendo, porque no he tocado ese control. Las alternativas están en §13, pendientes de decisión.

### 11.3 R3X · Experimento de concurrencia controlada
Escenarios: código `original` (836b47c, incorporado solo como referencia de control) o `corregido`, con simultaneidad máxima de 1, 3, 10, 50 o 200.
- Son 10 escenarios de **200 creaciones** cada uno, **cada uno en su propio proceso**.
- El orden original/corregido se alterna en cada nivel, para no favorecer a ninguno con la deriva del equipo.
- Las condiciones son las mismas que en R3: el mismo servidor de eco, el mismo bloqueo del pool cooperativo (2 × núcleos durante 3 s) y el mismo **límite de 5 s**.
- El experimento y el código original solo se compilan en su propio trabajo (`QSYM_I3_EXPERIMENT`). No forman parte de la suite normal ni aparecen en ella como omitidos.

| Requisito | Medida |
|---|---|
| 1 · 200 creaciones; niveles 1, 3, 10, 50, 200 | Ventana deslizante: nunca hay más creaciones programadas que el nivel |
| 2 · Original frente a corregido | Mismo procedimiento, misma prueba y mismo trabajo; solo cambia la creación |
| 3 · Concurrencia efectiva | Contador de **listeners pendientes**: arrancados y sin resolver (ni `.ready`, ni fallo, ni plazo agotado). Pico y media ponderada en el tiempo, junto a las **tareas en curso** (pico y media) |
| 4 · Medidas por separado | Disponibilidad (llegada de `.ready`), reanudación, plazos agotados, liberación (registrados, vivos, tiempo, puertos que siguen reenviando tras el cierre) y carga (loadavg antes y después, CPU del proceso, muestreo del equipo cada 5 s en `load.txt`) |
| 5 · Éxitos frente a plazos agotados | Las latencias de disponibilidad y reanudación son **solo de las creaciones listas**; los plazos agotados se cuentan y miden aparte (tiempo hasta el error) |
| 6 · Límite y criterio | El límite sigue en 5 s. R3, con su criterio original, se sigue ejecutando sin cambios en el trabajo `base` |

En el código corregido el experimento comprueba sus invariantes:
- sin puerto 0;
- todos los proxys listos conectables;
- todos los listeners liberados;
- ningún puerto reenviando tras el cierre.

En el código original no se comprueban, porque es el control y sus defectos son conocidos (puerto 0 y fuga). Sus resultados se registran igualmente.

### 11.4 I-2 · Instrumentación y 30 repeticiones aisladas
La traza `EVIDENCIA I-2 t=… ms` registra:
- cada llamada al transporte (inicio, comportamiento programado, apertura de compuerta);
- la duración de cada transacción real contra el emulador;
- cada cambio de estado de los mensajes;
- las métricas del motor en cada punto de control.

No cambia el comportamiento, los plazos ni las comprobaciones. Se ejecuta 30 veces, cada una en su propio proceso.

### 11.5 I-6 · 20 repeticiones aisladas
`QSymInfrastructureTests` (94 pruebas, incluidas las de `SyncEngineTests`) se ejecuta 20 veces, cada una en su propio proceso, con la carga del equipo antes de cada ejecución y muestreada cada 5 s.

### 11.6 Código original como control
- **R3X:** se incluye (§11.3).
- **I-2 e I-6:** `git diff 6a48ab4 HEAD -- Packages QSym` está vacío. El código de producción y `QSymKit` son idénticos a los de First Connection anteriores a la investigación. Además, la prueba de I-2 no usa el proxy (`proxied: false`), y `QSymInfrastructureTests` no lo enlaza. Un control con «el código original» ejecutaría exactamente el mismo código, así que no aporta una comparación nueva.
- **Defecto preexistente:** I-2 ya apareció por primera vez en Q1 (48372319812), antes de cualquier cambio de I-3. I-6 apareció con el mismo `QSymKit` que First Connection. **Ninguna de las dos puede ser una regresión de la corrección de I-3.** Que sean defectos del motor, del entorno o de las pruebas sigue sin determinarse.

## 12. Propuesta de investigación conjunta de I-1 e I-7 (pendiente de autorización; sin cambios en el motor)

**Hechos:**
- I-1 apareció dos veces en `SecurityIsolationIntegrationTests.identitySwitchInSameInstance` (20,8 s y 12,7 s).
- I-7 apareció en `PersistenceIntegrationTests.cacheIsolation` (58,7 s).
- Las tres apariciones terminaron en `outcomeUnknown`, siempre en la **suite completa**, con suites en paralelo.
- La suite de I-7 pasó 20/20 en las repeticiones aisladas de las fases 2 y 2b.

**Hipótesis que hay que distinguir (sin presuponer ninguna):**

| Hipótesis | Qué la distinguiría |
|---|---|
| (a) Latencia del emulador bajo la carga de la suite completa, que supera el plazo de la operación | Duración de la operación que termina en `outcomeUnknown` frente a su plazo; tiempos del emulador (`firestore-debug.log`) en el mismo instante |
| (b) Clasificación del error en el motor: un error de otra clase acaba como `outcomeUnknown` | Error subyacente del SDK antes de su clasificación, solo observado en la prueba, sin cambiar el motor |
| (c) Interferencia entre identidades o instancias del SDK en el mismo proceso | Frecuencia en ejecución aislada frente a ejecución con las suites en paralelo |

**Plan propuesto:**
1. Instrumentar, solo en las dos pruebas, qué llamada produce `outcomeUnknown`. Se registraría su inicio y fin, el plazo aplicable y el estado de red, con el mismo patrón de traza que I-2.
2. **Escenario A:** las dos pruebas, aisladas, 30 veces.
3. **Escenario B:** la suite de integración completa (en paralelo, como en la CI normal), 10 veces.
4. Correlacionar cada aparición con `firestore-debug.log` y con la carga del equipo (`load.txt`).
5. Comparar las frecuencias de A y B. Solo con esos datos se propondría, para su autorización, cualquier cambio en el motor de mensajería.

## 13. Decisión pendiente: R3/R4 y el control de pruebas omitidas

| Opción | Efecto |
|---|---|
| **A (recomendada)** | R3/R4 se compilan solo en los trabajos de investigación (como R3X). La suite normal no las contiene y el control de omitidas queda **intacto**. Siguen siendo obligatorias en el trabajo `base` |
| B | Excepción explícita en el control solo para esas dos pruebas, nombradas. Cualquier otra omisión sigue fallando. **Modifica un control** |
| C | Devolver R3/R4 a la suite normal. Deshace el aislamiento aprobado |

LF’AZ aprobó la **opción A**, con estas condiciones:
- R3 y R4 siguen siendo obligatorias para aceptar I-3.
- Hay que verificar explícitamente que se compilaron y se ejecutaron. Si faltan, se cancelan o se omiten, nunca cuenta como satisfactorio.
- No se cambian sus criterios ni se reduce la cobertura.
- Los trabajos experimentales siguen aislados entre sí.

Se implementará en un commit independiente, después de este informe.

## 14. Resultados de la fase 3 (ejecución 48705845975, commit `5a052cf`)

Todos los trabajos se ejecutaron en `VirtualMac2,1` con 3 núcleos y macOS 26.7.2 (26.7.3 en i6), cada uno en un equipo distinto. La ejecución no se canceló ni se relanzó.

| Trabajo | Resultado | Resumen |
|---|---|---|
| Windows | ✅ | Sin cambios |
| `ios` | ❌ solo en «5 · Resumen de resultados» | Todas las pruebas pasaron, incluidas las 94 del paquete y las 65 de integración. Falla únicamente el control de omitidas, por R3/R4 (§11.2, ya conocido). **No reaparecen I-1, I-6 ni I-7 en este trabajo** (no se declaran resueltas) |
| `r3x` | ✅ 10/10 escenarios | §14.1 |
| `base` | ❌ | **R3 falla:** 196 de 200 creaciones agotaron el plazo. Todo lo demás pasa (§14.2) |
| `i6` | ❌ | **I-6 reaparece en 2 de 20 repeticiones** (§14.3) |
| `i2` | ❌ cancelado al alcanzar su límite de 240 min | **Incidencia nueva, I-8:** la 2.ª repetición quedó colgada unas 3,5 h. Solo se completaron 2 de las 30 repeticiones previstas (§14.4) |

**Carga.** El `loadavg` de 1 minuto fue muy alto en todos los equipos: entre 100 y 500 con 3 núcleos, con picos al arrancar el simulador. Se registra como dato. **No es una variable controlada** y no se le atribuye ningún fallo.

### 14.1 R3X · Concurrencia controlada

200 creaciones por escenario, límite de 5 s, mismos bloqueos que R3. «Pendientes» son listeners arrancados y todavía sin resolver. Las latencias de disponibilidad son solo de las creaciones listas.

| Nivel | Código | Listos / plazos agotados | Tareas en curso (pico · media) | **Listeners pendientes (pico · media)** | Disponibilidad p50 / p95 / máx (ms) | Fase de creación | loadavg antes |
|---|---|---|---|---|---|---|---|
| 1 | corregido | **199 / 1** (5537 ms) | 1 · 1,0 | 1 · 0,9 | 0 / 30 / 573 | 7923 ms | 340 |
| 1 | original | 200 / 0 | 1 · 1,0 | 1 · 1,0 | 0 / 8 / **4371** | 9649 ms | 348 |
| 3 | original | 200 / 0 | 3 · 3,0 | 3 · 3,0 | 2 / 50 / 205 | 809 ms | 214 |
| 3 | corregido | 200 / 0 | 3 · 3,0 | 3 · 2,8 | 1 / 7 / 94 | 274 ms | 211 |
| 10 | corregido | 200 / 0 | 10 · 10,0 | 10 · 9,4 | 22 / 324 / 868 | 1411 ms | 219 |
| 10 | original | 200 / 0 | **3** · 3,0 | **3** · 3,0 | 4 / 200 / 559 | 2309 ms | 180 |
| 50 | original | 200 / 0 | **3** · 3,0 | **3** · 3,0 | 2 / 45 / 135 | 632 ms | 191 |
| 50 | corregido | 200 / 0 | 50 · 48,8 | 50 · 48,6 | 120 / 1998 / 2026 | 2338 ms | 164 |
| 200 | corregido | 200 / 0 | 200 · 152,0 | 200 · 156,3 | 282 / 343 / 349 | 365 ms | 183 |
| 200 | original | 200 / 0 | **3** · 3,0 | **3** · 3,0 | 5 / 171 / 956 | 2247 ms | 184 |

En todos los escenarios:
- puerto 0 = 0;
- inalcanzables = 0;
- otros errores = 0;
- liberación completa (200 registrados, 0 vivos, entre 310 y 949 ms);
- 0 puertos reenviando tras el cierre;
- espera del planificador p95 ≤ 12 ms.

**Lo que muestran los datos:**
1. **El código original nunca tuvo más de 3 listeners pendientes ni más de 3 tareas en curso**, aunque se pidieran 10, 50 o 200. Coincide con los 3 núcleos del equipo: la espera síncrona del original ocupa los hilos del pool cooperativo e impide arrancar más tareas. Queda medido directamente, no solo inferido.
2. **El código corregido alcanza la simultaneidad pedida**, hasta 200 listeners pendientes a la vez. Con 200 no agotó ningún plazo (p95 343 ms).
3. **Plazos agotados:** el corregido agotó 1 de 1000 y el original 0 de 1000. El único se produjo con **simultaneidad 1**, en el primer escenario del trabajo y con la carga más alta (340). En el mismo tramo, el original llegó a 4371 ms, muy cerca del límite. Con una sola observación no se puede atribuir el plazo agotado al código ni a la carga.
4. La disponibilidad del corregido no crece de forma monótona con la simultaneidad: el p95 de 50 (1998 ms) es peor que el de 200 (343 ms). No se interpreta con una sola muestra por escenario.

### 14.2 Trabajo `base`

- **Suite R** (5 pruebas): ✅.
  - R1: error explícito a los 5033 ms.
  - R6: registrados 1, vivos 0.
  - R1b: 1507 ms.
  - R2: 47 ms.
  - R5: 1 MiB idéntico.
  - R7: correcto.
- **R4 aislada:** ✅. 100 ciclos sin fallos; reapertura p50 109 / p95 146 / máx 687 ms; 200 registrados, 0 vivos, liberación en 103 ms.
- **Red 10/10 y persistencia 10/10:** ✅. Sin puerto 0. **I-2 no reaparece**, y no se declara resuelta.
- **R3 aislada: ❌** (fase 2b: 77 de 200).
  - 196 de 200 creaciones agotaron el plazo (≈ 5070 ms).
  - Puerto 0 = 0, inalcanzables = 0.
  - Cierre: 200 registrados, 0 vivos, liberación en 106 ms, 0 reenviando.
  - Las 196 vencieron prácticamente a la vez (03:42:15 UTC).
  - Las 4 listas tuvieron `.ready` en 24–26 ms.
  - El tiempo total de creación tuvo p50 7959 ms: unos 3 s de bloqueo del pool más los 5 s del plazo.
  - La carga subió de 190 a 498 justo antes y durante R3.

**Discrepancia sin explicar.** R3 (196/200 fallos) y R3X corregido-200 (0/200) usan los mismos bloqueos y el mismo límite. Las cargas son comparables: 355 antes de R3 y 340 en el primer escenario de R3X, que sí agotó un plazo.
- Diferencias conocidas entre ambos:
  - R3 lanza las 200 creaciones directamente; R3X usa una ventana deslizante.
  - R3X registra la concurrencia con un contador adicional.
  - Se ejecutaron en equipos distintos.
- **No hay evidencia para atribuir la diferencia** a ninguna de ellas ni a la carga.
- Hasta aclararlo, **R3 no cumple su criterio** y **I-3 sigue sin aceptarse**.

### 14.3 I-6 · 20 repeticiones aisladas: reaparece en 2

`QSymInfrastructureTests` pasó 94/94 en 18 de 20 repeticiones, con duración total entre 1,5 y 7,4 s.

| Repetición | Duración | Pruebas fallidas (líneas de `SyncEngineTests.swift`) | loadavg antes |
|---|---|---|---|
| i6-3 | 21,8 s | «Recibo tardío después de un failed…» (211, 213, 214) · «Un error tardío de un intento anterior se descarta» (228, 230, 232) · «Confirmación perdida → el reintento es alreadyStored» (172 `waitUntilIdle(timeout: 10 s)`, 173: una sola llamada a `store` en vez de dos) | 104 |
| i6-10 | 14,5 s | «Recibo tardío…» (211, 213, 214) · «Un error tardío…» (228, 230, 232) | 206 |

- Cada prueba fallida tardó entre 12 y 14 s; cuando pasan, tardan unos 2,5 s.
- `applied` y `discarded` son falsos y el historial queda vacío: el estado esperado no llega a producirse.
- Las líneas 211/214 y 228/232 son las mismas que en la 1.ª aparición (48645862852). La línea 172/173 es nueva.
- La carga no distingue los fallos: i6-4 pasó con 333 e i6-3 falló con 104.
- Proceso del paquete, sin proxy ni emulador. `QSymKit` es idéntico a First Connection.
- **Frecuencia observada: 2 de 20.** No se atribuye causa.

### 14.4 I-2 e incidencia nueva I-8 (prueba colgada)

**I-2.** Solo hay 2 de las 30 repeticiones previstas, por I-8.
- En las 2, `transactionAliveBeyondGrace` pasó (7,8 s).
- La traza muestra la secuencia esperada:
  - 5 llamadas;
  - 2 intentos abandonados;
  - los recibos tardíos se aplicaron (`alreadyStored`);
  - las transacciones contra el emulador duraron entre 28 y 198 ms.
- **La muestra no basta para el objetivo aprobado** (30 repeticiones). No se saca ninguna conclusión sobre I-2.

**I-8 (nueva).** En la repetición i2-2, `PersistenceIntegrationTests.accumulatedThreeHundred` («300 mensajes acumulados durante la desconexión») empezó a las 03:50:13 y **no terminó**. El trabajo agotó su límite de 240 min a las 07:27.
- El último punto con evidencia es la **reapertura del proxy de B (línea 300 de la prueba), a las 03:50:19**. La prueba ya había pasado la desconexión y el envío de los 300 mensajes.
- Lo que sigue no tiene puntos de control: `serverTimeline`, el bucle de espera de 120 s como máximo y las lecturas de la caché. **No se puede localizar dónde se quedó esperando.**
- A las 03:51:51 el emulador cerró las conexiones gRPC directa (8080) y la del proxy de B con `GOAWAY too_many_pings`. Después, Firestore registra `Stream removed`.
- Desde entonces, cada ~16 min solo aparece un intento de renovación del token de Auth contra el puerto 57174. Era el proxy de la prueba anterior, ya cerrado: una instancia residual del SDK.
- Esta prueba pasó en la repetición i2-1 (6,8 s), en las 10 de `base`, en las fases 2 y 2b, y en el trabajo `ios` de esta ejecución.
- La prueba **no tiene un límite global**, y por eso una espera sin fin consume todo el trabajo.
- Sin causa atribuida. No se relanza.

### 14.5 Propuestas (pendientes de autorización)

1. **I-8:**
   - Añadir puntos de control de traza, del mismo tipo que los de I-2, tras cada paso de `accumulatedThreeHundred` desde la línea 300.
   - Añadir un límite por repetición en el script de investigación: si una ejecución lo supera, se detiene, se registra como **fallo «colgado»** con su registro, y se sigue con la siguiente.
   - **No es un reintento, ni oculta el fallo, ni amplía ningún plazo de la prueba.** Evita que una sola espera sin fin anule las demás observaciones.
2. **I-2:** repetir las 30 repeticiones con esa protección.
3. **R3 frente a R3X:** ejecutar R3 sin cambios y R3X corregido-200, ambos en el **mismo** trabajo y alternando el orden, varias veces (por ejemplo, 5 + 5). Así se separa la diferencia de procedimiento de la del equipo. No se cambia el criterio ni el límite de R3.
4. **I-6:** instrumentar solo en `SyncEngineTests` (sin tocar `QSymKit`) las tres pruebas afectadas. Se registraría el instante de cada llamada al repositorio falso y de cada estado emitido, para ver qué evento esperado no llega. Después, 30 repeticiones aisladas.
5. **I-1/I-7:** el procedimiento se documenta en el siguiente commit (aprobado en §12), teniendo en cuenta estos resultados.

## 15. Opción A implementada (commit independiente; sin verificar todavía en CI)

| Pieza | Cambio |
|---|---|
| `IntegrationTests/TCPToggleProxyLoadTests.swift` | Todo el archivo (R3 y R4) queda dentro de `#if QSYM_I3_LOAD_TESTS`. **Sin cambios en el cuerpo de las pruebas, sus criterios ni su límite de 5 s** |
| `scripts/ci/i3-investigation.sh` | Cada trabajo compila solo lo suyo: `base` → `QSYM_I3_LOAD_TESTS` (R3/R4) · `r3x` → `QSYM_I3_EXPERIMENT` (R3X y proxy original) · `i2` e `i6` → nada. Tras compilar, comprueba en el paquete de pruebas que están exactamente las suites esperadas para el modo; si no, registra `rc=97` y el trabajo falla |
| `scripts/ci/i3-runs.sh` | R3 y R4 exigen, además de su evidencia de cierre (`rc=99` si falta), **exactamente 1 prueba ejecutada y 0 omitidas**, según el registro y según el `.xcresult`. Si no consta, registra `rc=98` y el trabajo falla |
| Trabajo `ios` | Sin cambios. No compila R3/R4, así que no aparecen como omitidas. `QSYM_REQUIRE_NO_SKIPS=1` y `summarize-tests.sh` quedan **intactos** |

Una cancelación del trabajo `base` deja el trabajo sin éxito en GitHub, y nunca se considera satisfactoria. La verificación de estos cambios requiere una nueva ejecución de CI, **pendiente de autorización**.

## 16. Procedimiento para investigar I-1 e I-7 (aprobado sobre §12; solo instrumentación de pruebas)

Ámbito: solo las dos pruebas afectadas, sus funciones auxiliares de prueba y los scripts de investigación. **No se modifica el motor de mensajería, `QSymKit` ni el código de producción.** Tampoco se cambian plazos, comprobaciones ni reintentos. La ejecución queda **pendiente de autorización** (§16.6).

### 16.1 Hechos nuevos de la revisión de los registros originales

1. **No consta qué llamada falló.** En las tres apariciones, el registro dice `Caught error: .outcomeUnknown` y señala la **línea de declaración de la prueba**:
   - I-1: `SecurityIsolationIntegrationTests.swift:97:6`, dos veces;
   - I-7: `PersistenceIntegrationTests.swift:297:6`.

   Es decir, el error salió de la prueba sin capturar. **El registro no dice qué llamada lo lanzó ni de qué tipo era.** La descripción de I-1 en la tabla de incidencias («El envío acabó en `outcomeUnknown`») es por tanto una **suposición, no un hecho comprobado**. Se mantiene la fila original y se añade esta aclaración.
2. **Qué puede producir el error.** En el código de producción que usan estas pruebas, `.outcomeUnknown` solo puede venir de:
   - `FirestoreConversationRepository.openDirectConversation`: `:122`, cuando la relectura del servidor no devuelve la conversación;
   - `FirestoreMessageRepository.store`:
     - `:201`, al agotarse `storeTimeout`, que es de 8 s en estas pruebas;
     - `:243`, al agotarse la relectura (`readTimeout`, 60 s en CI);
     - `:254`, cualquier otro error de la relectura salvo `notAllowed`;
     - `:256`, cuando la relectura no trae hora.

   `FirebaseIdentityRepository` no lo lanza. `ResilientIdentityRepository` sí, pero estas pruebas no la usan.
3. **Preparación común.** Las dos pruebas empiezan igual: dos pares, `conversation()` y 3 `store` de A sin proxy. En I-7, la creación de los pares no lanzó ningún error: el reintento existente habría dejado su `EVIDENCIA I-3 peer · reintento`, y no aparece. Los proxys de B estuvieron listos en 1 ms. **I-1 no usa el proxy:** sus dos pares van con `proxied: false`.
4. **Duración.** I-7 tardó 58,8 s desde el inicio de la prueba. Sin saber qué llamada falló, esa duración no se puede comparar con ningún plazo concreto.

### 16.2 Qué aportan R3X, I-2 e I-6

| Resultado | Consecuencia para el procedimiento |
|---|---|
| **R3X** (§14.1): la creación del proxy corregido no limita la concurrencia, y los proxys de I-7 estuvieron listos en 1 ms | La creación del proxy no es un factor observable en I-7, y en I-1 no hay proxy. Aun así, se registra el estado del proxy en cada llamada de B por si cambia durante la prueba |
| **I-6** (§14.3): fallos intermitentes **sin emulador ni proxy**; los eventos asíncronos esperados no llegan en 12–14 s | La intermitencia también aparece sin emulador. No se puede dar por buena la hipótesis (a) ni descartar retrasos de planificación en el propio proceso. **Se añade una medida de la latencia del planificador** durante la prueba |
| **I-2** (§14.4): solo 2 de 30 repeticiones | No aporta datos. Se mantiene el mismo patrón de traza, que funcionó |
| **I-8** (§14.4): una espera sin fin anuló el resto del trabajo | Los escenarios de I-1/I-7 necesitan el **límite por repetición** propuesto en §14.5. Sin él, una sola espera sin fin invalidaría todo el escenario |
| **Carga** (§14): muy alta y no controlada | Se registra y solo se usa para correlacionar, nunca para atribuir |

### 16.3 Instrumentación (solo en las pruebas; no cambia su comportamiento)

- **Traza por llamada**, con el mismo patrón que I-2 y prefijo `EVIDENCIA I-17 t=… ms`. Cada llamada que puede lanzar un error se registra con:
  - nombre;
  - inicio y fin, en ms relativos y en hora UTC con milisegundos (para cruzarla con `firestore-debug.log`);
  - duración;
  - resultado, o el error con su **tipo completo** (`String(reflecting:)`, por ejemplo `QSymMessaging.MessagingError.outcomeUnknown`).

  Después **se vuelve a lanzar el mismo error**: la prueba falla igual que ahora.
- **Llamadas cubiertas:**
  - **I-7:** creación de A y de B, `conversation()`, cada `store`, `catchUp`, `serverTimeline`, apertura y espera del `Inbox`, `set(.refuse)` y `set(.forward)`.
  - **I-1:** además, `signOut` y `createIdentity` de C.
- **Latencia del planificador:** una tarea paralela de solo lectura duerme 100 ms en bucle mientras dura la prueba y registra cuánto se pasa de ese tiempo (p50, p95, máximo y el valor en el instante del fallo).
- **Contexto:** `load.txt` cada 5 s y `firestore-debug.log`, igual que en los demás trabajos.

### 16.4 Escenarios (nuevo modo `i17`, en su propio trabajo, aislado de los demás)

| Escenario | Qué se ejecuta | Repeticiones | Evidencia obligatoria por repetición |
|---|---|---|---|
| A · aislado | Solo las dos pruebas, cada una en su propio proceso | 30 de cada una | Su traza final. Si falta, `rc=99`; si no se ejecutó exactamente 1 prueba o hubo omisiones, `rc=98` (igual que R3/R4) |
| B · suite completa | La suite de integración completa, con las suites en paralelo, igual que en la CI normal | 10 | La traza de **las dos** pruebas en cada repetición |

En los dos escenarios:
- se registran todas las repeticiones, incluidas las fallidas;
- no hay reintentos;
- con el límite por repetición de §14.5 (si se autoriza), una repetición colgada se registra como fallo «colgado» y se continúa.

La forma de seleccionar una sola prueba (`-only-testing:Objetivo/Suite/función()`) **no está verificada todavía** con Swift Testing en este proyecto. Si no funciona, la evidencia obligatoria lo detecta y la repetición cuenta como fallo, nunca como éxito.

### 16.5 Análisis de cada aparición

| Pregunta | Dato que la responde |
|---|---|
| ¿Qué llamada lanzó el error, y de qué tipo era? | Traza por llamada |
| ¿Agotó su plazo? | Su duración frente al plazo: 8 s en `store`, 60 s en la relectura |
| ¿El emulador recibió y respondió la petición, y cuándo? | `firestore-debug.log` en la misma ventana de tiempo |
| ¿Estaba retrasado el planificador del proceso? | Latencia del planificador en ese instante |
| ¿Depende de las suites en paralelo? | Frecuencia en A frente a B |

Cómo se leerían los datos (orientación, no conclusiones anticipadas):
- **(a) latencia:** la llamada dura hasta su plazo, y el emulador responde tarde o no recibe la petición.
- **(b) clasificación:** la llamada termina antes de su plazo por las rutas `:122`, `:254` o `:256`. La prueba no ve el error interno del SDK, así que solo se puede **acotar** la ruta.
- **(c) interferencia:** el fallo aparece solo en B.

Si no aparece ningún fallo, se informará como «no observado en N repeticiones». **No se declarará resuelto.** Cualquier cambio en el motor se propondría después, aparte y para su autorización.

### 16.6 Pendiente de autorización

1. Implementar la instrumentación de §16.3 y el modo `i17` de §16.4, solo en la rama de investigación.
2. El límite por repetición de §14.5, del que dependen los escenarios.
3. Una nueva ejecución de CI. Esa misma ejecución verificaría también la opción A (§15).

## 17. Fase 4 · Plan aprobado por LF’AZ sobre §14.5 y §16.6 (documentado antes de implementarlo)

Solo en la rama de investigación. No se modifican `QSymKit/Sources`, el motor de mensajería ni el código de producción. No se tocan `QSYM_REQUIRE_NO_SKIPS=1` ni `summarize-tests.sh`. **I-3 sigue sin aceptarse.**

### 17.1 Límite global por repetición: justificación

**Qué es.** Un tope de tiempo para **una repetición completa**, es decir, una invocación de `xcodebuild test-without-building`, controlado por el script desde fuera.
- **No cambia ningún plazo interno de las pruebas** (5 s del proxy, 8 s de `store`, 60 s de las operaciones, esperas de las propias pruebas).
- **No reintenta nada.**
- Una repetición que lo supera **cuenta como fallo «COLGADA»** (`rc=124`) y nunca como éxito.

**Por qué hace falta.** En I-8, una sola espera sin fin consumió las 3,5 h restantes del trabajo e impidió 28 de las 30 observaciones de I-2. El límite no evita el fallo: lo **registra con diagnóstico** y deja que las demás repeticiones se observen.

**Valor elegido**, a partir de lo medido en todas las fases (duración total de cada repetición con éxito, arranque del simulador incluido):

| Clase | Máximo observado con éxito | Límite | Margen |
|---|---|---|---|
| Una suite o una prueba (`-only-testing`) | 782 s (i2-1, fase 3: 744 s de arranque del simulador por la carga); siguiente: 454 s | **1800 s** | 2,3 × el máximo; 4 × el siguiente |
| Todos los objetivos (escenario B de I-1/I-7) | Paso de pruebas completo del trabajo `ios`: ≈ 13 min | **2400 s** | ≈ 3 × |
| Referencia: I-8 | Sin terminar a los 12 700 s | — | — |

Además, el límite queda muy por encima de la suma de esperas acotadas de la prueba más larga de la suite de persistencia (180 s + 120 s + operaciones de 60 s). Una prueba lenta pero que avanza no se corta.

**Presupuesto del trabajo.** Cada trabajo tiene 240 min; el script usa 225 y deja margen para guardar los registros.
- Si a una repetición le queda menos tiempo que su límite, el límite se reduce a lo que queda.
- Si quedan menos de 10 min, la repetición **no se ejecuta** y se registra como `rc=93`: incompleta, cuenta como fallo.

**Ante una repetición colgada, antes de terminarla** (`<etiqueta>.diag.txt`) se guarda:
- la lista de procesos;
- `sample` de 5 s de cada proceso de prueba (pilas de todos los hilos);
- sus sockets (`lsof`);
- los listeners TCP del equipo;
- las conexiones con el emulador;
- el registro unificado del simulador de los últimos 10 min;
- las últimas 3000 líneas de `firestore-debug.log`.

Después se termina `xcodebuild`, primero con TERM y con KILL solo si sigue vivo a los 60 s, y luego la app anfitriona.

**Liberación entre repeticiones.** Antes de la siguiente repetición se comprueba que no quedan:
- procesos de prueba vivos;
- listeners de esos procesos;
- conexiones de cliente con el emulador (las instancias del SDK viven en ese proceso).

Se espera hasta 30 s. Si algo sigue vivo, se guarda un diagnóstico, se termina y la repetición cuenta como fallo (`rc=96`).

**Selección de pruebas individuales.** La 1.ª repetición de cada batería individual es también la verificación: deben constar exactamente 1 prueba ejecutada, 0 omitidas (en el registro y en el `.xcresult`) y su evidencia. Si no, **la batería no se ejecuta** y se registra `rc=95`.

**Sin relanzamientos.** Esta fase se ejecuta **una sola vez**. Si no produce evidencia nueva, no se relanzará sin una nueva autorización.

### 17.2 I-8 · Registro formal y análisis previo (con los registros ya disponibles)

I-8 queda registrada en la tabla de incidencias (Q2-RESULTS §6). Del análisis de los 99 registros de repeticiones de las fases 2, 2b y 3, más los dos del trabajo `ios`, salen dos observaciones:

| Observación | Dónde aparece | Lectura (sin presuponer causalidad) |
|---|---|---|
| `GOAWAY … too_many_pings` del emulador (6) y `Stream removed` (5) | **Solo** en i2-2, la repetición colgada: 0 de los otros 100 registros | Coinciden con el cuelgue, pero aparecen **unos 90 s después** del último punto con evidencia (03:50:19 → 03:51:51). `too_many_pings` es la respuesta de un servidor gRPC a los *keepalive* de un cliente cuya conexión lleva tiempo **sin tráfico útil**. Encaja tanto con una **consecuencia** de la espera (conexión ociosa) como con un factor que la agrava. No se puede distinguir con estos datos |
| Renovaciones de token de Auth rechazadas contra el puerto 57174 | **Solo** en i2-2 (14) | 57174 era el proxy de Auth del par B de la 1.ª prueba de la suite, ya cerrado. Las pruebas no eliminan sus instancias de Firebase al terminar (diseño actual), así que su Auth intenta renovar el token. La 1.ª renovación aparece unos 55 min después de crear la instancia, cuando el token se acerca a su caducidad. Por eso **solo puede verse en una repetición que dure más de una hora**: es un efecto visible por la duración, no una causa demostrada |

Instrumentación de esta fase:
- **Traza por paso de `accumulatedThreeHundred`** (`EVIDENCIA I-8 t=… utc=…`). Desde el par A hasta las métricas finales, cada llamada que puede esperar registra su inicio y su fin; en un cuelgue, el último «inicio» sin «fin» señala el paso.
- **Progreso de los envíos y de la espera**: cada 100 mensajes enviados, y cada 10 s de la espera de sincronización (con lectura del número de mensajes en la caché propia).
- **Sonda del planificador.**
- **Registro de cada instancia de Firebase creada** (nombre y puertos de Auth/Firestore), para atribuir cualquier petición residual a su instancia.
- **Lista de instancias vivas** en el proceso (`FirebaseApp.allApps`, solo lectura), al empezar y al terminar.
- **Recuento por repetición** en el resumen: GOAWAY, flujos cortados y renovaciones de token rechazadas.

La única interacción añadida es esa lectura de la caché propia cada 10 s (un archivo local), que no cambia el comportamiento. No cambia ningún plazo ni comprobación.

### 17.3 Trabajos de esta fase (cada uno en su propio equipo, aislados entre sí)

| Trabajo | Compila además | Qué ejecuta |
|---|---|---|
| `base` | R3/R4 | Igual que en la fase 3, con la verificación de la opción A (§15) |
| `r3cmp` | R3/R4 y R3X | 5 × R3 (sin cambios) y 5 × R3X corregido-200, alternando cuál va primero en cada par |
| `i2` | — | 30 × suite de persistencia, con las trazas de I-2 e I-8 |
| `i6` | — | 30 × `QSymInfrastructureTests` completo (las mismas condiciones en que apareció I-6), con la traza de I-6 |
| `i17s` | — | 30 × `identitySwitchInSameInstance` (I-1), cada una en su proceso |
| `i17c` | — | 30 × `cacheIsolation` (I-7), cada una en su proceso |
| `i17b` | — | 10 × todos los objetivos, como la CI normal (I-1/I-7 en la suite completa) |

**I-6.** Las tres pruebas están en `Packages/QSymKit/Tests/QSymInfrastructureTests/SyncEngineTests.swift`, que es **código de pruebas** del paquete. Solo se modifica ese archivo:
- traza en el doble `ScriptedMessageRepository`, con cada `store`, su comportamiento y su resultado;
- en las tres pruebas: momento de la suscripción, cada emisión de estados, resultado de cada espera con las métricas del motor, historial registrado y sonda del planificador.

`git diff -- Packages/QSymKit/Sources` está vacío. Las comprobaciones y los plazos no cambian.

**Clasificación final.** Al concluir esta fase se presentará una clasificación de las ocho incidencias según su impacto potencial sobre:
- el producto;
- la infraestructura de pruebas;
- los criterios de aceptación de First Connection.

## 18. Fase 4 · Resultados (ejecución 48833534518, commit `d2d302b`)

Ejecución sobre la rama aislada `investigation/i3-tcp-proxy`. Nada se incorporó a First Connection ni a `main`. No se modificó `QSymKit/Sources`, Firebase, las protecciones, los secretos ni las variables.

### 18.1 Estado de los trabajos

| Trabajo | Conclusión | Motivo |
|---|---|---|
| `windows` | correcto | — |
| `ios` | cancelado por GitHub (intento 1) | «The job was not acquired by Runner… even after multiple attempts»: **no se ejecutó**. Relanzado con autorización (intento 2): ver §18.9 |
| `i17c` | cancelado por GitHub (intento 1) | Igual que `ios`: **no se ejecutó**. Relanzado con autorización: ver §18.9 |
| `r3cmp` | fallo | Solo por el falso negativo de la comprobación de lo compilado (rc=97, §18.2); sus 10 repeticiones se verificaron y terminaron bien |
| `base` | fallo | rc=97 (mismo falso negativo) y **persistencia-5 colgada** (rc=124, I-8, §18.4) |
| `i2` | correcto | 30/30 (+1 de verificación de la selección) |
| `i6` | fallo | i6-15: fallo de `relaunchWithPending` (I-9, §18.6) |
| `i17s` | correcto | 30/30 (+1 de verificación) |
| `i17b` | fallo | Pruebas de interfaz en las repeticiones 2–10 (error del diseño de la batería, §18.8), R2 en i17b-2 (I-11) y `foreignNeverSent` en i17b-4 (I-10) |

Ninguna repetición se dio por buena sin la verificación de ejecución:
- número de pruebas en el registro y en el `xcresult`;
- 0 omitidas;
- evidencia presente.

`QSYM_REQUIRE_NO_SKIPS=1` no se tocó. Las liberaciones entre repeticiones (procesos, listeners y conexiones con el emulador) dieron 0/0/0 en todos los casos, incluida la repetición siguiente al cuelgue.

### 18.2 Opción A · verificación (y error propio en la comprobación de lo compilado)

**Error propio.** La comprobación de lo compilado de `d2d302b` buscaba con `grep` el nombre visible de las suites dentro del paquete y respondió «no» para R3, R4 y R3X en todos los modos. En `r3cmp` y en `base` esas suites **sí** se compilaron y se ejecutaron. Por eso esos dos trabajos figuran como fallo (rc=97) y, en los demás modos, ese «no» no demuestra nada. Queda corregido en el commit `2023f23`, que todavía no se ha ejecutado en la CI:
- lee los símbolos definidos (`nm -U`) de los binarios Mach-O del paquete;
- busca los nombres de tipo (`TCPToggleProxyR3Tests`, `TCPToggleProxyR4Tests`, `I3ConcurrencyExperiment`);
- usa un control positivo (`TCPToggleProxyTests`, que se compila siempre): si no aparece, la comprobación se declara no válida y cuenta como fallo.

**Evidencia directa de esta ejecución**, independiente de esa comprobación:
- `build.log`: `base` se compiló con `SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) QSYM_I3_LOAD_TESTS`, `r3cmp` con `QSYM_I3_LOAD_TESTS QSYM_I3_EXPERIMENT` y el resto sin ninguna de las dos.
- `base`: R3 y R4 se **compilaron y ejecutaron**, con una prueba cada uno, 0 omitidas en el registro y en el `xcresult`, y su evidencia presente:
  - **R3**: 200 proxys, 0 errores, 0 con puerto 0, creación p50 794 / p95 880 / máx. 891 ms, 200 listeners liberados en 207 ms;
  - **R4**: 100 ciclos, 0 fallos, reapertura p50 111 / p95 144 / máx. 625 ms.
- `i17b`: las 10 baterías completas (todos los objetivos) ejecutaron 289 pruebas con 0 omitidas y **no iniciaron ninguna prueba R3 ni R4**, como corresponde a la opción A fuera de `base`.

Queda pendiente la confirmación en el trabajo `ios` (§18.9).

### 18.3 R3 frente a R3X corregido-200 (mismo equipo, orden alternado)

| Par | Primero | R3 | R3X corregido-200 |
|---|---|---|---|
| 1–5 | alternado | 5/5 sin errores (creación p50 906–2315 ms) | 4/5 limpias; la 2.ª: 182/200 tiempos agotados (18 listos; loadavg 198 antes) |

Los tiempos agotados masivos aparecen en las dos variantes, de forma episódica:
- en la fase 3, R3 aislada falló 196/200;
- aquí, R3X falló una vez y R3 en `base` dio 0/200.

La diferencia de procedimiento entre R3 y R3X no los explica. **No se atribuyen a la carga**: el loadavg previo fue alto también en repeticiones limpias (528 antes de R3 en `base`, con 0 errores).

### 18.4 I-8 · Punto exacto de bloqueo (evidencia directa)

Reaparición: `base`, persistencia-5. `accumulatedThreeHundred` superó el límite de 1800 s y se tomaron diagnósticos antes de terminarla. Se ejecutó 50 veces en esta fase (30 en `i2`, 10 en persistencia y 10 en `i17b`): **49 terminaron y 1 se colgó**.

**Traza.** Todos los pasos terminaron en menos de 9 s:
- pares;
- conversación;
- 300 envíos;
- reapertura;
- espera de sincronización «terminada · al día=true».

Después no aparece ni «lectura de la caché de B · inicio» ni el cierre de la prueba. Entre ambos puntos solo hay `running.cancel()`, la cancelación de la tarea que consume el sincronizador.

**Pilas de `sample` (5 s, 2372 muestras, todas idénticas).** Muestran un ciclo de bloqueo entre dos hilos.

| Hilo | Dónde está | Qué espera |
|---|---|---|
| Cooperativo (la prueba) | `running.cancel()` → `swift_task_cancelImpl` (tiene el **cerrojo de estado de la tarea**) → `AsyncStream._Storage.cancel` → `onTermination` → closure #2 de `FirestoreMessageRepository.live(in:after:)` → `QueryListenerRegistration::Remove()` | Un `std::recursive_mutex` de Firestore (`__psynch_mutexwait`) |
| Principal | Firestore entrega una instantánea en la cola principal (`AsyncEventListener::OnEvent` → `addSnapshotListener`) → closure #1 de `live(in:after:)`, línea 329 → `continuation.yield` → reanudación de la tarea consumidora (`flagAsAndEnqueueOnExecutor` → `withStatusRecordLock`) | El cerrojo de estado de esa misma tarea (`__ulock_wait2`) |

**Qué está demostrado y qué no:**
- Está demostrado que el hilo principal espera el cerrojo de estado que tiene la cancelación.
- Que el mutex por el que espera `Remove()` lo tenga el hilo principal mientras ejecuta el callback **se infiere, no se ve**: `sample` no muestra los propietarios de los cerrojos. Es el único hilo que está dentro de la entrega de Firestore.
- Con esa inferencia, el resultado es un bloqueo mutuo: el hilo principal queda detenido de forma permanente y la prueba nunca termina.

**Código implicado.** Es **código de producción**: `Packages/QSymKit/Sources/QSymInfrastructure/Firebase/FirestoreMessageRepository.swift`. `onTermination` llama a `registration.remove()` de forma síncrona. `ConversationSynchronizer` (`QSymMessaging`, línea 149) consume ese flujo en la app. No se ha modificado nada, por la restricción vigente.

**GOAWAY y la instancia residual.** No son necesarios para el bloqueo:
- persistencia-5 tuvo `goaway=0`, `token_rechazado=0` y 7 instancias vivas al empezar;
- en toda la fase 4, con 50 ejecuciones, no hubo ningún GOAWAY ni ningún token rechazado.

**Instancias de Firebase.** Nunca se eliminan dentro del proceso de pruebas. Se acumulan:
- de 7 a 9 en las suites aisladas;
- de 94–98 a 100 en las baterías completas.

Es una fuga de la infraestructura de pruebas. No se ha relacionado con ningún fallo.

### 18.5 I-2 (30 repeticiones con límite)

- 30/30 correctas, más la de verificación, sin incidencias, GOAWAY ni reintentos de pares.
- Puesta al día de los 300 entre 2,5 y 6,0 s, incluidos 2 s sin red.

I-2 no se reprodujo. **No se declara resuelta.**

### 18.6 I-6 (30 repeticiones) y fallo nuevo I-9

- Las tres pruebas instrumentadas (`lostConfirmation`, `lateReceiptAfterFailed` y `lateErrorDiscarded`) no fallaron en 30 repeticiones de `i6` ni en las 10 de `i17b`.
- Retraso máximo del planificador sobre 100 ms: 970 ms.

**I-6 no se declara resuelta.**

**I-9 (nueva).** En i6-15 falló `relaunchWithPending` (`SyncEngineTests.swift:179`), con la condición `server == ids && repo.storeCalls == ids`:
- el servidor tenía exactamente los 20 mensajes y en orden;
- pero la lista de llamadas a `store` no coincidía.

La prueba no registra el contenido de `storeCalls`, así que no se sabe si hubo una llamada de más, otro orden o una llamada del motor anterior. No estaba entre las 6 pruebas de la primera aparición de I-6 y no se le atribuye causa.

### 18.7 I-1 e I-7

| | Ejecuciones con traza | Fallos | Errores registrados por la traza |
|---|---|---|---|
| I-1 `identitySwitchInSameInstance` | 40 (30 en `i17s` + 10 en `i17b`) | 0 | 0 |
| I-7 `cacheIsolation` | 49 (persistencia, `i2` e `i17b`; la de persistencia-5 no llegó) | 0 | 0 |

Pasos más lentos:
- **I-1**: par A, 9,5 s como máximo;
- **I-7**: par A, 1,3 s como máximo.

Ninguna de las dos se reprodujo. **No se declaran resueltas.** El trabajo aislado de I-7 (`i17c`) está pendiente (§18.9).

### 18.8 i17b · error del diseño de la batería y fallos nuevos I-10 e I-11

**Error propio de diseño.** Las 5 pruebas de interfaz pasaron en i17b-1 y fallaron en las 9 repeticiones siguientes. `test01a` falló en «Primer arranque: se espera la pantalla de creación» y las otras cuatro, en cadena: tres no encontraron la identidad creada en `test01a` y la cuarta (`test03`) no vio la conversación. La batería repite todos los objetivos sobre el mismo simulador sin restablecerlo, y `test01a` exige un primer arranque. Es coherente con que la identidad de la repetición anterior persista en el simulador. En la CI normal, el simulador es nuevo en cada ejecución. **No es una incidencia del producto ni de First Connection.** Esas 9 repeticiones no valen para las pruebas de interfaz; para el resto de objetivos sí, porque se verificaron con 289 pruebas y 0 omitidas.

**I-10 (nueva).** i17b-4, `foreignNeverSent` (`SyncEngineTests.swift:288`). Tras una pausa fija de 200 ms, `storeCalls` estaba vacío y se esperaba el mensaje propio. No estaba entre las pruebas de I-6 y no se le atribuye causa.

**I-11 (nueva).** i17b-2, R2 de `TCPToggleProxyTests` (`:67`): «eco no listo en 5 s». El servidor de eco de la infraestructura de pruebas (un `NWListener`) no llegó a `.ready`. El síntoma es parecido al de I-3, pero el objeto es otro y no se le atribuye la misma causa.

### 18.9 Relanzamientos autorizados (`ios` e `i17c`, mismo commit `d2d302b`)

**`ios` (intento 2, trabajo 150251729798): fallo.**
- 289 pruebas, 288 correctas, 1 fallida y **0 omitidas**.
- `summarize-tests.sh` con `QSYM_REQUIRE_NO_SKIPS=1` ya no encuentra omisiones. Antes fallaba porque R3 y R4 se omitían en este trabajo; con la opción A esas pruebas no están y ninguna prueba de `test-cases.json` es de R3, R4 ni R3X.
- **Con esto queda verificada la opción A en el trabajo `ios`**: no se compilan R3 ni R4, no hay omisiones y el control sigue activo.
- R3 y R4 siguen siendo obligatorias para aceptar I-3; se ejecutaron en `base` (§18.2).

El único fallo es **R2** de `TCPToggleProxyTests` (`:67`): «el proxy no llegó a .ready (timeout, 5056 ms)». Es el síntoma de I-3 en el propio proxy y se registra como **reaparición de I-3** en el flujo normal de la CI, después de la opción A. Como cualquier fallo, el trabajo cuenta como fallido.

Los pasos posteriores a las pruebas (ensayo de reglas, C0–C4 y Q3) quedaron omitidos por ese fallo, como establece el workflow. No se ejecutaron y **no cuentan como satisfactorios**.

**`i17c` (intento 3, trabajo 150272724752): correcto.**
- La selección individual de `cacheIsolation` se verificó en la 1.ª repetición: 1 prueba, 0 omitidas en el registro y en el `xcresult`.
- Después, 30/30 correctas, sin errores en la traza y con liberaciones 0/0/0.
- El paso más lento fue la creación del par A, con 18,3 s como máximo. Queda dentro del límite de la operación (60 s), pero es el mayor observado.

I-7 no se reprodujo: 0 fallos en 79 ejecuciones (§18.7 y estas 30). **No se declara resuelta.**

### 18.10 Clasificación de las incidencias por impacto potencial

Criterios:
- **Alto**: hay evidencia directa de un defecto que podría afectar a la app o al criterio.
- **Medio**: el efecto es posible pero no está demostrado.
- **Bajo**: el efecto sería limitado aunque se confirmara.
- **Ninguno conocido**: no hay relación demostrada con el producto.

«Sin causa demostrada» significa exactamente eso.

| Incidencia | Producto | Infraestructura de pruebas | Criterios de aceptación de First Connection |
|---|---|---|---|
| **I-8** `accumulatedThreeHundred` colgada | **Alto.** Ciclo de bloqueo observado en las pilas, en código de producción (`FirestoreMessageRepository.live(in:after:)`, consumido por `ConversationSynchronizer`). Si ocurre en la app, el hilo principal queda bloqueado. Que el hilo principal tenga el mutex de Firestore se infiere. 1 de 50 en esta fase | **Alto.** Cuelga el proceso de pruebas hasta el límite | **Alto.** Afecta a la recepción en vivo y a la puesta al día (C3). Debe resolverse antes de aceptar |
| **I-2** más intentos abandonados y transacciones vivas de lo esperado | **Medio.** Si fuera real, el motor superaría su límite de transacciones vivas. Sin causa demostrada; 0 de 30 en esta fase | Medio | Medio. Afecta a C3 (sin duplicados, intentos acotados) |
| **I-9** `relaunchWithPending`: llamadas a `store` distintas de lo esperado | **Medio.** El estado del servidor era correcto, pero podría haber un envío repetido o desordenado al relanzar. Sin causa demostrada; no se sabe qué contenía `storeCalls` | Medio | Medio. Afecta a «se envía una sola vez» tras un relanzamiento |
| **I-1** `identitySwitchInSameInstance` → `.outcomeUnknown` | **Medio.** `.outcomeUnknown` es un resultado real del código de producción y puede verlo el usuario. Sin causa demostrada; 0 de 40 en esta fase | Medio | Medio. Afecta a la evidencia del cambio de identidad (aislamiento) |
| **I-7** `cacheIsolation` → `.outcomeUnknown` | **Medio.** Igual que I-1. 0 de 79 en esta fase | Medio | Medio. Afecta a la evidencia del criterio 8 (aislamiento de la caché) |
| **I-6** esperas de `SyncEngineTests` (6 pruebas originales) | Medio o bajo. Prueban el motor de producción con un doble del repositorio; no se ha demostrado si falla la prueba o el motor. 0 de 40 en esta fase | Medio | Bajo o medio. Afecta a la evidencia de C3 |
| **I-10** `foreignNeverSent` | Bajo. La prueba usa una pausa fija de 200 ms (es un hecho, no una causa demostrada) | Medio | Bajo |
| **I-5** 4 pruebas de identidad y red con `.timedOut` a los 63–67 s | Medio o bajo. Sin causa demostrada | Medio | Medio. Afecta a la evidencia de identidad y red |
| **I-3** el proxy de pruebas no llega a `.ready` (reaparece en `ios`, R2) | **Ninguno conocido.** `TCPToggleProxy` solo existe en las pruebas | **Alto.** Reaparece en la CI normal y los tiempos agotados masivos son episódicos en R3 y R3X | **Alto en el proceso.** La CI no queda en verde. I-3 sigue sin aceptarse y R3/R4 siguen siendo obligatorias |
| **I-11** el servidor de eco de las pruebas no llega a `.ready` | Ninguno conocido. Solo existe en las pruebas | Medio | Bajo. Mismo efecto en la CI que I-3 |
| **I-4** XCUITest «Failed to get background assertion» | Ninguno conocido | Medio | Bajo. Afecta a la evidencia de la interfaz |

Además (no son incidencias del producto):
- **Fuga de instancias de Firebase en el proceso de pruebas** (hasta 100). No se ha relacionado con ningún fallo.
- **Errores propios de esta fase:**
  - la comprobación de lo compilado, ya corregida en `2023f23`;
  - las pruebas de interfaz en `i17b`, porque la batería no restablece el simulador.

### 18.11 Propuestas (pendientes de autorización; no se ejecuta nada)

1. **I-8: corregir el código de producción.**
   - La cancelación no debería llamar a `registration.remove()` de forma síncrona: podría hacerse en otra cola, fuera del cerrojo de estado de la tarea.
   - Añadir una prueba de regresión que cancele mientras Firestore entrega una instantánea.
   - Requiere autorización expresa para modificar `QSymKit` (`QSymInfrastructure`).
2. **I-9:** registrar en la prueba el contenido de `storeCalls` cuando la comprobación falle. Solo código de pruebas.
3. **`i17b`:** si se autoriza otra batería, restablecer el simulador entre repeticiones o ejecutar las pruebas de interfaz aparte.
4. **No relanzar más baterías** hasta tener nueva instrumentación o un cambio que se pueda evaluar: las de esta fase ya no aportan evidencia nueva sobre I-1, I-2, I-6 ni I-7.

## 19. C5 · Estabilización: corrección de I-8 e instrumentación de I-9 (autorizadas por LF’AZ)

**Alcance de la autorización.** Excepción limitada a la restricción sobre el código de producción:
- solo `Packages/QSymKit/Sources/QSymInfrastructure/Firebase/FirestoreMessageRepository.swift`;
- solo para corregir I-8;
- solo en `investigation/i3-tcp-proxy`.

No se modifica ningún otro componente de producción. Nada se incorpora a First Connection ni a `main`.

### 19.1 Corrección de I-8 (documentada antes de ejecutarla en la CI)

**Cambio.** `live(in:after:)` ya no llama a `registration.remove()` dentro de `onTermination`. Un `LiveListenerLifecycle`, uno por flujo:
- **instala la terminación antes de crear el listener**, para cubrir también una terminación temprana;
- **retira el listener exactamente una vez**: un `Mutex` toma la acción de retirada una sola vez, aunque haya varias terminaciones, terminaciones concurrentes o una terminación anterior al registro;
- **no bloquea al terminar**: la retirada se programa en una cola serie propia (`com.lfaz.qsym.messages.listener-release`). `terminate()` no la ejecuta en el hilo que cancela ni la espera, y así se rompe el ciclo de §18.4;
- **descarta los callbacks tardíos**: si el flujo ya terminó, el callback no entrega nada (`isTerminated`). Las métricas de consumo se siguen registrando igual que antes.

Queda una ventana: la terminación puede llegar justo después de la comprobación. En ese caso `yield` sobre un flujo terminado no tiene efecto, y la terminación ya no espera a Firestore.

**Lo que no cambia:** la consulta, el orden, el filtro de instantáneas (`emission(for:in:)`), el mapeo de errores, la finalización con error y el aislamiento por identidad y conversación (cada flujo tiene su propia consulta y su propio ciclo de vida).

**Mismo patrón fuera de la autorización.** `FirestoreConversationRepository.swift:159` (`conversations(of:)`, consumido por `ConversationViewModels`) también llama a `box.registration.remove()` dentro de `onTermination`. **No se ha modificado.** Queda registrado como riesgo del mismo tipo, pendiente de autorización.

### 19.2 Pruebas

1. **Unitarias deterministas, sin Firebase** (`LiveListenerLifecycleTests`, 7 pruebas en `QSymInfrastructureTests`). Comprueban que la retirada:
   - ocurre una sola vez con 64 terminaciones en paralelo;
   - ocurre una sola vez si la terminación llega antes del registro;
   - es independiente entre ciclos de vida;
   - no ocurre sin terminación.

   También comprueban la detección de callbacks tardíos y que `terminate()` no espera a la retirada. Dos de ellas modelan el ciclo de §18.4 con dos hilos y un cerrojo que representa el mutex de Firestore, y comparan los dos comportamientos:
   - **retirada síncrona (anterior):** se debe detectar el bloqueo;
   - **`LiveListenerLifecycle`:** no debe haber bloqueo y debe haber una sola retirada.
2. **Regresión contra el emulador** (`LiveCancellationIntegrationTests.cancelDuringDelivery`):
   - 300 mensajes previos y un cliente que escribe sin parar;
   - 120 ciclos de abrir el flujo, esperar la primera entrega y cancelar tras un retardo fijo distinto en cada ciclo (0–79 ms);
   - la cancelación, en un hilo propio con un vigilante de 15 s: si no vuelve, se registra `EVIDENCIA I-8 regresión · BLOQUEO` y se aborta el proceso, porque un hilo principal bloqueado no se puede recuperar;
   - al final: todas las retiradas terminadas y un flujo nuevo igual a la línea temporal del servidor, sin pérdidas ni mensajes de otra conversación.

   Forma parte de la suite de integración normal.
3. **Comparación anterior/posterior en el mismo equipo** (modo `i8cmp`):
   - se compila además una variante anterior, en una carpeta aparte: el archivo de `d2d302b` (retirada síncrona) más la definición, sin usar, de `LiveListenerLifecycle`, que las pruebas necesitan para compilar;
   - el archivo se restaura y se comprueba que vuelve a ser idéntico al del commit;
   - 5 ejecuciones con la corrección y 5 con la variante anterior, alternando el orden; la 1.ª verifica la selección individual.
   - Las ejecuciones de la variante anterior se registran como `rc_control` con su veredicto. Si no se bloquea en ninguna de las 5, el resultado es `rc=94`: la prueba no habría demostrado que discrimina, y cuenta como fallo.
4. **`accumulatedThreeHundred`** (modo `i8acc`): 30 repeticiones aisladas con la corrección y la selección verificada.

   Antes se colgó 1 vez de 50 (fase 4) y 1 de 2 (fase 3). Con 30 repeticiones no se puede demostrar estadísticamente la ausencia del bloqueo. La demostración la dan las pruebas 1 a 3; esta comprueba que la prueba original sigue correcta.

### 19.3 I-9 · Instrumentación (solo pruebas; el motor no cambia)

En `relaunchWithPending`, cada motor («antes» y «después» del relanzamiento) recibe un envoltorio de pruebas (`I9TaggedRepository`). El envoltorio etiqueta cada `store` y lo reenvía al mismo doble, con las mismas respuestas y el mismo orden.

Siempre se imprime `EVIDENCIA I-9 · llamadas a store=…`. Si la comprobación (sin cambios) falla, se imprime el detalle:
- orden y cantidad de llamadas;
- identificadores sintéticos (ULID de la prueba);
- motor de cada llamada, posición esperada, tiempos y resultado;
- repetidos, ausentes, no esperados y primera diferencia de orden;
- hitos de la prueba (motor «antes» detenido, red disponible, `waitUntilIdle`).

No se registran cuerpos de mensaje, credenciales ni tokens.

### 19.4 Verificador de lo compilado (`2023f23`)

El modo `compcheck` compila las 4 configuraciones en el mismo equipo: normal, R3/R4, R3X y ambas. En cada una exige el control positivo y el resultado esperado de los tres tipos. Después vuelve a la compilación normal, la comprueba otra vez y ejecuta `QSymInfrastructureTests`: 101 pruebas, 0 omitidas, con la línea de I-9.

### 19.5 Ejecución

Una ejecución de la CI en la rama aislada, con estos trabajos:
- `compcheck`, `i8cmp` e `i8acc`;
- el trabajo normal `ios`, con `QSYM_REQUIRE_NO_SKIPS=1` y la regresión de I-8 dentro de la suite;
- el trabajo de Windows.

No se repiten las baterías de I-1, I-2, I-6 ni I-7. Los resultados se añadirán en §19.6.

### 19.6 Resultados (ejecución 48893519272, `ff6bba6`)

Conclusión general de la ejecución: **fallo**. Fallaron `ios`, `compcheck`, `i8cmp` e `i8acc`; en los tres últimos, por el verificador no válido. Se registran todos los resultados, también los desfavorables.

**I-8 · comparación antes y después (`i8cmp`).** Selección individual verificada en la 1.ª repetición. La variante anterior se preparó, se compiló aparte y el archivo de producción se restauró idéntico al del commit.

| Variante | Ejecuciones | Resultado | Cancelación (p50 / p95 / máx.) |
|---|---|---|---|
| Anterior (`d2d302b`, retirada síncrona) | 5 | Bloqueo en 5 de 5: ciclo 8 en la 1.ª, ciclo 0 en las otras 4; proceso abortado por el vigilante de 15 s | No vuelve |
| Corregida (`LiveListenerLifecycle`) | 5 | 5 de 5 conformes: 120 ciclos cada una, «retiradas terminadas=sí», servidor y emisión coinciden | Peor caso por ejecución: p50 ≤ 0,050 ms; p95 ≤ 0,428 ms; máx. ≤ 6,318 ms |

El orden se alternó (en las repeticiones pares, primero la anterior). La carga del equipo antes de cada ejecución fue alta y variable (loadavg de 1 min entre 10,5 y 228), sin un patrón que separe las variantes. Que la variante anterior se bloquee 5 de 5 con esta prueba y la corregida 0 de 5 relaciona el bloqueo con la retirada síncrona en `onTermination`. No demuestra que no queden otros bloqueos.

**I-8 en la suite normal (`ios`).** Las 7 pruebas de `LiveListenerLifecycleTests` pasan, incluido el modelo del orden de cerrojos (el comportamiento anterior detecta el bloqueo; el corregido no se bloquea y retira una vez). `cancelDuringDelivery` pasa: 120 ciclos; cancelación p50 0,046 ms, p95 1,074 ms, máx. 15,096 ms; 350 mensajes en el servidor; retiradas terminadas.

**I-8 · `accumulatedThreeHundred` (`i8acc`).** **30 de 30 conformes** con la corrección. Selección individual verificada en la 1.ª repetición. Cada repetición tiene 1 prueba ejecutada y 0 omitidas, sin bloqueos y con `rc=0`. Las pruebas duraron entre 7,4 y 53,8 s. GOAWAY: 0 en las 30 repeticiones. Flujos cortados: 0 en 5 repeticiones, 1 en 22 y 2 en 3 (la prueba reabre el proxy). El planificador registró como máximo 230 ms de exceso. La carga del equipo antes de las repeticiones llegó a 433 de loadavg. El trabajo terminó en fallo solo por `compilación-i8acc rc=97`, el verificador no válido que se explica más abajo. En la fase 4, la misma prueba se colgó 1 vez en 50 ejecuciones (I-8, 2.ª vez). Su ausencia en 30 repeticiones no basta por sí sola para cerrar I-8; la evidencia principal es la comparación de `i8cmp`.

**I-9 (instrumentación).** La línea `EVIDENCIA I-9` aparece en `ios` y en `compcheck`, con 20 llamadas a `store`, 20 en el servidor y 20 esperadas. La comprobación no falló, así que todavía no hay registro detallado de un fallo. I-9 sigue abierta.

**Verificador de lo compilado (`2023f23`): no válido.** El control positivo (`TCPToggleProxyTests`, que se compila siempre) dio «no» en las 5 configuraciones de `compcheck` y en las 2 de `i8cmp`. Cada una se registró como `compilación-<config> rc=97`, como estaba previsto. La causa es un error propio del método:
- Swift comprime las palabras repetidas de los nombres codificados: la palabra «Tests» se escribe como referencia al nombre del módulo `QSymIntegrationTests`;
- por eso no aparece el texto literal de `TCPToggleProxyTests`, `TCPToggleProxyR3Tests` ni `TCPToggleProxyR4Tests`;
- sí aparece `I3ConcurrencyExperiment` (no termina en «Tests»), que dio «yes» justo en experimento y ambas, y «no» en las demás.

Mientras el verificador no se valide, **no hay evidencia de que R3/R4 se compilen y ejecuten** con el método nuevo. La corrección se describe en §19.7.

**Trabajo `ios`: 289 superadas, 8 fallidas, 0 omitidas** (`QSYM_REQUIRE_NO_SKIPS=1`).
- **I-6, nueva aparición:** 7 pruebas de `SyncEngineTests`, en las suites C3 y Observación 2 (líneas 228/231, 258/262, 284/287/289, 538/542, 556, 583 y 604). Cada una agotó su espera de unos 15 s. El planificador midió excesos de hasta 2075 ms sobre 100 ms (p95). En «Tiempo agotado con la transacción viva…» (línea 231), `storeCalls` registró **una llamada de más** con el mismo MessageID (3 llamadas; se esperaban 2). Es un comportamiento distinto del esperado, no solo una espera agotada, y se registra así. Sin causa atribuida. En `compcheck`, las mismas 101 pruebas pasaron (con excesos de 715 ms).
- **I-12 (interfaz):** `test00_DiagnosticsScreen` falló en `UITests/QSymUITests.swift:46` con «Failed to get screenshot: Timed out while requesting screenshot». La pantalla ya mostraba los elementos esperados; lo que no volvió a tiempo fue la captura (unos 44 s). Sin causa atribuida.
- No se relanzan ni se inician baterías sobre estas incidencias.

### 19.7 Verificador de lo compilado corregido (`0af43ae`, autorizado por LF’AZ)

- **Método:** se leen los símbolos definidos (`nm -U`) de los binarios Mach-O del paquete, se traducen con `swift demangle` y se buscan nombres cualificados por el módulo (`QSymIntegrationTests.<Suite>`).
- **Controles**; si falla cualquiera, la comprobación no es válida y cuenta como fallo:
  - positivo: `TCPToggleProxyTests`, que se compila siempre;
  - negativo: un nombre de tipo inexistente, que no debe aparecer;
  - traducción: debe haber símbolos traducidos del módulo;
  - en cada configuración, las suites que no deben compilarse deben dar «no».
- **Ejecución:** solo el modo `compcheck`. La nueva entrada manual `solo_investigacion` deja fuera `ios` y `windows` en esa ejecución; push y PR no cambian. Los criterios de aceptación y `QSYM_REQUIRE_NO_SKIPS=1` no cambian.

**Resultado (ejecución 48909019198, `0af43ae`): verificador validado; trabajo en fallo por I-6.**

| Configuración | Símbolos traducidos del módulo | Control + | Control − | R3 | R4 | R3X | Veredicto |
|---|---|---|---|---|---|---|---|
| normal | 7424 | yes | no | no | no | no | conforme |
| carga (`QSYM_I3_LOAD_TESTS`) | 7657 | yes | no | **yes** | **yes** | no | conforme |
| experimento (`QSYM_I3_EXPERIMENT`) | 7707 | yes | no | no | no | **yes** | conforme |
| ambas | 7940 | yes | no | **yes** | **yes** | **yes** | conforme |
| normal-final | 7424 | yes | no | no | no | no | conforme |

El método distingue las cinco configuraciones en ambos sentidos: suites presentes cuando se compilan y ausentes cuando no. Es la **validación del verificador**. No sustituye a la verificación de ejecución de R3/R4, que se hace en su trabajo (`base`): R3/R4 siguen siendo obligatorias para aceptar I-3 y no se han ejecutado en esta ejecución.

**`unitarias` (`QSymInfrastructureTests`): 101 ejecutadas, 0 omitidas, 6 incidencias en 3 pruebas (`rc=65`). Es I-6 otra vez.** Las fallidas son de la suite C3:
- «Tiempo agotado con la transacción viva…» (línea 230): `overlapWaits` fue 0 (se esperaba ≥ 1); `timeouts` y `lateReceipts` fueron 1, como se esperaba;
- «Recibo tardío después de un failed…» (línea 261): el historial fue `pending → sent` sin pasar por `failed`, que la prueba exige como paso intermedio;
- «Un error tardío de un intento anterior se descarta» (líneas 284–289): el error no se descartó y el mensaje quedó en `failed`.

Las dos primeras fallaron rápido (unos 2,3 s) y la tercera agotó su espera (13,5 s). Esta firma es distinta de la del trabajo `ios` de 48893519272: allí, esperas de 15 s agotadas y una llamada a `store` de más. La carga del equipo antes de la ejecución fue baja (loadavg de 1 min: 12,3), pero el planificador midió excesos de hasta 761 ms. Sin causa atribuida. La línea `EVIDENCIA I-9` aparece: 20 llamadas a `store`, 20 en el servidor y 20 esperadas. Siguiendo la instrucción, no se relanza ni se inicia ninguna batería.

## 20. C5 · Fase de recuperación funcional (autorizada por LF’AZ)

Cada intervención va en su propio commit en `investigation/i3-tcp-proxy`:

| Commit | Intervención |
|---|---|
| `7406e22` | Patrón de I-8 en la lista de conversaciones: corrección y regresión |
| `5a2fcb6` | I-6: instrumentación y escenarios deterministas (solo pruebas) |
| `7418f17` | I-6: pruebas de modelo de I-8 sin bloquear el pool cooperativo (hipótesis) y modo `i6cmp` |
| `4ffefa0` | I-3/I-11: sockets BSD en `TCPToggleProxy` e `I3EchoServer` (solo pruebas) |
| `50dca3b` | CI de la rama aislada: trabajos `base`, `i8lista` e `i6cmp` |

El único cambio de producción es `FirestoreConversationRepository.swift`; el motor de sincronización no cambia.

### 20.1 Patrón de I-8 en `conversations(of:)`

**Cambio:** el mismo `LiveListenerLifecycle` que en los mensajes. La terminación del flujo nunca retira el listener en su propio hilo. La retirada ocurre una sola vez, en una cola aparte. Los callbacks que llegan después de terminar, con datos o con error, se descartan. Ninguna otra función de producción cambia.

**Prueba de regresión `ConversationListCancellationIntegrationTests.cancelDuringDelivery`:**
- B tiene 200 conversaciones con interlocutores ficticios más una real con A;
- durante toda la prueba se actualiza `createdAt` de una conversación ficticia cada ~100 ms, así que la lista de B recibe instantáneas continuamente. Las conversaciones ficticias se escriben de forma administrativa en el emulador (`EmulatorAdmin.writeConversation`, solo pruebas), con los campos exactos del esquema;
- 120 ciclos: abrir la lista, esperar la primera entrega y cancelar con un retardo de 0–79 ms, con el mismo vigilante de 15 s que aborta el proceso;
- al final comprueba:
  - que todas las retiradas han terminado;
  - que una lista nueva de B contiene exactamente sus 201 conversaciones, sin duplicados ni ajenas;
  - que la lista de A contiene solo la suya (aislamiento).

**Control (`i8lista`):** el archivo de producción de `aadc50a` (retirada síncrona) se compila aparte y se restaura idéntico. Se ejecutan 3 corregidas y 3 anteriores, alternadas. Si la anterior no se bloquea nunca, la prueba no demuestra que discrimine, y eso cuenta como fallo.

### 20.2 I-6 · Instrumentación, análisis y escenarios deterministas

**Instrumentación** (solo pruebas; las comprobaciones originales no cambian):
- `I6Outbox` registra cada operación del motor sobre el outbox:
  - intento iniciado, con su número;
  - recibo (`stored`/`alreadyStored`);
  - error reintentable o definitivo, con el intento del que viene;
  - estado antes y después, y si tuvo efecto.
- El doble ya registraba cada llamada a `store`, con su comportamiento y su resultado.
- Al final, cada una de las 9 pruebas afectadas imprime una clasificación con tres ejes:
  - **intento adicional**: más de una llamada a `store` con el mismo MessageID;
  - **documento duplicado**: más de un documento con el mismo MessageID en el servidor;
  - **transición incorrecta**: un mensaje sale de `sent`, o un error de un intento no vigente cambia el estado.
- La medida añade dos lecturas del outbox por operación: altera el reparto de tiempos, aunque no el comportamiento.

**Garantías de idempotencia y deduplicación**, comprobadas en el código:
- todos los intentos de un mensaje usan el mismo MessageID;
- `FirestoreMessageRepository.store` guarda dentro de una transacción: si el documento ya existe con el mismo remitente y los mismos bytes, devuelve `alreadyStored`; si existe con otro contenido, `idCollision`;
- las reglas 001-C solo permiten **crear** mensajes, nunca modificarlos;
- el doble de las pruebas guarda por MessageID con la misma regla;
- un intento adicional no puede producir, por diseño, un segundo documento.

**Análisis de las firmas observadas**, con el código del motor (sin ejecutar nada nuevo):

| Firma (ejecución) | Secuencia compatible con el código | Clase | Qué falló |
|---|---|---|---|
| Llamada de más a `store` con el mismo MessageID; servidor `[primero, segundo]` (48893519272, `lateReceiptAfterTimeout`) | El tiempo límite (100 ms) vence. El bucle espera a la transacción viva hasta el margen de gracia (5 s en esta prueba). Si el resultado retenido 600 ms no llega antes, el motor **abandona** el intento y lanza otro con el mismo MessageID, como está diseñado (§15 P2). Las comprobaciones de servidor e historial de esa prueba pasaron | **Intento adicional**, sin documento duplicado ni transición incorrecta | La premisa de tiempos de la prueba («el resultado llega antes que la gracia»). Con excesos del planificador de hasta 2 s y pruebas de 15 s, es compatible. No está demostrado: esa prueba no registraba `abandonedAttempts` |
| `overlapWaits = 0` con `timeouts = 1` y `lateReceipts = 1` (48909019198) | El recibo tardío se aplica durante la espera de `recordRetryable` (reentrada del actor), antes de que el bucle vuelva a mirar el mensaje. Entonces ya no hay nada que esperar | Ninguna de las tres: comportamiento correcto | La premisa de orden de la prueba |
| Historial `pending → sent` sin `failed` (48909019198, `lateReceiptAfterFailed`) | El resultado retenido (700 ms) llega antes de que el motor abandone el intento, y el segundo intento (`notAllowed`) no llega a lanzarse | Ninguna de las tres: comportamiento correcto | El escenario de la prueba no se alcanzó |
| Error tardío no descartado; mensaje en `failed` (48909019198, `lateErrorDiscarded`) | El error retenido (700 ms) llega **antes** de abandonar el intento: es el intento vigente y es definitivo, así que el motor marca `failed`, como está diseñado. El escenario «error de un intento anterior» no se alcanzó | Ninguna de las tres según el diseño, pero la prueba no lo distingue | La premisa de tiempos |
| Esperas de 10–15 s agotadas en las pruebas de Observación 2 (48893519272) | El motor necesita unos 0,5 s de reloj real (límite, reintento y gracia). Las esperas de 10 s se agotaron | Sin clasificar: la prueba no llegó al punto que comprueba | Falta de avance de las tareas del proceso (los excesos medidos del planificador llegan a 2 s) |

**Conclusión provisional, sin causa demostrada:**
- todas las firmas observadas son compatibles con comportamientos **diseñados** del motor, alcanzados porque las pruebas dependen del reloj real y el proceso tuvo retrasos grandes;
- ninguna muestra un documento duplicado ni una salida de `sent`;
- la instrumentación nueva lo confirmará o lo refutará en la próxima aparición, porque registra el abandono, el intento de cada error y su efecto.

**Hipótesis nueva sobre los retrasos (`7418f17`):**
- las pruebas de modelo de I-8 añadidas en `ff6bba6` (`LiveListenerLifecycleTests`) eran síncronas y bloqueaban hilos del pool cooperativo con semáforos y `queue.sync {}`; el modelo del comportamiento anterior, hasta 5 s;
- en la CI, esa suite corrió a la vez que las del motor (registro de `ios`, 48893519272), en equipos de 3 núcleos;
- desde que existen, I-6 apareció en **2 de las 3** ejecuciones de `QSymInfrastructureTests`; antes de ellas, en **0 de 40** repeticiones (fases 3 y 4);
- I-6 ya había aparecido 3 veces antes de esas pruebas, así que no pueden ser la única causa;
- **corrección propuesta y aplicada (solo pruebas):** el escenario del bloqueo corre en hilos propios y las colas se esperan sin bloquear; mismas pruebas y mismas comprobaciones;
- **evaluación (`i6cmp`):** `QSymInfrastructureTests` completo, 12 veces con cada variante (la bloqueante de `5a2fcb6` y la nueva), alternadas en el mismo equipo.

**Escenarios deterministas (`MessageSyncEngineDeterministicTests`, 7 pruebas):** las mismas situaciones y las mismas comprobaciones que las originales, que se conservan, pero con el orden de los eventos fijado por la prueba:
- `ManualAttemptTimer`, inyectado por el parámetro `sleep` del motor, hace que el tiempo límite del intento *k* venza solo cuando la prueba lo indica. Las demás esperas por `sleep` (reintento, sin red) vuelven de inmediato;
- los resultados de `store` se retienen con compuertas (`hold`);
- el margen de gracia es 60 s cuando el escenario exige esperar a la transacción viva y 0 cuando exige abandonarla. El motor mide la gracia con el reloj real, pero con esos dos valores el resultado no depende de él;
- límite: `waitForOverlap` y `waitUntilIdle` usan el reloj real del motor y no se pueden inyectar sin cambiar producción. Las pruebas esperan **condiciones**, no tiempos.

**Propuesta de corrección del motor: ninguna por ahora.** No hay evidencia de un defecto del motor. Si la instrumentación muestra uno, se presentará la causa y la propuesta antes de tocar el motor.

### 20.3 I-3 / I-11 · Sockets BSD (solo pruebas) y su equivalencia

| Garantía original | Con `NWListener` | Con sockets BSD |
|---|---|---|
| Solo se devuelve un proxy escuchando con puerto real | `.ready` y `listener.port ≠ 0` | `bind` + `listen` correctos y `getsockname ≠ 0`, en la cola del proxy |
| Límite operativo de 5 s (C4), con error explícito | Plazo en la cola frente a `.ready` | El mismo plazo en la misma cola, frente a la apertura. La apertura o termina antes del plazo o no empieza (`ListenerMonitor`) |
| Compuerta de R1/R1b | Retiene `listener.start` | Retiene `bind`/`listen` |
| Resolución única (R7) | `ListenerMonitor` | Sin cambios |
| Liberación verificable (R6, R3, R4) | `.cancelled` libera el recuento | El cierre del socket de escucha (cancelación de su `DispatchSource`) libera el recuento. Un listener que no llegó a abrirse se libera en el camino de error. `release` es idempotente |
| Reapertura del mismo puerto (C5, R4) | `allowLocalEndpointReuse` y reintento dentro de 5 s | `SO_REUSEADDR` y el mismo reintento dentro de 5 s |
| Fallo después de estar listo (C6) | `.failed` posterior | Error de `accept` distinto de `EAGAIN`/`EINTR`/`ECONNABORTED`, informado por el mismo camino |
| Modos `forward`, `refuse`, `blackhole` | `NWConnection` | Dos hilos propios por conexión, con `read`/`write` bloqueantes fuera del pool cooperativo. `refuse` cierra el puerto (ECONNREFUSED) y corta las conexiones; `blackhole` retiene la conexión sin leer |
| Errores «Infraestructura de prueba: …» (C7) | Sí | Sí; también los del servidor de eco, que conserva el texto «eco no listo en 5 s» |

**Cambios de comportamiento observables:**
- solo se escucha en 127.0.0.1; antes, en todas las interfaces. Todas las pruebas se conectan a 127.0.0.1;
- todos los sockets llevan `SO_NOSIGPIPE`: escribir en una conexión cerrada devuelve un error y no termina el proceso.

**No cambian:** `I3OriginalProxy` (referencia de control de R3X), `I3Client` (el cliente de las pruebas) ni la app.

### 20.4 Ejecución

Ejecución 48914617646 sobre `50dca3b`, con estos trabajos:
- `ios`: suite normal con `QSYM_REQUIRE_NO_SKIPS=1`, que incluye todo lo anterior;
- `base`: R1–R7, R3 y R4 obligatorias, y 10 + 10 suites de red y persistencia con el proxy BSD;
- `i8lista`;
- `i6cmp`;
- `windows`.

Los resultados se añadirán en §20.5.

### 20.5 Resultados (ejecución 48914617646, `50dca3b`)

Conclusión de la ejecución: **failure** (trabajos `ios` e `i6cmp`). Se conserva tal cual; no se relanza.

| Trabajo | Resultado |
|---|---|
| `windows` | Satisfactorio |
| `i8lista` | Satisfactorio. Verificador conforme (controles positivo y negativo; R3, R4 y el experimento no compilados en este modo). Corregida 3/3, 1 prueba ejecutada y 0 omitidas en cada una. Control: la variante anterior se bloquea 3 de 3 (ciclos 21, 0 y 5; rc 65) |
| `base` | Satisfactorio. Verificador conforme (R3 y R4 compiladas, sí/sí). R1–R7, R3 y R4 ejecutadas y verificadas (1 ejecutada, 0 omitidas); red 10/10 y persistencia 10/10 con el proxy BSD |
| `i6cmp` | Fallo esperado por diseño del modo: variante anterior (bloqueante) con fallo en 3 de 12; variante actual 0 de 12. 108 pruebas, 0 omitidas en las 24 |
| `ios` | Fallo. 0 omitidas. Integración 65/65 (incluida la regresión de I-8 sobre mensajes) e interfaz 6/6 (I-12 no reaparece; no se declara resuelta). Unitarias: 108 pruebas, 7 incidencias en 4 pruebas de I-6 |

**i8lista · resumen de las corregidas.** Las tres: 120 ciclos, lista B = 201/201, lista A = 1, retiradas terminadas. Cancelación p95 entre 0,40 y 0,50 ms; máximo 2,9 ms. Escrituras concurrentes durante los ciclos: 35 a 48.

**base · R1–R7 con sockets BSD.**
- R1: creación rechazada a los 5034 ms con la compuerta retenida (comportamiento esperado de R1; plazo original de 5 s). R1b: creado tras 1505 ms, eco correcto.
- R2: destino caído, cierre en 45 ms.
- R3 (obligatoria): 200 proxys en 3 núcleos, 0 errores, 0 inalcanzables. Creación p50 1509 ms, p95 1538 ms, máximo 1541 ms, dentro de los 5 s. La señal de listo tarda p95 30 ms; casi todo el tiempo es espera del planificador (p50 1496 ms). Cierre: 200 registrados, 0 vivos, liberados en 102 ms, 0 puertos reenviando.
- R4 (obligatoria): 100 ciclos, 0 fallos; reapertura p95 17 ms, máximo 2455 ms. Cierre: 101 registrados, 0 vivos.
- R5: 1 MiB en 7 ms, bytes idénticos. R6: 0 listeners vivos tras R1. R7: 100 rondas × 100 señales, una sola resolución por ronda.
- Red y persistencia: 20/20, 0 incidencias, 0 puertos 0, 0 tokens rechazados. Los «flujos cortados» (5 a 8 por ejecución) son los cortes que provocan las propias pruebas.

Con esto, **I-3/I-11 queda en «corrección experimental validada»** para el proxy de pruebas: R3 y R4 pasan con sus plazos originales y la liberación es verificable. No se declara cerrada por una sola ejecución.

**I-6 · Lo que muestra la instrumentación.**

Pruebas que fallan en `ios` (y con las mismas firmas en `i6-bloq-1`, `-2` y `-3`):

| Prueba | Línea | Lo observado | Clasificación |
|---|---|---|---|
| Recibo tardío tras tiempo agotado (original) | 231 | `overlapWaits` = 0 | — |
| Recibo tardío tras failed (original) | 263 | Historial `pending → sent` sin `failed`; 1 sola llamada a `store`, `timeouts` = 1, `lateReceipts` = 1 | adicional=no · duplicado=no · sale de sent=no |
| Error tardío descartado (original) | 287–292 | Historial `pending → failed(notAllowed)`; el error del intento 1 se aplica porque sigue siendo el vigente | — |
| Determinista · recibo tardío tras failed | 977 | Outbox `pending → failed → sent` (correcto); el registrador aún no tenía `sent` | adicional=sí (por diseño) · duplicado=no · sale de sent=no |

Lectura de la traza:
1. **Las tres originales.** El temporizador de 100 ms se ejecuta con un exceso del planificador de unos 650 ms (medido: p50 653 ms en todas las pruebas al arrancar). Para entonces, el `store` del primer intento, retenido 0,6–0,7 s, ya ha devuelto su resultado y no se lanza segundo intento. El escenario que la prueba pretende construir (un segundo intento que precede al resultado tardío) no llega a darse. En el orden que sí se dio, el motor aplica sus reglas: el recibo del intento vigente pasa a `sent`; el error del intento vigente pasa a `failed`.
2. **La determinista.** Es un fallo de la prueba, no del motor: comprueba el estado del outbox y lee enseguida el historial del registrador, que recibe las emisiones de forma asíncrona. Corregido en `5fd7e18` (solo pruebas): antes de leer el historial se espera a que el registrador tenga el estado vigente del outbox, con una comprobación explícita. Sin cambios en plazos ni expectativas.
3. **Distinción pedida.** En las cuatro: ningún intento adicional fuera de los que el escenario provoca, ningún documento duplicado (servidor con 1 documento por MessageID) y ninguna transición incorrecta (nunca sale de `sent`; los resultados tardíos se aplican o descartan según la regla documentada en §20.2).
4. **Contra mi hipótesis anterior.** `i6cmp` mostró 3/12 con las pruebas del ciclo de vida bloqueantes y 0/12 sin ellas. Pero el trabajo `ios` ya usaba la variante no bloqueante y falló igual. La hipótesis «los bloqueos de esas pruebas causan I-6» no se sostiene como causa única. Lo que sí se observa en todos los fallos es el exceso del planificador al comienzo del proceso.

**Causa identificada (con la evidencia disponible).** Las tres pruebas originales dependen del orden de tiempo real entre un temporizador de 100 ms y retenciones de 0,6–0,7 s. Con excesos del planificador de ese orden, el orden se invierte y el escenario no se construye. No se ha observado ningún defecto del motor. No se declara I-6 cerrada.

**Propuesta de corrección (pendiente de autorización).** No cambiar el motor. Sustituir en esas tres pruebas originales el reloj real por el `ManualAttemptTimer` y las compuertas, como en sus equivalentes deterministas, conservando todas sus expectativas. Así el orden queda fijado por eventos y no por el reloj. Es un cambio en criterios de prueba existentes: requiere aprobación expresa.

## 21. C5 · Consolidación de la recuperación funcional (autorizada por LF’AZ)

Aceptado por LF’AZ como E1: la corrección del patrón de I-8 en la lista de conversaciones (3/3 bloqueos con la variante anterior, 3/3 satisfactorias con la corregida, 360 ciclos). También la evidencia favorable de I-3/I-11 con sockets BSD, sin cerrar las incidencias. I-6 sigue abierta: la explicación del intento adicional histórico es compatible con el diseño, pero no está demostrada retrospectivamente.

### 21.1 I-6 · Las tres pruebas originales con eventos en lugar del reloj real

Solo cambia el código de pruebas (`SyncEngineTests.swift`). El motor y el resto de producción no cambian. El número de pruebas sigue siendo 108.

Herramientas:
- `ManualAttemptTimer` (de §20.2): el tiempo límite de cada intento vence solo cuando la prueba llama a `fire`. Cualquier otra espera del motor (reintento, sondeo sin red) sigue sin bloquear.
- Compuertas (`Gate`): la respuesta retenida sale cuando la prueba abre la compuerta, en el punto del escenario que corresponde.
- Comportamiento nuevo del doble, `storeThenHold(Gate)`: guarda al instante y responde al abrir la compuerta. Es `delayResult` con el orden fijado por un evento.

| Prueba | Antes (reloj real) | Después (eventos) | Lo que no cambia |
|---|---|---|---|
| Tiempo agotado con la transacción viva (`lateReceiptAfterTimeout`) | 1.º `delayResult(600 ms)`; el límite de 100 ms tenía que vencer antes de esos 600 ms | 1.º `storeThenHold(gate)`. Evento 1: vence el límite del 1.º intento. Evento 2: con el bucle esperando a la transacción viva, se abre la compuerta | Límite 100 ms y gracia 5 s; `timeouts == 1`, `lateReceipts == 1`, `overlapWaits ≥ 1`; `storeCalls == [primero, segundo]`; nunca `failed`; nunca sale de `sent`; servidor `[primero, segundo]` |
| Recibo tardío después de un failed (`lateReceiptAfterFailed`) | 1.º `delayResult(700 ms)`, 2.º `fail(.notAllowed)`; el failed del 2.º tenía que llegar antes de esos 700 ms | 1.º `storeThenHold(gate)`, 2.º `fail(.notAllowed)`. Evento 1: vence el límite del 1.º. Tras la gracia, el 2.º falla. Evento 2: con `failed` ya registrado, se abre la compuerta | Límite 100 ms y gracia 50 ms; historial con `failed(notAllowed)` y que termina en `sent`; nunca sale de `sent`; 1 documento en el servidor |
| Error tardío descartado (`lateErrorDiscarded`) | 1.º `delayThenFail(700 ms, .notAllowed)`, 2.º `pass`; el éxito del 2.º tenía que llegar antes de esos 700 ms | 1.º `hold(gate, failing: .notAllowed)` (no guarda y falla al abrir), 2.º `pass`. Evento 1: vence el límite del 1.º. Tras la gracia, el 2.º guarda. Evento 2: con `sent` ya registrado, se abre la compuerta | Límite 100 ms y gracia 50 ms; `discardedLateErrors ≥ 1`; termina en `sent`; nunca `failed` |

Se conservan la traza de I-6 (`I6Trace`, `I6Outbox`, emisiones y clasificación final) y todas las comprobaciones originales. Las esperas siguen siendo por condición, con el mismo límite de 10 s; no se añaden reintentos.

**Lo que se añade (sin relajar nada).**
- Cada prueba comprueba también que el tiempo límite llegó a armarse.
- En la primera, el historial se lee cuando el registrador ya tiene el estado vigente del outbox, como en `5fd7e18`. Antes se leía justo después de `waitUntilIdle`, la misma carrera que afectó a la prueba de la línea 977.

**Lo que sigue dependiendo del reloj real.**
- La gracia de 50 ms solo puede retrasarse: el siguiente evento se espera por condición, así que un retraso no cambia el orden.
- La gracia de 5 s de la primera prueba es la original. Solo afectaría si el planificador se detuviera más de 5 s entre dos eventos consecutivos de la propia prueba. No se amplía porque el criterio es no tocar los plazos.

**Cobertura del comportamiento temporal real, que se mantiene aparte.**
- Las 6 pruebas de la Observación 2 (`OverlapBeyondGraceTests`) siguen con el reloj real: límite 100 ms y gracia 300 ms.
- `lostConfirmation` y `relaunchWithPending` siguen con el reloj real.
- Las pruebas de integración contra el emulador siguen con tiempos reales: «Transacción viva más allá del margen…» (límite 1 s, gracia 20 s) y «Confirmación perdida y confirmación tardía tras el tiempo límite…».

### 21.2 I-3/I-11 · Consolidación

En el trabajo `base`, R3 se ejecuta 5 veces (`R3-1` … `R3-5`), cada una en su propio proceso, con 200 creaciones y el límite original de 5 s. Cada repetición exige su evidencia de cierre y exactamente 1 prueba ejecutada y 0 omitidas. R1, R1b, R2 y R4–R7 siguen siendo obligatorias, igual que las 10 + 10 suites de red y persistencia.

### 21.3 I-9 · Propuesta acotada de validación determinista (no implementada)

**Situación.** I-9 sigue bloqueante. Su única aparición (48833534518, i6-15) tenía el servidor correcto: los 20 mensajes, en orden y sin repetidos. Pero `storeCalls` no era exactamente la lista esperada, y entonces no se registraba su contenido. Desde §19.3 está instrumentada (`I9TaggedRepository`) y no ha vuelto a aparecer: 20/20/20 en todas las ejecuciones posteriores.

**Hipótesis compatible, sin demostrar.** `relaunchWithPending` usa el límite de 5 s y la gracia de 2 s con el reloj real. Si el planificador se detuviera más de 5 s durante un `store`, el motor lanzaría otro intento con el mismo MessageID. El servidor respondería `alreadyStored` y `storeCalls` tendría un elemento de más, con el servidor intacto. Es la misma familia de dependencia del reloj que en I-6.

**Propuesta.** Tres pruebas nuevas en `QSymInfrastructureTests`, sin emulador, con `FileOutboxStore` real, `ManualAttemptTimer` y compuertas. Se mantiene `relaunchWithPending` sin cambios como cobertura con el reloj real.

| Escenario | Qué fija | Qué comprueba |
|---|---|---|
| D1 · Relanzamiento con 20 pendientes y ningún tiempo límite vencido | El límite nunca vence (`fire` no se llama) | `storeCalls == ids` exactamente; servidor `== ids` en orden; cuerpos idénticos; los 20 en `sent`; ninguno sale de `sent` |
| D2 · Relanzamiento con un `store` vivo del motor anterior | El 1.º envío del motor «antes» queda retenido por una compuerta; se detiene ese motor; el motor «después» envía; luego se abre la compuerta | Orden del servidor `== ids`; un documento por MessageID; el resultado tardío del motor detenido no cambia el estado del nuevo; clasificación: intento adicional (por diseño), sin documento duplicado ni transición incorrecta |
| D3 · Tiempo límite vencido durante el envío tras el relanzamiento | Se dispara `fire` en el 1.º intento del motor «después» | El reintento con el mismo MessageID devuelve `alreadyStored`; servidor `== ids`; `storeCalls` tiene exactamente un elemento de más, el del MessageID afectado; orden y entrega intactos |

Cada escenario se ejecuta una vez por ejecución de la suite normal, sin batería. Su resultado demostraría si un elemento de más en `storeCalls` puede afectar al orden, a la integridad, a la entrega o a la deduplicación. No demostraría retrospectivamente la causa de 48833534518. Requiere autorización; no se ha implementado.

### 21.4 Ejecución

Una sola ejecución completa, autorizada, sobre el commit con estos cambios. Trabajos:
- `ios` (`QSYM_REQUIRE_NO_SKIPS=1`);
- `windows`;
- `base`, con R3 × 5;
- `i8lista`, con su control;
- `i6`: `QSymInfrastructureTests` completo, 30 veces, para evaluar la corrección de §21.1 y la de `5fd7e18`.

`i6cmp` deja de ejecutarse: su hipótesis quedó descartada como causa única en §20.5.

**Controles.** En `i8lista`, las ejecuciones de la variante anterior se registran como `rc_control` y su veredicto es aparte: «bloqueo reproducido (esperado)» o «NO reproducido». No cuentan como fallo del trabajo ni como aceptación. Si la variante anterior no se bloquea en ninguna repetición, el trabajo falla (`rc=94`), porque la prueba no habría demostrado que discrimina. Un fallo de la variante corregida, o una ejecución incompleta, colgada u omitida, cuenta siempre como fallo.

Los resultados están en §21.5.

### 21.5 Resultados de la ejecución 48925307667 (`700c83d`)

**Conclusión: fallo.** Fallan `ios` (una prueba de interfaz) e `i6` (1 de 30). `base`, `i8lista` y `windows` terminan en verde. No se relanza.

| Trabajo | Resultado |
|---|---|
| `windows` | Éxito |
| `ios` | **Fallo.** 0 omitidas. Unitarias 108/108 (incluidas las 3 originales de I-6 convertidas y las 7 deterministas). Integración 65/65. Interfaz: falla `test00_DiagnosticsScreen` (I-13, abajo); las otras 7 pasan |
| `i6` | **Fallo.** 29/30 repeticiones con 108/108. En i6-3, 1 incidencia en `foreignNeverSent` (I-10, abajo) |
| `base` | Éxito. Verificador conforme (R3/R4 compiladas). R1–R7 en verde, R3 × 5 en verde, R4 en verde, red 10/10 y persistencia 10/10 |
| `i8lista` | Éxito. Corregida 3/3; control: bloqueo reproducido en 2 de 3 |

**I-6: validación de la corrección de §21.1 y de `5fd7e18`.** En las 31 ejecuciones de `QSymInfrastructureTests` de esta ejecución (1 en `ios`, 30 en `i6`), las 3 pruebas convertidas y las 7 deterministas pasan siempre. Ninguna incidencia en `SyncEngineTests` salvo la de I-10. Clasificaciones: ningún documento duplicado y ninguna salida de `sent` en ninguna. «Intento adicional=sí» aparece solo en los escenarios que lo construyen por diseño (tiempo límite vencido con recibo tardío). Excesos del planificador observados con carga alta (loadavg de 1 min hasta 305). Con esto se cumple la condición de §2.1 del plan para una causa en la infraestructura de pruebas: corrección aplicada, deterministas y originales en verde en la misma ejecución. **La explicación de la llamada de más histórica sigue sin demostrarse retrospectivamente.** El cierre de I-6 corresponde a LF’AZ.

**I-3/I-11: R3 × 5 (200 creaciones, límite original de 5 s).**

| Rep. | Errores | Creación p50 / p95 / máx (ms) | Espera del planificador p95 (ms) | Vivos al cerrar | loadavg 1 min antes |
|---|---|---|---|---|---|
| R3-1 | 0 | 3386 / 3736 / 3777 | 3727 | 0 | 375,5 |
| R3-2 | 0 | 1607 / 1675 / 1838 | 1667 | 0 | 332,5 |
| R3-3 | 0 | 114 / 122 / 125 | 118 | 0 | 238,9 |
| R3-4 | 0 | 298 / 307 / 311 | 304 | 0 | 168,3 |
| R3-5 | 0 | 264 / 269 / 272 | 266 | 0 | 180,0 |

Las cinco cumplen. La señal `.ready` llega en ≤ 13 ms; casi todo el tiempo de creación es espera del planificador. En R3-1 el máximo (3777 ms) queda a 1,2 s del límite, con la carga más alta del trabajo. Resto: R1 rechazada a los 5033 ms con la compuerta retenida (esperado); R1b creada a los 1554 ms; R2 cerrada en 52 ms; R4 100 ciclos, 0 fallos, reapertura máx 199 ms, 0 vivos; R5 1 MiB idéntico; R6 0 vivos; R7 una resolución por ronda. Red 10/10 y persistencia 10/10 sin incidencias.

**Patrón de I-8 (`i8lista`).** Corregida 3/3: 120 ciclos cada una, B = 201/201, A = 1, cancelación p95 0,41–0,59 ms (máx 13,4 ms), liberación completa. Control (variante anterior): bloqueada en anterior-2 (ciclo 101) y anterior-3 (ciclo 0), rc_control 65; **no se bloqueó en anterior-1** (120 ciclos completos). Veredicto del control: «bloqueo reproducido en 2 de 3», suficiente para demostrar que la prueba discrimina. El control no se cuenta como aceptación ni como fallo.

**I-10 (2.ª aparición).** i6-3, `foreignNeverSent` (`SyncEngineTests.swift:351`): tras la pausa fija de 200 ms, `storeCalls` vacío; se esperaba el mensaje propio. Misma firma que en 48833534518. `ignoredForeign >= 1` sí se cumplió y `storeCalls` no contenía el mensaje ajeno: la propiedad de aislamiento se mantuvo. La prueba termina antes de que se pueda ver si el mensaje propio llegó a enviarse, así que no hay evidencia de entrega ni de pérdida. loadavg de 1 min antes, 145,7. Sin causa atribuida.

**I-13 (nueva).** `ios`, `test00_DiagnosticsScreen` (`QSymUITests.swift:125`): tras relanzar la app, «Failed to get matching snapshots: Timed out while evaluating UI query» esperando `diagSessionID`. La consulta se reintentó a los 73,9 s y el elemento existía. Las comprobaciones siguientes de la misma prueba pasaron: «Restaurada del llavero» y la misma huella tras relanzar. El ejecutor de pruebas de interfaz se reinició después y las otras 7 pasaron. Es la misma prueba que I-4 e I-12, con otro síntoma (consulta de accesibilidad, no captura de pantalla); no se le atribuye la misma causa.

**Regla de §2.2 del plan.** I-10 tiene su misma firma. I-13 es de la familia de I-4/I-5/I-12, pero con una firma distinta. Por eso la excepción de un relanzamiento no queda clara para esta ejecución y, además, LF’AZ indicó no relanzar automáticamente. No se relanza.

## 22. Consolidación final de la recuperación funcional

### 22.1 Decisiones de LF’AZ

- **I-6:** se acepta la corrección de las pruebas y se da por satisfecha su condición de desbloqueo de Q4. Se conserva la incertidumbre histórica sobre la llamada de más y la vigilancia en las etapas siguientes.
- **I-9:** se autoriza implementar D1–D3 (§21.3), sin modificar el motor ni eliminar `relaunchWithPending`.
- **I-10:** se autoriza sustituir la pausa fija de 200 ms por sincronización mediante eventos, conservando las comprobaciones de aislamiento y verificando el envío del mensaje propio.
- **I-13:** se incorpora a §2.2 del plan como incidencia bajo aceptación controlada, con firma, evidencia, límites y condiciones de detención propios. No se declara resuelta ni se atribuye exclusivamente al entorno.
- **I-3/I-11, I-8 y lista de conversaciones:** se conserva la validación experimental alcanzada.
- Una única ejecución completa; no se repiten las baterías que ya cumplieron su objetivo.

### 22.2 Cambios (commits separados; producción sin cambios)

| Commit | Cambio |
|---|---|
| `57f4b32` | I-10: `foreignNeverSent` espera a que el mensaje propio llegue a `sent`. Se conservan `storeCalls == [propio]` e `ignoredForeign >= 1`, y se añaden: el ajeno sigue pendiente y el servidor solo tiene el propio |
| `4bc771b` | I-9: suite `RelaunchDeterministicTests` con D1–D3, sobre `FileOutboxStore` real, `ManualAttemptTimer` y compuertas. Cada una comprueba `storeCalls` exacto, el servidor en orden, los cuerpos idénticos, el estado en el outbox y en disco (leído por un outbox nuevo) y que ningún mensaje sale de `sent`. D2: el resultado tardío del motor detenido se deduplica (`alreadyStored`) y no cambia el estado del nuevo. D3: exactamente una llamada de más, la del MessageID afectado, con `alreadyStored` |
| `8404808` | CI: entrada `investigacion` (por defecto `false`). Las baterías `base`, `i8lista` e `i6` solo se ejecutan si se piden. `ios` (con `QSYM_REQUIRE_NO_SKIPS=1`) y `windows` sin cambios. Recuentos de `QSymInfrastructureTests` en `i3-runs.sh`: 111 |

Total de `QSymInfrastructureTests`: 108 + 3 = 111.

### 22.3 Ejecución

Una ejecución completa con `ios` y `windows`, los trabajos obligatorios de la CI. Las baterías de investigación no se repiten: cumplieron su objetivo en 48925307667 (§21.5) y estos cambios solo afectan a pruebas unitarias, que se ejecutan en `ios`. Las suites de R3/R4 y las de carga no cambian.

### 22.4 Resultados de la ejecución 48978814569 (`d8fe7f1`)

**Conclusión: éxito**, en el primer intento y sin relanzar. Los dos trabajos obligatorios terminan en verde; el de investigación se omite por diseño (§22.3).

| Trabajo | Resultado |
|---|---|
| `windows` | Éxito |
| `ios` | **Éxito.** `QSYM_REQUIRE_NO_SKIPS=1`, 0 omitidas. Unitarias 12 + 30 + 37 + **111** + 6 + 39; integración 65/65; interfaz 8/8 sin reinicios del ejecutor; guardrails, dependencias, SDK enlazados, distribución, configuración de release, procedimiento de despliegue, reglas de C0 y *smoke* en verde |

**I-9 (D1–D3), una ejecución cada una:**
- **D1:** 20 llamadas a `store`, 20 en el servidor, 20 temporizadores armados y ninguno vencido; `attempts` 20, `alreadyStored` 0.
- **D2:** 21 llamadas (la del motor detenido, por diseño), 20 en el servidor. El motor «después» tiene `attempts` 20, `alreadyStored` 0 y `timeouts` 0. El store tardío del motor detenido se deduplica y el estado del nuevo no cambia.
- **D3:** 21 llamadas (exactamente una de más, la del MessageID afectado), 20 en el servidor. `timeouts` 1, `alreadyStored` 1, `lateReceipts` 1.
- En las tres pasan las comprobaciones de orden, cuerpos, outbox, disco y transiciones.

**I-10:** `foreignNeverSent` pasa con la espera por eventos y las comprobaciones de aislamiento añadidas.

**I-6:** las 3 originales convertidas y las 7 deterministas pasan. Ninguna clasificación con documento duplicado ni salida de `sent`.

**I-13:** `test00_DiagnosticsScreen` pasa (54,5 s). Sin reaparición, lo que no la resuelve (§2.2 del plan).

Ninguna incidencia aceptada reaparece en esta ejecución. Su ausencia no las declara resueltas.

### 22.5 Cumplimiento de los criterios vigentes

| Criterio (plan §2.1, §2.2 y §4) | Estado |
|---|---|
| CI completa en verde en una misma ejecución, sin relanzar | Sí: 48978814569 |
| `QSYM_REQUIRE_NO_SKIPS=1` y controles existentes | Sí: 0 omitidas; ningún control cambiado |
| I-8 y patrón en la lista de conversaciones | E1 (aceptado); E2 llega con la integración |
| I-6 | Condición satisfecha (LF’AZ, §22.1) |
| I-9 | D1–D3 en verde: el elemento de más en `storeCalls` no afecta al orden, a la integridad, a la entrega ni a la deduplicación en los tres escenarios. Deja de ser bloqueante (LF’AZ), con registro y vigilancia |
| I-3/I-11 | Validación experimental conservada: R3 × 5, R4 y R1–R7 en 48925307667 (§21.5); los sockets BSD no cambian desde entonces |
| Producción | Solo los dos archivos autorizados (`FirestoreMessageRepository.swift`, `FirestoreConversationRepository.swift`) |

Con esto se presenta la propuesta definitiva de integración en el plan, §4.1. No se ha creado ninguna rama de integración.

## 23. I-14 · Ejecución experimental comparativa (autorizada por LF’AZ, opción A)

### 23.1 Pregunta y diseño

**Pregunta:** el fallo de `identitySwitchInSameInstance` en 48993494503 (C en `catchingUp` a los 3 s) ¿es una regresión de I-8, un defecto real de aislamiento o una dependencia temporal de la prueba?

**Rama:** `investigation/i14-identity-switch`, desde `4d406a6`. Commits: `c60c6da` (registro), `d3e9c91` y `4c5f5b8` (instrumentación, solo registro y vigilancia), `118f1cb` y `31d231c` (script y trabajo de CI). Producción sin cambios.

**Variantes:**
- **actual:** First Connection tal cual.
- **anterior:** control experimental. Solo en el equipo de la CI, `FirestoreMessageRepository.swift` de `6a48ab4` (retirada síncrona en `onTermination`; 14 líneas de diferencia, exactamente la corrección de I-8), más la definición de `LiveListenerLifecycle` sin usar. Restaurado e idéntico al del commit.

**Repeticiones:** 10 + 10, alternadas, cada una en su proceso, con las 63 pruebas de integración salvo las dos de regresión de I-8. Plazos y comprobaciones originales; límite por repetición de 1200 s; sin reintentos.

**Criterios fijados antes de ejecutar:**
- defecto de aislamiento: cualquier violación en cualquier variante;
- regresión de I-8: el fallo a los 3 s solo o claramente más con la actual, y la denegación más lenta en ella;
- dependencia temporal: tiempos comparables en las dos variantes;
- si no se reproduce: evidencia y límites, sin baterías adicionales.

### 23.2 Resultados de la ejecución 48999163717 (`31d231c`)

- Compilaciones: actual 205 s; anterior 190 s. Variante anterior preparada y archivo restaurado idéntico.
- 20/20 repeticiones completas, 63 pruebas y 0 omitidas en cada una (registro y `.xcresult`); ninguna colgada.
- Carga: loadavg de 1 min antes de cada repetición entre 77 y 408 (3 núcleos); 29 antes de la primera.
- El trabajo terminó **en fallo** por I-15 (§23.4), en `actual-6`.

| Repetición | Actual: inicio de C → denegado (ms) | Anterior: inicio de C → denegado (ms) |
|---|---|---|
| 1 | 218 | 38 |
| 2 | 47 | 30 |
| 3 | 46 | 30 |
| 4 | 30 | 280 |
| 5 | 41 | 33 |
| 6 | 360 | 80 |
| 7 | 15 | 46 |
| 8 | 16 | 8 |
| 9 | 100 | 66 |
| 10 | 124 | 40 |
| **Mediana · máximo** | **~46 · 360** | **~39 · 280** |

(Medido desde el evento «inicio del sincronizador de C» hasta el primer `.offline(.notAllowed)`. En 3 repeticiones de la variante anterior el flujo de estados, que guarda solo el último, no llegó a mostrar `catchingUp`; el evento de inicio lo cubre.)

| Indicador | Actual | Anterior |
|---|---|---|
| Fallos del cambio de identidad | 0/10 | 0/10 |
| Estado a los 3 s | `notAllowed` en 10/10 | `notAllowed` en 10/10 |
| Escucha del SDK para C | terminó en `notAllowed` en 10/10 | terminó en `notAllowed` en 10/10 |
| Violaciones de aislamiento (vigilancia cada 200 ms durante todo el proceso) | 0 | 0 |
| Archivos de A–B en la carpeta de C | 0 | 0 |
| «Backend didn't respond within 10 seconds» | 5/10 | 4/10 |

### 23.3 Clasificación de I-14 (con los criterios de §23.1)

- **No reproducida:** 0/20.
- **Aislamiento: evidencia favorable.** 0 violaciones en 20 repeticiones con vigilancia continua, y en la ejecución fallida (48993494503) también se mantuvo.
- **Regresión de I-8: no respaldada.** Tiempos comparables en las dos variantes, todos muy por debajo de 3 s. Con 10 + 10 no se puede descartar un efecto pequeño.
- **Hipótesis principal: dependencia temporal de la prueba.**
  - La prueba lee el estado tras una espera fija de 3 s.
  - El corte de conexión del SDK con el emulador («Backend didn't respond within 10 seconds») aparece en 9 de las 20 repeticiones, sin consecuencias en ellas. En 48993494503 apareció 1,7 s después de la lectura, así que coincidió con la primera consulta de C.
  - Es una hipótesis, no una causa demostrada. **No se atribuye definitivamente al entorno.**
- **I-14 no se declara resuelta.** Se propone la corrección de la prueba de §23.5.

### 23.4 I-15 · Fallos de conexión en la repetición `actual-6`

En los primeros ~14 s de la repetición (17:41:22–17:41:35 UTC; loadavg 172), 6 pruebas de 5 suites fallaron con errores de conexión:

| Prueba | Línea | Error |
|---|---|---|
| «Se distinguen servidor caído, tiempo agotado y permisos denegados» | `NetworkInterruptionTests.swift:39` | Se esperaba `IdentityError.timedOut`; llegó `.temporarilyUnavailable` |
| «Persistencia: una instancia nueva del repositorio restaura la misma identidad» | `IdentityIntegrationTests.swift:55` | `.temporarilyUnavailable` (a los 0,96 s) |
| «Asociación privada: nadie más puede leerla ni escribirla» | `IdentityRulesTests.swift:80` | Firestore código 14, «the client is offline» |
| «50 mensajes creados sin conexión…» | `PersistenceIntegrationTests.swift:97` | `.offline` |
| «Listeners concurrentes sin red…» | `SecurityIsolationIntegrationTests.swift:33` | `.outcomeUnknown` |
| «Comunicación bidireccional entre dos clientes independientes, byte a byte» | `MessagingIntegrationTests.swift:82` | Una de las dos confirmaciones no fue `.stored` |

- **Sin causa atribuida.** Las firmas se parecen a I-3/I-5 (`.temporarilyUnavailable`) y a I-1/I-7 (`.outcomeUnknown`); no se les atribuye una causa común.
- **No se atribuye a I-8:** se dio una sola vez, con la variante actual (0/10 con la anterior). Pero falló también una prueba sin escuchas en vivo (`restoresSession`, a los 0,96 s).
- **Impacto, revisado con la evidencia existente (sin baterías nuevas):**
  - **Integridad y entrega:** en `MessagingIntegrationTests:82`, los dos mensajes llegaron byte a byte en ambos sentidos, con la misma hora del servidor, y el servidor tenía exactamente 2 documentos. No hubo pérdida ni duplicado. Solo el resultado de una confirmación no fue `.stored`; el registro no dice cuál fue.
  - **Aislamiento:** ninguna violación observada en esa repetición; la prueba del cambio de identidad pasó.
  - **Límite:** las pruebas de aislamiento con escuchas concurrentes, de persistencia de 50 mensajes y de asociación privada fallaron antes de llegar a sus comprobaciones. En esa repetición **no aportan evidencia**, ni a favor ni en contra.
- **Estado:** registrada y vigilada; no se declara resuelta. Una aparición en la CI obligatoria bloquea, porque afecta a pruebas de aislamiento y persistencia (§2.2 no le es aplicable).

### 23.5 Corrección de la prueba de I-14 [autorizada por LF’AZ]

- **El umbral de 3 s no es un requisito funcional.** La especificación (SPEC-001-C §418) exige que tras un cambio de identidad no se vea ni se envíe nada de la otra, sin plazo. Además, en la 0.2.0 no se puede cambiar de identidad sin perder la sesión (§535).
- **Qué se conserva:** las comprobaciones de aislamiento de los primeros 3 s.
- **Qué cambia:** el estado `.offline(.notAllowed)` se espera por evento, con un máximo de 30 s, y se registra si superó los 3 s originales.
- **Dónde:** se integra en First Connection por su propia rama y PR.

### 23.6 Cambio del criterio temporal de la prueba (commit `6b3fcb8`)

Cambio expreso de un criterio existente, **autorizado por LF’AZ**. Prueba: `SecurityIsolationIntegrationTests.identitySwitchInSameInstance`.

**El umbral de 3 s no es un requisito funcional:**
- SPEC-001-C §418 exige que tras un cambio de identidad no se vea ni se envíe nada de la otra, sin plazo.
- En la 0.2.0 no se puede cambiar de identidad sin perder la sesión (§535).
- Los 3 s eran solo la espera de la prueba.

| Aspecto | Antes | Ahora |
|---|---|---|
| Comprobaciones de aislamiento de los primeros 3 s (caché propia de C vacía, 0 emisiones de la caché del SDK) | A los 3 s | **Sin cambios**, a los 3 s |
| Denegación del servidor al sincronizador de C | Leída una vez tras una espera fija de 3 s | Esperada **por evento** (flujo de estados) hasta **30 s** desde el inicio de C; se exige `.offline(.notAllowed)` |
| Otras formas de denegación explícita | Lectura directa de C → `notAllowed` | Igual, y además: la escucha del SDK para C debe terminar con `notAllowed` (en el mismo plazo) |
| Vigilancia del aislamiento | Solo los momentos de comprobación | **Desde antes de arrancar C hasta el final de la prueba**: por evento, emisiones del sincronizador de C, emisiones de la caché del SDK y paso a `.live` (fallan en el acto); por muestreo (200 ms), cachés propias de C y B y archivos de C |
| Cachés de cada identidad | B intacta; C vacía y sin archivos de A–B | Igual, comprobado también al final de la vigilancia |
| Registro | Estado a los 3 s | `EVIDENCIA I-14 denegación`: latencia real y si supera el umbral original de 3 s. `EVIDENCIA I-14 aislamiento`: número de violaciones |

- **Garantías que no se reducen:** cualquier violación de aislamiento falla en el acto; las comprobaciones de los primeros 3 s se conservan; la denegación explícita sigue siendo obligatoria.
- **Lo único que cambia:** el plazo de la denegación, de 3 s a 30 s, con la espera por evento.
- **Producción sin cambios.**
