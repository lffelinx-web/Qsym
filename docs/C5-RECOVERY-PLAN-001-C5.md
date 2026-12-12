# C5 · Plan de recuperación de First Connection (001-C) · revisión 2

> **Estado:** revisión 2, según la decisión de LF’AZ «C5 — Fase de recuperación funcional».
> - Q3b sigue suspendido y Q4 no está autorizado.
> - Firebase sigue en Spark y `APPLE_UPLOAD_ENABLED=false`.
> - **Ningún criterio de aceptación existente cambia sin aprobación expresa.** Lo aprobado en esa decisión
>   se indica como **[aprobado]**; lo que sigue pendiente de aprobación, como **[requiere aprobación]**.
> - No se reducen las garantías de seguridad, aislamiento, persistencia ni integridad.
>
> Fuentes:
> - `SPEC-001-C-FIRST-CONNECTION.md` §10 (criterios de cada etapa);
> - `PROPOSAL-001-C5-PROCEDURE.md` (Q0–Q6);
> - `Q3B-PROPOSAL-001-C5.md` (P1–P5);
> - `Q2-RESULTS-001-C5.md` §6 (incidencias);
> - `I3-COMPARATIVE-001-C5.md` §18 (clasificación), §19 (I-8) y §20 (fase de recuperación funcional).
>
> **Cambios respecto a la revisión 1:**
> - estados de una corrección (§1.1) y fin de la dependencia circular entre I-8, Q4 y F-1;
> - mecanismo de aceptación controlada de §2.2 aprobado con sus condiciones;
> - patrón de I-8 en `conversations(of:)`, I-6 e I-3/I-11 con las intervenciones autorizadas;
> - P1–P5 en Q3b, con el verificador ampliado;
> - reversión de la build corregida (§8);
> - prueba física 12 aplazada por excepción expresa (§7).

## 1. Punto de partida

**Hecho:**
- Q0–Q3: índices, reglas 001-C publicadas y humo remoto 36/36 sin reversión.
- Q3b (protecciones de GitHub para `first-connection/v*`): propuesto y suspendido.

**Pendiente:**
- Q4: build 0.2.0 desde la etiqueta `first-connection/v1`.
- Q5: validación física con los dos iPhone.
- Q6: comprobación de solo lectura y cuota.

**Criterio común de todas las etapas (SPEC §10):** CI en verde, un informe por etapa y autorización para pasar a la siguiente.

**Defecto de producto demostrado:** I-8, un bloqueo del hilo principal al cancelar el flujo en vivo de mensajes durante una entrega. Corrección en `investigation/i3-tcp-proxy` (§19): la variante anterior se bloqueó en 5 de 5 ejecuciones y la corregida pasó 5 de 5 (600 ciclos), y `accumulatedThreeHundred` pasó 30 de 30 (I3-COMPARATIVE §19.6). LF’AZ aceptó esta evidencia experimental.

**Mismo patrón en la lista de conversaciones:** `FirestoreConversationRepository.conversations(of:)`. Corrección autorizada y aplicada en `7406e22`, con su prueba de regresión y su control. Resultado en I3-COMPARATIVE §20.

**Verificador de lo compilado:** la versión de `2023f23` no era válida. La versión con `swift demangle` quedó validada en las 5 configuraciones, con controles positivo y negativo (ejecución 48909019198, I3-COMPARATIVE §19.7).

### 1.1 Estados de una corrección

Cada corrección de producto pasa por cuatro estados, en este orden. Cada estado tiene una condición verificable y un responsable:

| Estado | Condición verificable | Lo decide |
|---|---|---|
| **E1 · Corrección experimental validada** | En la rama de investigación: prueba de regresión en verde; la variante anterior reproduce el fallo con la misma prueba (control); trabajo `ios` sin omisiones; ninguna incidencia nueva sin registrar | LF’AZ, con el informe |
| **E2 · Integrada y apta para distribución experimental** | E1, y además: integrada en First Connection según §4; CI de First Connection en verde según §2.2 con todos los trabajos obligatorios en una misma ejecución | LF’AZ, en la revisión de la PR |
| **E2-X · Aceptación experimental condicionada** [decidido por LF’AZ, solo para First Connection] | E1, integrada en First Connection, y una evidencia combinada que no cumple el criterio original de E2: en `af4e35a`, cada trabajo obligatorio pasó al menos en una ejecución, y la ejecución completa satisfactoria fue la de la PR, sobre contenido idéntico (C5-EXPERIMENTAL-ACCEPTANCE). **No sustituye a E2** ni se declara E2 | LF’AZ. Solo permite una distribución experimental a los dos iPhone, con Q3b y Q4 autorizados por separado |
| **E3 · Validación física satisfactoria** | E2, y además: la build de Q4 instalada en los dos iPhone y las pruebas físicas de esa corrección (§7) superadas | LF’AZ, con el informe de Q5 |
| **E4 · Incidencia cerrada** | E3, y además: ninguna reaparición en la CI ni en el uso físico durante Q5–Q6; informe de cierre aceptado | LF’AZ |

