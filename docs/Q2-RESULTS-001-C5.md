# Q2 · Resultados — C5 de 001-C (First Connection)

> **Autorización:** solo Q2, «Publicación controlada de las reglas candidatas 001-C», tras aprobarse
> formalmente Q1 ([resultados](Q1-RESULTS-001-C5.md)) con la CI 48372319812.
> **Ejecución:** manual, por LF’AZ, en la consola de Firebase desde Safari en un iPhone, el 2026-12-09,
> con el [procedimiento de Q2](Q2-PROCEDURE-001-C5.md) y su anexo para iPhone (§10).
> **Supervisión y contraste:** Claude, a partir del registro y las capturas de LF’AZ. Las capturas no
> se publican porque contienen datos de la cuenta; aquí solo constan los valores.
> **Estado:** Q2 completado. Q3 y los pasos siguientes **no se han ejecutado** y esperan autorización
> expresa ([procedimiento de Q3](Q3-PROCEDURE-001-C5.md)).

## 0. Resumen

| Comprobación | Resultado |
| --- | --- |
| Calibración: identidad desde GitHub y desde la consola (reglas desplegadas) | ✅ `700d4aa1…f20ffb5d` en ambos (identidad sin salto final) |
| Candidata desde la fuente, antes de pegar | ✅ `9e6e4ac5…8284c6d2` (candidata sin salto final) |
| Contenido pegado en el editor, antes de publicar | ✅ huella de la candidata; 194 líneas |
| Contenido publicado, tras recargar | ✅ huella de la candidata aprobada |
| Avisos o errores del editor | Ninguno en las capturas disponibles |
| Archivos de reversión en el iPhone | ✅ identidad `e5bd7ff5…9df7c35d` y denegación total `61a677f4…e00dbff5` (huellas exactas) |
| Reversión real | No fue necesaria |
| Índice compuesto `CICAgOjXh4EK` | ✅ sigue **Habilitado**; exención de `messages.body` confirmada antes de publicar |
| Consumo | Sin variación apreciable (§4) |
| Plan de Firebase | Spark, sin facturación |

**Reglas desplegadas desde Q2:** la candidata 001-C, `firebase/drafts/001-c/firestore.rules`
(`8a4c51d99d6b88eff129d5619a2ea2a18d5b6b2d5caec7a56b72a4501bbbe31f`, 194 líneas), publicada a las
**22:21 UTC** (16:21 en México). Sustituye a las de identidad publicadas el 2026-12-07 a las 23:08 UTC.

## 1. Integridad: método en el iPhone

LF’AZ construyó dos atajos nativos en la app Atajos:

- **QSym SHA-256:** huella SHA-256 del texto del portapapeles (§10.2 del procedimiento).
- **QSym Recovery:** recupera un archivo de reversión guardado en el iPhone, lo pasa al portapapeles
  y calcula su huella, para tener Q-R listo sin depender de la red.

### 1.1 Huellas obtenidas y contraste

| Contenido | Huella obtenida | Variante aceptada (§10.3) | Contraste |
| --- | --- | --- | --- |
| Identidad, desde GitHub y desde la consola | `700d4aa11ffc4d010bfd270c65b2ef25721bfd698a29d0bca9084091f20ffb5d` | identidad sin salto final | ✅ |
| Candidata 001-C | `9e6e4ac5faab5bec64d7d408e26a561d2527b79bfec969e8dedaea438284c6d2` | candidata sin salto final | ✅ |
| Denegación total | `8e61ea81b0622ae8e8c9088c7c94de76cc8df568fe530d303e2d3c2719c32e3a` | denegación total sin salto final | ✅ |
| `QSym-identity.txt` (QSym Recovery y portapapeles) | `e5bd7ff55c3d2a28bc0873118b16a32ac5bdd433bda44dc5f4a1e6d79df7c35d` | identidad exacta | ✅ |
| `QSym-deny-all.txt` (QSym Recovery y portapapeles) | `61a677f499ec834831baa83231084490b63a58b64608ed103e24d711e00dbff5` | denegación total exacta | ✅ |

Las cinco coinciden con las huellas calculadas por Claude en el PC a partir del commit `971e7e7`.

### 1.2 Lectura

