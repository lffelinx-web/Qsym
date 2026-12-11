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