**Fin de la dependencia circular:** para Q4 basta **E2**. **Excepción decidida por LF’AZ (C5-EXPERIMENTAL-ACCEPTANCE):** para la distribución experimental de First Connection a los dos iPhone basta **E2-X**; E3 se alcanza desde E2-X con la validación física, y E4 exige además una CI de First Connection completamente satisfactoria. F-1 (y F-2, F-3) son condiciones de **E3** y, por tanto, del cierre definitivo (E4). No son condiciones previas de la distribución experimental, que es precisamente lo que permite ejecutarlas.

## 2. Incidencias: qué bloquea Q4

### 2.1 Bloqueantes de Q4

Q4 exige que cada una esté **al menos en E2** (corrección de producto) o con su condición cumplida (infraestructura o explicación).

| # | Por qué bloquea | Estado actual | Condición para dejar de bloquear Q4 |
|---|---|---|---|
| **I-8** (lista de mensajes) | Defecto demostrado en producción: hilo principal bloqueado | **E1** (aceptado por LF’AZ) | **E2**. El cierre (E4) exige además F-1 y F-2 (§7) |
| **Patrón de I-8 en `conversations(of:)`** | El mismo código que causó I-8, en la lista de conversaciones | Corregido en `7406e22`; **E1 alcanzado** en 48914617646 (corregida 3/3, anterior bloqueada 3/3; §20.5) y confirmado en 48925307667 (corregida 3/3, anterior bloqueada 2/3; §21.5) | E1 con `i8lista` (corregida en verde; la anterior reproduce el bloqueo en al menos 1 de 3) y después **E2**. El cierre exige además F-3 |
| **I-6** (motor de sincronización) | Una llamada a `store` de más con el mismo MessageID donde la prueba exige que no haya otro intento (48893519272). Una aparición en una prueba que comprueba duplicados bloquea | Instrumentado. Causa identificada en 48914617646 (§20.5): las 3 pruebas originales dependen del orden de tiempo real y el escenario no se construye con excesos del planificador de unos 650 ms; sin defecto del motor observado. Corrección autorizada y aplicada a las 3 pruebas (§21.1). Validación en 48925307667 (§21.5): las 3 convertidas y las 7 deterministas pasan en las 31 ejecuciones de la suite; sin duplicados ni salidas de `sent`. **Condición de desbloqueo de Q4 satisfecha (aceptado por LF’AZ, I3-COMPARATIVE §22).** Se conserva la incertidumbre histórica sobre la llamada de más y la vigilancia en las etapas siguientes. **El motor de producción no cambia** sin autorización | La causa identificada con evidencia y presentada junto con la propuesta de corrección. Se tiene que distinguir entre **intento adicional**, **documento duplicado** y **transición incorrecta**. Si la causa está en el motor, la corrección autorizada llega a E2. Si está en la infraestructura de pruebas, esa corrección se aplica y las pruebas deterministas y las originales pasan en la misma ejecución. No se declara resuelta por su ausencia |
| **I-9** (orden de llamadas a `store` tras relanzar) | Comportamiento observado sin explicar | Instrumentado (§19.3), sin reaparición. D1–D3 (I3-COMPARATIVE §21.3) autorizadas e implementadas (`4bc771b`) y en verde en 48978814569 (§22.4): orden, integridad, entrega y deduplicación intactos en los tres escenarios. **Deja de ser bloqueante (autorizado por LF’AZ); se conservan su registro histórico y la vigilancia** | Demostrar que no afecta al orden, a la integridad ni a la entrega de mensajes |
| **I-3 / I-11** (infraestructura de pruebas) | Fallos intermitentes del proxy y del servidor de eco: la CI no queda en verde | Sockets BSD en lugar de `NWListener` (`4ffefa0`, autorizado). En 48914617646: R1–R7 con R3 y R4 en verde, plazos originales, 0 listeners vivos al cerrar, red y persistencia 20/20 (§20.5). Corrección experimental validada (aceptada por LF’AZ). En 48925307667, R3 × 5 en verde (200 creaciones, 0 errores, máx 3777 ms con loadavg 375), R1–R7 y R4 en verde, red y persistencia 20/20 (§21.5); no cerrada | Los criterios de aceptación de I-3 de §3, con los sockets BSD |
| **I-14** (cambio de identidad en la misma instancia; prueba de aislamiento) [registrada por autorización de LF’AZ] | Falló en la CI de First Connection tras la integración (48993494503): a los 3 s el sincronizador de C seguía en `catchingUp` en lugar de `.offline(.notAllowed)`. Es una prueba de aislamiento: §2.2 no se le puede aplicar y la ejecución no cuenta como CI en verde, así que las correcciones integradas **no alcanzan E2** mientras no se resuelva | Aislamiento mantenido en la ejecución fallida. **No reproducida** en la ejecución comparativa 48999163717 (0/10 actual, 0/10 anterior; 0 violaciones de aislamiento; denegación en menos de 400 ms en todas). Regresión de I-8 no respaldada. Hipótesis principal: dependencia temporal de la prueba, no demostrada (I3-COMPARATIVE §23.3). Corrección de la prueba autorizada por LF’AZ (§23.5): denegación esperada por evento, hasta 30 s, sin relajar el aislamiento | Determinar con evidencia si es una regresión de I-8, un defecto real de aislamiento o una dependencia temporal de la prueba, y presentar la propuesta a LF’AZ. No se declara resuelta por su ausencia |
| **I-15** (errores de conexión en varias suites a la vez) [registrada por autorización de LF’AZ] | 6 pruebas de 5 suites con errores de conexión en una repetición experimental (48999163717, `actual-6`), entre ellas pruebas de aislamiento y persistencia que no llegaron a sus comprobaciones | Revisión con la evidencia existente (I3-COMPARATIVE §23.4): sin pérdida, duplicado ni violación de aislamiento observados; sin causa atribuida; no se atribuye a I-8 | Una aparición en la CI obligatoria de First Connection bloquea (§2.2 no le es aplicable). No se declara resuelta por su ausencia |