- **La calibración demuestra la cadena de lectura del iPhone.** La consola devolvió el texto completo
  de las reglas desplegadas con la huella de identidad. Por eso la misma lectura, después de
  publicar, prueba que el servidor tiene exactamente la candidata, y no solo una parte visible.
- **El salto de línea final se pierde al copiar.** Ocurrió igual con los tres archivos, en GitHub y en
  la consola. Es la única diferencia admitida (§10.3) y no tiene efecto en la evaluación de las reglas.
  Cualquier otro cambio de un carácter daría otra huella.
- **Las letras acentuadas de los comentarios** pasaron intactas por las dos cadenas: si no, ninguna
  huella habría coincidido.

### 1.3 Incidencia resuelta: los archivos `.rules` en Atajos

Atajos trataba los archivos con extensión `.rules` como un tipo desconocido y la huella resultante no
era la del contenido (aparentemente, la del nombre). Se resolvió con copias `.txt` de contenido
idéntico, guardadas en *En mi iPhone/QSym-Q2*. Sus huellas exactas (§1.1) prueban que el contenido es
el de los archivos originales. **Para futuras operaciones desde el iPhone se usan siempre las copias
`.txt`.**

## 2. Cronología

Hora de México (UTC−6) y UTC, 2026-12-09.

| México | UTC | Hecho |
| --- | --- | --- |
| 16:14 | 22:14 | Verificación de la fuente candidata (huella) |
| 16:18 | 22:18 | Candidata pegada en el editor; la numeración llega a 194 |
| 16:19 | 22:19 | Huella del contenido pegado verificada, antes de publicar |
| **16:21** | **22:21** | **Publicación registrada en Firebase** |
| 16:23 | 22:23 | Evidencia de la entrada nueva del historial |
| 16:24 | 22:24 | Huella posterior, tras recargar: coincide con la candidata aprobada |
| 16:25–16:26 | 22:25–22:26 | Registro posterior de consumo |

La calibración (identidad desde GitHub y desde la consola) y la preparación de los archivos de
reversión se hicieron antes de las 16:14.

## 3. Reversión preparada

- Archivos en el iPhone (*En mi iPhone/QSym-Q2*), originales y copias `.txt`, verificados con
  **QSym Recovery** (huellas exactas en §1.1).
- Enlaces fijados al commit `971e7e7` como respaldo (§10.4 del procedimiento).
- No hizo falta usarlos. Siguen disponibles para Q3 y para cualquier Q-R posterior.

## 4. Consumo

Ventanas de las últimas 24 horas de *Firebase → Uso*. Un guion indica que no se ve ningún valor numérico.

| Métrica | Antes | Después |
| --- | --- | --- |
| Lecturas | 70 | 70 |
| Escrituras | — | — |
| Eliminaciones | — | — |
| Listeners máximos | 2 | 2 |
| Conexiones máximas | 1 | 1 |
| Autorizaciones | — | — |
| Rechazos | — | — |
| Errores | — | — |

Publicar reglas no consume operaciones de Firestore, y así se observa. Las 70 lecturas no se comparan
con las 52 de Q1, porque la ventana de 24 horas es móvil.

## 5. Estado tras Q2 y exposición hasta Q3

- **Reglas activas:** candidata 001-C. Las identidades y la app 0.1.0 (4) de los iPhone siguen igual,
  porque fuera del bloque 001-C la candidata es idéntica a las reglas de identidad.
- **Nuevo permiso:** una identidad con sesión puede abrir una conversación canónica con otra identidad
  existente y enviarle mensajes. Todo lo demás sigue denegado (ensayado en C4).
- **Exposición baja:** ninguna app instalada usa la mensajería. Recomendación del procedimiento §6:
  ejecutar Q3 pronto, o volver a las reglas de identidad si Q3 se va a retrasar varios días.
- **Sin verificación funcional todavía:** que la mensajería funciona contra el servidor real y que el
  índice compuesto responde sin `FAILED_PRECONDITION` es lo que comprueba **Q3**.

## 6. Incidencias intermitentes: requisito obligatorio antes de Q4

LF’AZ estableció, al aprobar Q1, que antes de Q4 deben investigarse los dos fallos intermitentes de la
CI. Quedan registrados así:

| # | CI · intento | Prueba | Síntoma | Resultado al relanzar |
| --- | --- | --- | --- | --- |
| I-1 | 48340860970 · 1 (Q0) | `SecurityIsolationIntegrationTests.identitySwitchInSameInstance` | El envío acabó en `outcomeUnknown` (límite de 20 s) en lugar de confirmarse | Verde en el intento 2 |
| I-2 | 48372319812 · 2 (Q1) | `PersistenceIntegrationTests.transactionAliveBeyondGrace` (C3) | Se esperaban 5 llamadas y 2 intentos abandonados; hubo 4 abandonados y un máximo de 4 transacciones vivas (esperado 2). Límite de 1 s por intento | Verde en el intento 4 (el 3 no tuvo equipo macOS) |
| I-1 (2.ª vez) | 48458496729 · 1 (corrección de detención inmediata) | `SecurityIsolationIntegrationTests.identitySwitchInSameInstance` | El mismo `outcomeUnknown` (fallo a los 12,7 s); commit sin cambios en la app | Verde en el intento 2 |
| I-5 (antes «I-3», 1.ª vez; reclasificada por la decisión H2) | 48466675076 · 1 (`3382c6e`, solo documentación) | 4 pruebas de integración de identidad y red (ver Q3-RESULTS §6) | `.timedOut` tras 63–67 s; sin conexión con el proxy TCP local de las pruebas (`127.0.0.1:<puerto efímero>`) | Verde en el intento 2 |
| I-3 (2.ª vez) | 48489344284 · 1 (`9fa96e6`, solo documentación) | `NetworkInterruptionTests.swift:28` | El alta inicial a través de `TCPToggleProxy` en modo `forward` falla con `.temporarilyUnavailable` tras 27 s | Verde en el intento 2 |
| I-3 (3.ª vez) | 48499985707 · 2 (`c1dfda2`, solo documentación) | `NetworkInterruptionTests.swift:28` | Igual que la 2.ª: puerto 0 en el proxy de pruebas, `.temporarilyUnavailable` a los 11 s. Causa raíz: [I3-INVESTIGATION](I3-INVESTIGATION-001-C5.md) | Sin relanzar: investigación autorizada |
| I-4 | 48499985707 · 1 (`c1dfda2`, solo documentación) | `QSymUITests.test00_DiagnosticsScreen` (`QSymUITests.swift:39`) | «Failed to get background assertion for target app … Timed out» a los 261 s; las otras 7 pruebas de interfaz pasaron | 8/8 en el intento 2 |
| I-2 (2.ª vez) | 48645862852 · 1, trabajo de investigación I-3 (`d206146`, rama aislada), repetición «persistencia-9» de 10 | `PersistenceIntegrationTests.transactionAliveBeyondGrace` (`:212`, `:224`, `:225`) | Misma firma que I-2: `bothAlive` falso, 4 intentos abandonados y máximo de 4 transacciones vivas (esperado 2); la prueba tardó 48,4 s (7–9 s en las otras 9). Indicadores del proxy normales. Sin causa atribuida | 9/10 repeticiones en verde; sin relanzar (no hay reintentos). En 48686660163, 10/10; no se declara resuelta por su ausencia |
| I-6 | 48645862852 · 1, trabajo `ios` (`d206146`, rama aislada) | 6 pruebas de `SyncEngineTests` (`Packages/QSymKit`, C3): líneas 189–192, 211/214, 228/232, 427/431, 515 y 530 | Esperas de `waitUntilIdle` y condiciones agotadas a los ~29 s; la ejecución de 94 pruebas tardó 44,9 s (1,5–6,7 s en las anteriores). Proceso de pruebas del paquete, antes de las de integración; no usan el proxy; la rama no modifica QSymKit. Sin causa atribuida | Sin relanzar todavía. No reapareció en 48686660163 (94/94); no se declara resuelta por su ausencia |
| I-7 | 48686660163 · 1, trabajo `ios` (`10f5c1a`, rama aislada) | `PersistenceIntegrationTests.cacheIsolation` (`PersistenceIntegrationTests.swift:297`) | `.outcomeUnknown` a los 58,7 s (01:24:12 UTC). Sus dos proxys se crearon con normalidad (`.ready` en 1 ms); la misma suite pasó 10/10 en las repeticiones aisladas. Síntoma igual al de I-1 (envío que termina en `outcomeUnknown`) en otra prueba: **referencia a I-1 por el síntoma, sin causa común atribuida** | Sin relanzar |
| I-6 (2.ª y 3.ª vez) | 48705845975 · 1, trabajo de investigación I-3 modo `i6` (`5a052cf`, rama aislada), repeticiones 3 y 10 de 20 | `SyncEngineTests`: «Recibo tardío…» (211, 213, 214) y «Un error tardío…» (228, 230, 232) en ambas; «Confirmación perdida…» (172, 173) solo en la 3 | Estados esperados que no llegan; cada prueba tarda entre 12 y 14 s (unos 2,5 s cuando pasa). Ejecución de 94 pruebas en 21,8 y 14,5 s (1,5–7,4 s en las otras 18). La carga no distingue los fallos. Sin proxy ni emulador. Sin causa atribuida (I3-COMPARATIVE §14.3) | Frecuencia observada 2/20; sin relanzar
| I-8 | 48705845975 · 1, trabajo de investigación I-3 modo `i2` (`5a052cf`, rama aislada), repetición 2 | `PersistenceIntegrationTests.accumulatedThreeHundred` | La prueba no termina: último punto con evidencia, la reapertura del proxy de B (línea 300) a las 03:50:19; a las 03:51:51, `GOAWAY too_many_pings` del emulador. El trabajo agotó su límite de 240 min a las 07:27. Sin causa atribuida (I3-COMPARATIVE §14.4) | Sin relanzar; solo 2 de las 30 repeticiones de I-2 completadas. Registro formal y análisis de GOAWAY e instancia residual: I3-COMPARATIVE §17.2
| I-8 (2.ª vez) | 48833534518 · 1, trabajo de investigación I-3 modo `base` (`d2d302b`, rama aislada), repetición «persistencia-5» | `PersistenceIntegrationTests.accumulatedThreeHundred` | Colgada (límite de 1800 s). Las pilas tomadas antes de terminarla muestran un ciclo de bloqueo entre `running.cancel()` → `onTermination` → `QueryListenerRegistration::Remove()` (código de producción, `FirestoreMessageRepository.live(in:after:)`) y el callback de Firestore en el hilo principal → `continuation.yield`. Que el hilo principal tenga el mutex de Firestore se infiere, no se ve. Sin GOAWAY (I3-COMPARATIVE §18.4) | 1 de 50 ejecuciones en la fase 4; sin cambios en el código de producción (no autorizados)
| I-3 (reaparición tras la opción A) | 48833534518 · 2, trabajo `ios` (`d2d302b`, rama aislada) | `TCPToggleProxyTests` R2 (`TCPToggleProxyTests.swift:67`) | «el proxy no llegó a .ready (timeout, 5056 ms)»; 289 pruebas, 0 omitidas (I3-COMPARATIVE §18.9) | Sin relanzar
| I-9 | 48833534518 · 1, trabajo de investigación I-3 modo `i6` (`d2d302b`, rama aislada), repetición 15 de 30 | `SyncEngineTests.relaunchWithPending` (`:179`) | El servidor tenía exactamente los 20 mensajes y en orden, pero `repo.storeCalls == ids` fue falso; no se registra el contenido de `storeCalls`. Sin causa atribuida (I3-COMPARATIVE §18.6) | Sin relanzar
| I-10 | 48833534518 · 1, trabajo de investigación I-3 modo `i17b` (`d2d302b`, rama aislada), repetición 4 de 10 | `SyncEngineTests.foreignNeverSent` (`:288`) | Tras una pausa fija de 200 ms, `storeCalls` vacío (se esperaba el mensaje propio). Sin causa atribuida (I3-COMPARATIVE §18.8) | Sin relanzar
| I-11 | 48833534518 · 1, trabajo de investigación I-3 modo `i17b` (`d2d302b`, rama aislada), repetición 2 de 10 | `TCPToggleProxyTests` R2 (`:67`) | «eco no listo en 5 s»: el servidor de eco de las pruebas (`NWListener`) no llegó a `.ready`. Síntoma parecido a I-3, sin atribuirle la misma causa (I3-COMPARATIVE §18.8) | Sin relanzar
| I-6 (nueva aparición) | 48893519272 · 1, trabajo `ios` (`ff6bba6`, rama aislada) | 7 pruebas de `SyncEngineTests` (suites C3 y Observación 2): líneas 228/231, 258/262, 284/287/289, 538/542, 556, 583 y 604 | Esperas de unos 15 s agotadas; 101 pruebas, 12 incidencias, en 16,9 s; excesos del planificador de hasta 2075 ms. En la línea 231, una llamada a `store` de más con el mismo MessageID (3 en lugar de 2). Sin causa atribuida (I3-COMPARATIVE §19.6) | Sin relanzar ni batería nueva (instrucción de LF’AZ). En `compcheck` de la misma ejecución, 101/101
| I-12 | 48893519272 · 1, trabajo `ios` (`ff6bba6`, rama aislada) | `QSymUITests.test00_DiagnosticsScreen` (`QSymUITests.swift:46`, captura de pantalla) | «Failed to get screenshot: Timed out while requesting screenshot»; la pantalla ya mostraba los elementos esperados. Es la misma prueba que I-4, con otro síntoma; no se le atribuye la misma causa (I3-COMPARATIVE §19.6) | Sin relanzar
| I-6 (otra aparición) | 48909019198 · 1, trabajo de investigación I-3 modo `compcheck` (`0af43ae`, rama aislada), `unitarias` | 3 pruebas de `SyncEngineTests` (C3): líneas 230, 261 y 284–289 | `overlapWaits` = 0 (se esperaba ≥ 1); historial `pending → sent` sin el `failed` intermedio; error tardío no descartado (queda `failed`). Firma distinta de la de 48893519272; loadavg de 1 min antes, 12,3; excesos del planificador de hasta 761 ms. Sin causa atribuida (I3-COMPARATIVE §19.7) | Sin relanzar ni batería nueva
| I-6 (con instrumentación) | 48914617646 · 1, trabajos `ios` e `i6cmp` (`50dca3b`, rama aislada) | `SyncEngineTests`: 3 originales (231, 263, 287–292) y 1 determinista (977) | Originales: el temporizador de 100 ms vence con unos 650 ms de exceso del planificador y el escenario no se construye; sin intento adicional fuera de diseño, sin duplicado, nunca sale de `sent`. Determinista: carrera de la propia prueba al leer el historial, corregida en `5fd7e18`. `i6cmp`: 3/12 con la variante bloqueante, 0/12 con la actual; `ios` falló con la actual (I3-COMPARATIVE §20.5) | Sin relanzar. Propuesta de corrección de las pruebas pendiente de autorización
| I-10 (2.ª aparición) | 48925307667 · 1, trabajo de investigación I-3 modo `i6` (`700c83d`, rama aislada), repetición 3 de 30 | `SyncEngineTests.foreignNeverSent` (`:351`) | Misma firma: tras la pausa fija de 200 ms, `storeCalls` vacío. `ignoredForeign >= 1` se cumplió y el mensaje ajeno no se envió (aislamiento mantenido); no hay evidencia de entrega ni de pérdida del propio. loadavg 145,7. Sin causa atribuida (I3-COMPARATIVE §21.5) | Sin relanzar
| I-13 | 48925307667 · 1, trabajo `ios` (`700c83d`, rama aislada) | `QSymUITests.test00_DiagnosticsScreen` (`QSymUITests.swift:125`, tras relanzar) | «Failed to get matching snapshots: Timed out while evaluating UI query» esperando `diagSessionID`. El elemento existía al reintentar la consulta y las comprobaciones siguientes pasaron (misma sesión y huella). Misma prueba que I-4 e I-12, con otro síntoma; no se le atribuye la misma causa (I3-COMPARATIVE §21.5) | Sin relanzar
| I-14 | 48993494503 · 1, trabajo `ios` (`4d406a6`, First Connection tras la fusión de la PR #4) | `SecurityIsolationIntegrationTests.identitySwitchInSameInstance` (`:140`) | Tras la espera fija de 3 s, el sincronizador de C seguía en `catchingUp` (se esperaba `.offline(.notAllowed)`): su primera consulta al servidor no había respondido. **El aislamiento se mantuvo**: caché propia de C vacía, 0 emisiones de la caché del SDK a C, la lectura directa de C recibió `notAllowed` en 348 ms, caché de B intacta (3) y ningún archivo de A–B en la carpeta de C. Firestore registró «Backend didn't respond within 10 seconds» a las 16:08:16,97 UTC; planificador máx. 11 ms. Misma prueba que I-1, **firma distinta**. En la PR (48983421646) y en las ejecuciones anteriores con traza, el estado ya era `notAllowed` a los 3 s. Integración 64/65; unitarias, interfaz (8/8), R3/R4 y Windows en verde. Sin causa atribuida: no se descarta una regresión de I-8 (retirada asíncrona del listener), un defecto de aislamiento ni una dependencia temporal de la prueba | Sin relanzar. Investigación acotada autorizada por LF’AZ (opción A)
| I-14 (ejecución comparativa) | 48999163717 · 1, trabajo de investigación `i14` (`31d231c`, rama aislada), 10 + 10 repeticiones (actual frente a retirada síncrona de control) | `SecurityIsolationIntegrationTests.identitySwitchInSameInstance` | **No reproducida:** 0/10 y 0/10; denegación desde el inicio de C con mediana ~46 ms y máximo 360 ms (actual), y mediana ~39 ms y máximo 280 ms (anterior); 0 violaciones de aislamiento con vigilancia continua; «Backend didn't respond within 10 seconds» en 9/20 repeticiones sin consecuencias. Hipótesis principal: dependencia temporal de la prueba (espera fija de 3 s), no demostrada (I3-COMPARATIVE §23.3) | No se declara resuelta. Corrección de la prueba autorizada (§23.5)
| I-15 | 48999163717 · 1, trabajo de investigación `i14` (`31d231c`, rama aislada), repetición `actual-6` de 20 | 6 pruebas de 5 suites: `NetworkInterruptionTests:39`, `IdentityIntegrationTests:55`, `IdentityRulesTests:80`, `PersistenceIntegrationTests:97`, `SecurityIsolationIntegrationTests:33` y `MessagingIntegrationTests:82` | Errores de conexión en los primeros ~14 s de la repetición: `.temporarilyUnavailable` (donde se esperaba `.timedOut` en `:39`), «client is offline», `.offline`, `.outcomeUnknown` y una confirmación que no fue `.stored`. En `:82` los dos mensajes llegaron byte a byte, con la misma hora, y había exactamente 2 documentos: sin pérdida ni duplicado. Ninguna violación de aislamiento observada; 3 pruebas protectoras no llegaron a sus comprobaciones. loadavg 172. Firmas parecidas a I-3/I-5 e I-1/I-7, sin causa común atribuida; no se atribuye a I-8 (1 vez, solo con la variante actual) (I3-COMPARATIVE §23.4) | Sin relanzar ni batería nueva (instrucción de LF’AZ)
| I-16 | 49015866244 · 1, trabajo `ios` (`af4e35a`, First Connection tras la fusión de la PR #5) | **Fallo original:** `QSymUITests.test01a_CreateIdentityAndRelaunch` (`QSymUITests.swift:210`). **Fallos derivados por dependencia entre pruebas:** `test01b`, `test01c` y `test01d` (`QSymUITests.swift:189`) | **Original (XCUITest):** «Failed to get matching snapshots: Timed out while evaluating UI query» en la segunda consulta de `createIdentityTitle` tras el primer arranque; la tolerancia de C4 cubre solo la primera. El elemento existía más tarde y la prueba siguió hasta crear la identidad. Tiempos muy por encima de lo habitual: primer arranque hasta la pantalla de creación 73,5 s (unos 10 s en otras ejecuciones), formulario 38 s, creación hasta el perfil 60,8 s. Con `continueAfterFailure = false`, la prueba terminó en el paso del código QR, **antes de guardar la identidad para las siguientes**. **Derivados:** «Requiere la identidad creada en test01a» en 0,2–0,4 s, **sin fallo propio de XCUITest**. Las otras 4 pruebas de interfaz pasaron; unitarias, integración (65/65; I-14: denegación en 180 ms, 0 violaciones), R3/R4 y Windows en verde. Mismo síntoma que I-13 en otra prueba de interfaz (condición de detención de I-13): **referencia a I-13 por el síntoma, sin causa común atribuida**. La app y las pruebas de interfaz no cambian en C5. No se atribuye definitivamente al entorno | Único relanzamiento completo, como **excepción expresa al §2.2 autorizada por LF’AZ** (intento 2, mismo commit). Resultado: **las 8 pruebas de interfaz pasaron** (test01a: 9,7 s hasta la pantalla de creación); I-16 no se repitió, pero el intento 2 falló por otra causa (fila siguiente). No se declara resuelta por su ausencia
| I-6 e I-10 (reaparición, relanzamiento) | 49015866244 · 2, trabajo `ios` (`af4e35a`, relanzamiento autorizado como excepción) | `SyncEngineTests`: «Recibo tardío después de un failed…» (`:285`, `:298`), «Un error tardío de un intento anterior se descarta» (`:325`, `:334`, `:337`–`:339`) y `foreignNeverSent` (`:352`) | El proceso de pruebas del paquete estuvo casi parado unos 24 s al empezar: el motor no inició el primer intento hasta t=24,6 s, y la sonda del planificador tomó solo 3 muestras en 28 s, con excesos de hasta 2,9 s. Las esperas de 10 s («se arma el tiempo límite», «mensaje propio en sent») vencieron antes de que ocurriera el evento, así que el escenario no se construyó: sin tiempo agotado, el error del intento 1 era el **vigente** y el mensaje quedó `failed(notAllowed)`, que es lo diseñado. En `foreignNeverSent` el propio sí se guardó (`storeCalls == [mine]`, solo el propio en el servidor) y el ajeno no se envió. Integridad en todo `SyncEngineTests`: 16/16 sin documento duplicado y 16/16 sin salir de `sent`. La batería de 111 pruebas tardó 46 s (unos 5 s en otras ejecuciones). Interfaz 8/8, integración 65/65 (I-14: denegación en 587 ms, 0 violaciones), R3/R4 y Windows en verde. Misma firma de fondo que I-6 (§20.5) e I-10; sin causa atribuida definitivamente | Sin más relanzamientos (instrucción de LF’AZ)

**Aclaración sobre I-1 e I-7 (I3-COMPARATIVE §16.1):** en las tres apariciones el registro solo dice `Caught error: .outcomeUnknown`, en la línea de declaración de la prueba. No consta qué llamada lanzó el error, así que «el envío» de la fila de I-1 es una suposición, no un hecho comprobado. Las filas originales se conservan sin cambios.

Los dos ocurrieron con código idéntico al que pasó entero, en commits que solo cambiaban documentación,
contra el emulador de Firestore en los equipos macOS de GitHub.

**Hipótesis de trabajo, sin confirmar:** latencia del emulador por encima de los límites de la prueba
(1 s y 20 s). No se descarta una condición de carrera hasta medirlo.

**Criterios de la investigación, fijados por LF’AZ:**

1. Investigar los dos fallos.
2. Medir los tiempos de ejecución del emulador y de las transacciones.
3. Distinguir entre latencia del entorno, condiciones de carrera y defectos del motor.
4. No aumentar los tiempos de espera solo para conseguir resultados satisfactorios.
5. Conservar los criterios funcionales de idempotencia, persistencia e integridad.

La investigación no ha empezado. Necesita autorización y debe cerrarse antes de Q4.

## 7. Restricciones respetadas

- Sin CLI de Firebase ni credenciales administrativas; publicación manual en la consola.
- Índices sin cambios desde Q1. Auth, App Check y el plan sin cambios: Spark, sin facturación.
- Protecciones de GitHub sin cambios. Sin etiquetas, builds ni distribuciones.
  `APPLE_UPLOAD_ENABLED=false`.
- Sin borrar datos. Identidades conservadas. QSym no se reinstaló en ningún iPhone.
- Sin capturas con datos de la cuenta en el repositorio.
- Q3 no se ha ejecutado.

## 8. Siguiente paso

**Q3 · Humo remoto**, con su [procedimiento](Q3-PROCEDURE-001-C5.md). Requiere autorización expresa de LF’AZ.