### 2.2 Aceptación controlada del riesgo **[aprobado, con condiciones]**

Las incidencias de esta tabla **no se declaran resueltas**: siguen abiertas, registradas y vigiladas en cada ejecución. Condiciones de la aprobación de LF’AZ, todas obligatorias:
- cada incidencia conserva su **firma**, su **evidencia**, sus **límites** y sus **condiciones de detención** (las de esta tabla y las de §8);
- una aparición **con la misma firma** se registra en el Q2 y no se oculta;
- cualquier fallo de **seguridad, aislamiento, persistencia, pérdida, duplicación o bloqueo del producto** impide aplicar esta excepción, aunque se parezca a una incidencia aceptada.

| # | Firma | Justificación | Límite (si se supera, bloquea) |
|---|---|---|---|
| **I-1, I-7** | `.outcomeUnknown` contra el emulador | Estado diseñado y visible: el reintento usa el mismo `MessageID` y el servidor lo deduplica (`alreadyStored`). Cero apariciones en 40 y 79 ejecuciones con traza | Un mensaje duplicado, perdido o mostrado a otra identidad |
| **I-2** | Más intentos abandonados de lo esperado | Cero apariciones en 30 ejecuciones con límite; sin duplicados en el servidor | Más de un documento por `MessageID` en el servidor |
| **I-10** | `SyncEngineTests.foreignNeverSent`, `storeCalls` vacío tras la pausa fija de 200 ms | Prueba unitaria con un doble; la pausa fija es un hecho, no una causa. 2.ª aparición en 48925307667, sin el mensaje ajeno en `storeCalls` (§21.5). Pausa sustituida por la espera del envío del propio (`57f4b32`, autorizado; §22) | Una aparición en una prueba que compruebe duplicados o pérdidas |
| **I-4, I-5, I-12** | XCUITest: aserto de segundo plano, `.timedOut` de 63–67 s y captura de pantalla que no vuelve | Infraestructura de interfaz y de red del emulador, sin efecto demostrado en el producto | Una aparición en la validación física |
| **I-13** [autorizado por LF’AZ, §22] | `QSymUITests.test00_DiagnosticsScreen` tras relanzar la app: «Failed to get matching snapshots: Timed out while evaluating UI query» esperando `diagSessionID` | 48925307667 (§21.5): al reintentar la consulta el elemento existía; la sesión restaurada y la huella eran las mismas; el resto de la prueba y las otras 7 de interfaz pasaron. No se declara resuelta ni se atribuye exclusivamente al entorno | Bloquea y se detiene: una aparición en otra prueba de interfaz; un elemento que no llega a existir; una sesión, huella o identidad distinta tras relanzar; o una aparición en la validación física |

**I-9 sale de esta tabla:** sigue **bloqueante** (§2.1) hasta demostrar que no afecta al orden, a la integridad ni a la entrega.

**Cómo se evalúa «CI en verde» [aprobado]:**
1. El commit candidato debe completar **todos los trabajos obligatorios en una misma ejecución satisfactoria**.
2. Si una ejecución falla **solo** por una incidencia de esta tabla, **con su misma firma**, se permite **un único relanzamiento completo** de la CI. La ejecución fallida queda registrada en el Q2.
3. Cualquier otro fallo, un segundo fallo, o un fallo de seguridad, aislamiento, persistencia, pérdida, duplicación o bloqueo del producto, bloquea.

## 3. I-3 e I-11 (solo infraestructura de pruebas) **[autorizado]**

**Cambio aplicado (`4ffefa0`):** `TCPToggleProxy` e `I3EchoServer` usan sockets BSD en lugar de `NWListener`. La equivalencia con el transporte anterior está documentada en I3-COMPARATIVE §20.3. Se mantienen:
- R1–R7, con su cobertura y sus criterios;
- R3 y R4 obligatorias;
- los plazos originales (5 s);
- la liberación verificable de recursos (R6 y los recuentos);
- el verificador con sus controles positivo y negativo;
- `QSYM_REQUIRE_NO_SKIPS=1`.

**Clasificación sin ocultar nada:** los errores de la infraestructura siguen empezando por «Infraestructura de prueba: …», también los del servidor de eco. Las dos clases de fallo, infraestructura y producto, cuentan como fallo.

**Aceptación de I-3** (sin cambios):
- R1–R7 en verde;
- R3 (200 proxys) y R4 (100 reaperturas) compiladas y ejecutadas en el mismo trabajo, verificado por símbolos y por ejecución (1 prueba, 0 omitidas);
- 5 repeticiones de R3 sin tiempos agotados;
- una ejecución completa de la CI en verde.

Si se reproduce un fallo con los sockets BSD, I-3 vuelve a investigarse. No se acepta.

## 4. Condiciones verificables para integrar los cambios en First Connection

La integración en `sprint/001-c-first-connection` requiere autorización expresa. En `main` no se integra nada.

1. **Rama de integración limpia**, creada desde la punta de First Connection, sin reescribir historial. Contendría solo:
   - **producción:** la corrección de I-8 (`FirestoreMessageRepository.swift`) y la de `conversations(of:)` (`FirestoreConversationRepository.swift`). Nada más;
   - **pruebas:**
     - `LiveListenerLifecycleTests`, en su versión no bloqueante;
     - `LiveCancellationIntegrationTests` y `ConversationListCancellationIntegrationTests`;
     - la instrumentación de I-6 e I-9;
     - las pruebas deterministas de I-6 y las 3 originales con temporizador manual (§21.1);
     - las pruebas deterministas D1–D3 de I-9 y `foreignNeverSent` con espera por eventos (I-10);
     - los sockets BSD de la infraestructura;
     - `EmulatorAdmin.writeConversation`;
   - **CI:** la opción A (R3/R4 solo con `QSYM_I3_LOAD_TESTS`) y el verificador con `swift demangle`.

   No llevaría los modos ni los experimentos de la investigación: R3X, el proxy original, las baterías, las variantes anteriores de control ni las entradas `solo_investigacion` e `investigacion`.
2. **Diff acotado:** una lista cerrada de archivos, comprobada en la PR. `git diff --stat` de producción limitado a los dos archivos autorizados.
3. **R3/R4 siguen siendo obligatorias:** se añade a la CI de First Connection un trabajo que las compila y ejecuta, con la verificación por símbolos y por ejecución.
4. **CI de la PR en verde según §2.2:**
   - `QSYM_REQUIRE_NO_SKIPS=1`;
   - guardrails, privacidad de la documentación, reglas del borrador y regresión de identidad P2 12/12;
   - las pruebas mínimas de §5.
5. **Revisión de LF’AZ en la PR** e incorporación con un commit de fusión, sin *force push*.

### 4.1 Propuesta definitiva de integración limpia **[autorizada por LF’AZ: rama, seis commits, trabajo de R3/R4 y PR; la fusión requiere su autorización aparte]**

Presentada tras la ejecución 48978814569 en verde (I3-COMPARATIVE §22.4–§22.5). La punta de `sprint/001-c-first-connection` (`6a48ab4`) es el punto de partida de la rama de investigación: no hay divergencia que resolver.

**Rama:** `integration/001-c5-recovery`, creada desde `6a48ab4`. Los archivos se copian desde `d8fe7f1` (`git checkout d8fe7f1 -- <archivos>`), sin *cherry-pick* de la historia de la investigación, sin reescribir historial y sin *force push*.

**Contenido, en commits separados:**

| # | Commit | Archivos |
|---|---|---|
| 1 | Producción: corrección de I-8 y de su patrón en la lista de conversaciones | `Packages/QSymKit/Sources/QSymInfrastructure/Firebase/FirestoreMessageRepository.swift` · `…/FirestoreConversationRepository.swift` |
| 2 | Pruebas unitarias | `Packages/QSymKit/Tests/QSymInfrastructureTests/LiveListenerLifecycleTests.swift` (no bloqueante) · `…/SyncEngineTests.swift` (instrumentación de I-6/I-9, deterministas de I-6, 3 originales con temporizador manual, D1–D3, `foreignNeverSent` por eventos; 111 pruebas) |
| 3 | Infraestructura de pruebas de integración (sockets BSD) | `IntegrationTests/Support/I3Sockets.swift` · `I3TestNetworking.swift` · `I3Measurements.swift` · `TCPToggleProxy.swift` · `EmulatorAdmin.swift` |
| 4 | Pruebas de integración | `IntegrationTests/LiveCancellationIntegrationTests.swift` · `ConversationListCancellationIntegrationTests.swift` · `TCPToggleProxyTests.swift` · `TCPToggleProxyLoadTests.swift` (R3/R4, solo con `QSYM_I3_LOAD_TESTS`) · `NetworkInterruptionTests.swift` · `PersistenceIntegrationTests.swift` · `SecurityIsolationIntegrationTests.swift` |
| 5 | CI: trabajo obligatorio de R3/R4 (§4.3) | `.github/workflows/ci.yml`: un trabajo nuevo que compila con `QSYM_I3_LOAD_TESTS`, comprueba con `swift demangle` que R3 y R4 están compiladas y que la suite inexistente de control no lo está, y ejecuta R3 y R4 una vez con los plazos originales · un script nuevo, `scripts/ci/check-i3-load.sh`, extraído de la parte `base` de `i3-investigation.sh` sin baterías. `ios` y `windows` no cambian; `QSYM_REQUIRE_NO_SKIPS=1` se mantiene |
| 6 | Documentación de C5 | `docs/C5-RECOVERY-PLAN-001-C5.md` · `docs/I3-COMPARATIVE-001-C5.md` · `docs/Q2-RESULTS-001-C5.md` (registro, sin cambios de contenido) |

**No se integra:** `IntegrationTests/I3ConcurrencyExperiment.swift` e `IntegrationTests/Support/I3OriginalProxy.swift` (solo con `QSYM_I3_EXPERIMENT`); `scripts/ci/i3-investigation.sh` e `i3-runs.sh`; el trabajo `i3-investigation` y las entradas `solo_investigacion` e `investigacion` de `ci.yml`; las variantes anteriores de control. Producción no lleva nada más que los dos archivos del commit 1.

**Comprobaciones en la PR antes de pedir revisión:**
1. `git diff --stat 6a48ab4` limitado a la lista anterior; producción, exactamente los dos archivos.
2. `check-guardrails.sh` y `check-doc-privacy.sh` limpios.
3. CI de la PR en verde en una misma ejecución, con §2.2 aplicado: `ios` (0 omitidas, 111 unitarias de infraestructura, 65 de integración, 8 de interfaz), `windows` y el trabajo nuevo de R3/R4.
4. Ninguna protección, secreto, variable ni configuración de Firebase cambia. `APPLE_UPLOAD_ENABLED=false`.

**Después:** PR hacia `sprint/001-c-first-connection`, revisión de LF’AZ y fusión con un commit de fusión. `main` no se toca. Q3b y Q4 siguen sin autorizar.

## 5. Pruebas mínimas de regresión

| Área | Pruebas |
|---|---|
| I-8 (mensajes) | `LiveListenerLifecycleTests` (7) · `LiveCancellationIntegrationTests.cancelDuringDelivery` · `accumulatedThreeHundred` · en la investigación, `i8cmp` como control |
| Patrón de I-8 (lista de conversaciones) | `ConversationListCancellationIntegrationTests.cancelDuringDelivery`: 120 ciclos, lista completa y aislamiento A/B · en la investigación, `i8lista` como control |
| I-6 | Las 9 pruebas afectadas, sin cambios de criterio y con clasificación · las 7 deterministas de `MessageSyncEngineDeterministicTests` |
| I-9 / I-10 | D1–D3 de `RelaunchDeterministicTests` · `relaunchWithPending` sin cambios (reloj real) · `foreignNeverSent` con espera por eventos |
| C3 (sin cambios de criterio) | 50 sin red · cierre con pendientes, con la traza de I-9 · confirmación perdida · resultado tardío · 300 acumulados · historial sin red · aislamiento de caché |
| C1/C2/C4 | Las existentes, sin cambios: simetría y `cid`, 10 aperturas, 403 en lo ajeno, orden, batería negativa, P2 12/12 |
| Infraestructura | R1–R7; R3 y R4 en su trabajo; verificador de lo compilado en las 4 configuraciones |

## 6. Reanudar Q3b y criterios para autorizar TestFlight 0.2.0 (Q4)

> **Revisión 3 (aceptación experimental, LF’AZ):** con E2-X en lugar de E2, Q3b se propone de nuevo en §10, y el criterio 2 de Q4 («commit candidato con todos los trabajos obligatorios en una misma ejecución») queda sustituido **solo para First Connection** por la evidencia combinada de `af4e35a`. El resto de criterios de Q4 no cambia.

**Reanudar Q3b** (protecciones de GitHub, aplicadas por LF’AZ). Se conservan **P1–P5** tal como se aprobaron (`Q3B-PROPOSAL-001-C5.md`):

| # | Protección |
|---|---|
| P1 | Ruleset de etiquetas `first-connection/v*` inmutables, sin bypass |
| P2 | Ruleset de creación de esas etiquetas, con bypass solo del rol Admin |
| P3 | Entorno `testflight`: **primero** añadir `tag:first-connection/v*` y **después** retirar `tag:identity-preview/v*` |
| P4 | Ruleset de ramas `sprint/**` sin borrado ni reescritura |
| P5 | Fijación obligatoria de acciones por SHA |

1. **Requisito previo:** las bloqueantes de §2.1 en las condiciones indicadas y la integración de §4 hecha.
2. **Ampliación del verificador**, antes de aplicar nada y con una autorización de cambio de scripts:
   - `verify-protections.sh` comprueba también P4 (ruleset `sprint/**` con `deletion` y `non_fast_forward`, sin bypass) y P5 (`sha_pinning_required=true`);
   - el script de aplicación recibe las opciones `-SprintBranches` y `-RequireShaPinning` (§3 de la propuesta de Q3b);
   - el número esperado de comprobaciones se fija en ese cambio y se publica antes de aplicar.
3. **Lectura del estado actual:** 14/14 con el prefijo de F1.
4. LF’AZ aplica, en este orden:
   - P1 y P2;
   - P3 (añadir y después retirar, para que nunca quede un intervalo sin restricción);
   - P4 y P5.
5. **Verificación** con `QSYM_TAG_PREFIX=first-connection`: todas las comprobaciones (16 de P1–P3, más las de P4 y P5) en verde. Los siete secretos, el revisor obligatorio y `can_admins_bypass=false` no cambian.
6. Informe de Q3b y autorización para Q4.

**Criterios para autorizar Q4** (todos verificables):
1. Q3b completado y verificado.
2. Commit candidato en First Connection que completa todos los trabajos obligatorios en una misma ejecución satisfactoria (§2.2), con `QSYM_REQUIRE_NO_SKIPS=1`.
3. Las correcciones de producto de §2.1 en **E2**; I-6, I-9 e I-3/I-11 con su condición cumplida. Las incidencias de §2.2 registradas con su firma.
4. Etiqueta `first-connection/v1` creada por LF’AZ sobre ese commit.
5. Procedimiento de referencia de la 0.1.0:
   - firma local;
   - validación de Apple antes de subir;
   - el mismo IPA con su SHA-256;
   - `APPLE_UPLOAD_ENABLED=true` **solo** durante esa ejecución, y `false` comprobado al terminar;
   - aprobación manual en el entorno `testflight`.
6. Captura de *Firebase → Uso* antes de empezar (Spark).
7. El plan de reversión de §8 revisado y su punto de partida comprobado: qué build anterior sigue disponible en TestFlight y hasta cuándo.

## 7. Protocolo físico (Q5) con los dos iPhone

**Base:** la tabla Q5 de `PROPOSAL-001-C5-PROCEDURE.md` (12 pruebas), con `@lfaz_prueba_a` (iPhone 15 Pro) y `@lfaz_prueba_b` (iPhone 11) y solo textos ficticios.

**Prueba 12 (reinstalación): aplazada por excepción expresa de LF’AZ.**
- No se autoriza desinstalar QSym ni eliminar las identidades existentes.
- Instalar la 0.2.0 desde TestFlight es una actualización, no una reinstalación.
- La prueba 12 queda pendiente fuera de C5 y no se da por superada.

**Pruebas añadidas por I-8** (condiciones de E3 y del cierre, no de Q4):

| # | Prueba | Criterio | Corrección |
|---|---|---|---|
| F-1 | Con B enviando una ráfaga de 20 mensajes, A entra y sale de la conversación 20 veces seguidas | La interfaz de A nunca se congela (respuesta al toque inmediata). Al final, los 20 mensajes, una vez y en orden | I-8 (mensajes) |
| F-2 | Igual que F-1, pero con A pasando la app a segundo plano y volviendo mientras llegan | Igual que F-1 | I-8 (mensajes) |
| F-3 | Con mensajes de otra conversación llegando, A abre y cierra la lista de conversaciones 20 veces | La interfaz nunca se congela. La lista final es completa, sin duplicados ni conversaciones ajenas | Lista de conversaciones |

## 8. Detención y reversión

**Se detiene de inmediato y se aplica Q-R si ocurre cualquiera de estas cosas:**
- un duplicado, una pérdida o un orden distinto entre los dos iPhone;
- un acceso indebido (mensaje o caché de otra identidad);
- un bloqueo o congelación de la interfaz;
- un `FAILED_PRECONDITION`.

**En la CI:**
- cualquier fallo fuera de §2.2 detiene el avance a la etapa siguiente;
- no se relanzan baterías sin una hipótesis o una corrección nueva;
- solo se permite el relanzamiento único de §2.2.

**Cuota (Spark):** se detiene si el uso del día supera el 50 % de cualquier límite, frente al 4–6 % previsto.

**Reversión:**
- **Reglas (Q-R, ensayado en C4):** reglas de identidad sola o denegación total, sin borrar datos.
- **Build: retirarla de TestFlight no restaura la versión anterior.**
  - La 0.2.0 ya instalada **sigue instalada** en los iPhone que la tengan. Retirarla (expirarla o dejar de distribuirla) solo impide nuevas instalaciones.
  - Volver a la versión anterior exige **instalarla de nuevo** en cada iPhone desde la app TestFlight («Versiones anteriores»). Solo es posible si esa build no ha caducado; una build de TestFlight caduca a los 90 días de su subida.
  - Tras aplicar P3, la 0.1.0 **no se puede volver a distribuir desde la CI**: el entorno solo acepta etiquetas `first-connection/v*`. Sin build anterior vigente, la reversión pasa por una 0.2.x corregida con su propio Q4.
  - **Sin comprobar:** que bajar de la 0.2.0 a la 0.1.0 conserve la identidad y los datos locales (outbox, caché). La 0.2.0 puede haber escrito datos en un formato que la 0.1.0 no lee. Hasta que se compruebe, la reversión de la build **no se considera segura**, y la vía preferente es Q-R más una 0.2.x corregida.
  - En los iPhone de C5 no se desinstala QSym en ningún caso.
  - `APPLE_UPLOAD_ENABLED=false` se comprueba después de cualquier ejecución.
- **Código:** nada se integra en `main`. First Connection solo cambia mediante una PR revisada, sin *force push*.

## 9. Prototipo interno frente a distribución pública [revisión 3, decidido por LF’AZ]

First Connection recupera su objetivo original: **un prototipo funcional entre los dos iPhone de prueba**. Los requisitos se separan así:

| Requisito | Prototipo interno (0.2.0 a los dos iPhone, TestFlight interno) | Futura distribución pública |
|---|---|---|
| CI | **E2-X**: evidencia combinada del commit, sin fallos de garantías esenciales | Una CI completamente satisfactoria en la rama que se publica (E2 original), sin excepciones |
| Incidencias de infraestructura de pruebas (I-1/I-7, I-2, I-6, I-10, I-12, I-13, I-15, I-16) | Registradas y vigiladas; no bloquean mientras no afecten a una garantía esencial | Explicadas, corregidas o cerradas (E4) |
| Garantías esenciales (aislamiento, sin pérdida, sin duplicado, sin bloqueo) | **Obligatorias**; cualquier evidencia en contra detiene el avance (C5-EXPERIMENTAL-ACCEPTANCE §4) | Obligatorias |
| Validación física | Q5 con los dos iPhone (prueba 12 aplazada) | Q5 completa, incluida la reinstalación, y más dispositivos |
| Protecciones de GitHub | P1–P3 (necesarias para Q4); P4–P5 recomendadas | P1–P5 aplicadas y verificadas |
| Usuarios y datos | Solo las dos identidades de prueba y textos ficticios | Política de privacidad, soporte y revisión de Apple |
| Firebase | Spark; reglas 001-C publicadas (Q2) | Revisión de cuota y del plan de servicio |

## 10. Ruta mínima hasta las pruebas físicas [revisión 3]

Cada paso necesita la autorización de LF’AZ indicada. **Sin relanzamientos ni investigaciones nuevas.** Ninguno modifica producción ni pruebas.

| # | Paso | Quién | Autorización |
|---|---|---|---|
| 1 | Revisar el informe de aceptación experimental y esta revisión 3, e incorporar la documentación (I-16, reaparición de I-6 e I-10, E2-X) a First Connection por PR | LF’AZ revisa; Claude prepara la PR | Fusión de la PR de documentación |
| 2 | **Q3b · scripts:** PR de `q3b/001-c5-p4-p5` (verificador ampliado a 18 comprobaciones, opciones `-SprintBranches` y `-RequireShaPinning`, procedimiento de aplicación y reversión). Su CI solo debe confirmar los pasos que dependen de los scripts (protecciones, privacidad, distribución sin secretos y herramienta de Windows); un fallo de pruebas con una firma ya registrada y sin afectar a garantías esenciales no la bloquea (criterio de E2-X) | Claude | Q3b y fusión de esa PR |
| 3 | **Q3b · aplicación:** lectura previa 14/14; plan; `-Apply`; verificación **18/18**; comprobación de que los secretos, el revisor y `APPLE_UPLOAD_ENABLED=false` no cambian | LF’AZ, desde Windows | La misma de Q3b |
| 4 | **Q4 · preparación:** etiqueta `first-connection/v1` sobre **`b83588b`**, el mismo contenido evaluado (árbol `079dd24`, idéntico al de `af4e35a`). `scripts/dist/verify-ref.sh` solo distribuye un commit con al menos una CI con éxito: `b83588b` la tiene (49011092834) y `af4e35a` no, así que se elige `b83588b` sin modificar el guardián. Está en la historia de First Connection; captura de *Firebase → Uso*; revisión del plan de reversión de §8 y de qué build anterior sigue disponible en TestFlight | LF’AZ | Q4 |
| 5 | **Q4 · build:** `distribute.yml` desde la etiqueta; firma local, validación de Apple, el mismo IPA con su SHA-256; `APPLE_UPLOAD_ENABLED=true` solo durante esa ejecución y `false` comprobado al terminar; aprobación manual en el entorno `testflight` | LF’AZ | La misma de Q4 |
| 6 | **Q5:** instalación de la 0.2.0 como actualización en los dos iPhone (sin desinstalar) y protocolo físico de §7, con F-1 a F-3 | LF’AZ con los dos iPhone; Claude prepara la hoja de resultados | Informe de Q5 (E3) |
| 7 | **Q6:** comprobación de solo lectura y de la cuota | Claude y LF’AZ | Informe de Q6 |
