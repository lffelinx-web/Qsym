# Q3 · Detención inmediata del humo remoto — resultados (C5 de 001-C)

> **Autorización:** LF’AZ aprobó la [propuesta](PROPOSAL-001-C5-Q3-FAIL-FAST.md) el 2026-12-09 y autorizó
> **exclusivamente** su implementación, pruebas y documentación, con siete requisitos adicionales.
> **Estado:** implementada y probada: en local (Git Bash de Windows y emulador) y en la CI 48458496729
> (`16632ed`, intento 2 en verde; macOS con bash 3.2 y Windows con Git Bash). Ver §8.
> **Q3 sigue sin autorización.** No se hizo ninguna petición al Firebase real; no se tocaron reglas,
> índices, protecciones de GitHub, etiquetas ni builds. Spark y `APPLE_UPLOAD_ENABLED=false` sin cambios.

## 0. Resumen

| Requisito de LF’AZ | Resultado |
| --- | --- |
| Demostrar primero que las pruebas detectan el defecto del script original | ✅ El original falla **todos** los casos: 153/153 sin red y 113 + 21 + 12 en el emulador (§3) |
| R1 · Propagación de las salidas 6 y 7 desde subshells, sustituciones y funciones, en bash 3.2 y Git Bash | ✅ Las pruebas encontraron un defecto real de propagación y se corrigió (§4.2). Bash 3.2 en la CI (§8) |
| R2 · Posiciones HTTP distintas de las comprobaciones sin petición; respuestas inyectadas fuera del conjunto aceptado | ✅ Tabla explícita validada contra el script en cada control (§5.1) |
| R3 · Respuestas semánticamente incorrectas, incluidos cuerpos vacíos en las dos direcciones | ✅ El original **no detectaba** la consulta ascendente vacía (salida 0). Corregido: una comprobación por dirección (§4.4) |
| R4 · Información para Q-R conservada aunque la ejecución se interrumpa; sin tokens ni claves | ✅ Registro local escrito antes de cada envío y cerrado incluso con TERM (§4.5) |
| R5 · Los mensajes del servidor no exponen datos sensibles | ✅ Depuración completa antes del recorte; 0 fugas de UID, token, clave ni prefijos en todos los casos (§4.6) |
| R6 · Cobertura completa de inyección propuesta, sin reducciones | ✅ Toda la propuesta, ampliada (§5.2). Ninguna reducción |
| R7 · Rutas personales y fragmentos de UID corregidos y guarda de CI | ✅ 6 documentos corregidos y guarda en la CI de macOS y de Windows (§6) |

## 1. Defecto corregido

En `scripts/remote/smoke-test.sh`, `check()` registraba el fallo y **seguía**. Un 429, un 5xx o un
acceso indebidamente autorizado no detenía la ejecución, y las peticiones siguientes se enviaban.
Contra el servidor real, eso habría seguido escribiendo con una regla defectuosa.

## 2. Cambios realizados

### 2.1 `scripts/remote/smoke-test.sh`

| Cambio | Detalle |
| --- | --- |
| Detención inmediata | `check()` termina con la **salida 6** en el primer resultado inesperado. Obligatoria en todo modo que envía peticiones (`--remote`, `--emulator`, `--mock`); se fija tras leer los argumentos, sin variable que la desactive |
| 429 y 5xx | `http()` deja el motivo en `$WORK/stop` y el siguiente `check()` termina con la **salida 7**. Ninguna petición posterior sale: `http()` comprueba antes ese archivo |
| Parada siempre explícita | Toda parada pasa por `halt()`: `⛔` con el motivo depurado, `Resultado: … · DETENIDO (salida N)` y anotación en el registro local |
| Sesión anónima sin identificador | Antes salía con 1; ahora `halt` con la salida 6 |
| Comprobación por dirección | «La consulta ascendente devuelve 1 mensaje» y «La consulta descendente devuelve 1 mensaje»: **36** comprobaciones en mensajería (antes 35) |
| Registro local para Q-R | `~/.qsym-smoke/` en `--remote` (o `QSYM_SMOKE_RECORD_DIR`); privado, fuera del repositorio |
| Depuración | `sanitize()` oculta UID, tokens, clave, correos y caracteres de control; se aplica a mensajes del servidor, paradas, `refuse()` y registro |
| Salida sin UID | Se eliminaron `(cuenta ${UID_:0:6}…)` y `(cuenta ${UID2:0:6}…)` |

**Salidas:** 0 correcto · 1 fallos (solo `--self-test`) · 2 uso o destino rechazado · 3 transporte simulado
ausente · 4 protección de destino · 5 sin respuesta · **6 resultado inesperado** · **7 429 o 5xx**.

**Se conservan** todas las protecciones: lista de destinos, rechazo de proyecto y bundle ajenos,
temporales privados (`umask 077`), cabeceras desde archivo, prohibición de `QSYM_SMOKE_MOCK` en remoto y
transporte simulado marcado. Los totales esperados: 36 (antes 35) en mensajería, 18 (19) en identidad
y 11 (12) en denegación total.

### 2.2 Pruebas y CI

| Archivo | Qué es |
| --- | --- |
| `scripts/remote/testing/fault-injector.sh` (nuevo) | Se interpone entre el script y su transporte (curl real hacia el emulador local, curl guionizado o `mock-transport.sh`) y altera **una** petición: 429, 500, 503, `flip`, cuerpo vacío, documento ajeno, sin respuesta o espera. Nunca abre conexiones por sí mismo; hacia el emulador solo reenvía al bucle local |
| `scripts/remote/testing/test-smoke-fail-fast.sh` (nuevo) | La batería: nivel A sin red y nivel B en el emulador (§5) |
| `scripts/ci/check-smoke-fail-fast.sh` (nuevo) | Ejecuta la batería en la CI; en macOS fuerza `/bin/bash` (3.2) |
| `scripts/ci/check-doc-privacy.sh` (nuevo) | Guarda de documentos (§6) |
| `scripts/ci/check-guardrails.sh` | Llama a la guarda de documentos y prohíbe fragmentos `${UID…:N}` en el humo |
| `scripts/remote/testing/test-smoke-guards.sh` | El registro local de sus casos `--remote` va al temporal de la prueba, nunca a `$HOME` |
| `.github/workflows/ci.yml` | macOS: paso nuevo (nivel A con bash 3.2 + nivel B), tiempo del trabajo 90 → 120 min. Windows: paso nuevo en Git Bash (guarda de documentos + nivel A) y conservación de sus registros, tiempo 15 → 45 min. Nombres de los trabajos sin cambios |

**Diferencia con la propuesta:** `mock-transport.sh` no se modificó. La inyección se hace con un
inyector común que envuelve cualquier transporte, de modo que el modo remoto, el simulado y el emulador
comparten exactamente el mismo mecanismo.

## 3. Primero: las pruebas detectan el defecto del script original

Batería ejecutada contra el script de `971e7e7` (copia local, sin modificar), en Git Bash 5.3 y con
Firebase Emulator Suite 15.38.1.

| Batería | Casos | Fallan | Ejemplo |
| --- | --- | --- | --- |
| A · `--remote` con curl guionizado y `--mock` | 153 | **153** | 429 en la petición 1 → salida 1, **10 peticiones** (9 después del fallo) |
| B · emulador, mensajería | 113 | **113** | Acceso indebido (200 en lugar de 403) en la petición 1 → **33 peticiones** (32 después) |
| B · emulador, identidad | 21 | **21** | |
| B · emulador, denegación total | 12 | **12** | |

Hallazgos sobre el original:

- **Continúa tras cualquier fallo**, incluidos 429, 5xx y accesos indebidos.
- **Consulta ascendente vacía no detectada:** con la respuesta ascendente vacía terminaba con **salida 0
  y 35/35 correctas**, porque solo comprobaba el cuerpo de la última consulta.
- **Filtraba datos del mensaje del servidor:** el cuerpo «canario» llegaba a la salida sin depurar
  (clave y correo de prueba).
- **Sin registro local** para Q-R.
- **Fragmentos de UID** en la salida: la nueva guarda los detecta (2 coincidencias).

## 4. Implementación frente a cada requisito

### 4.1 Prueba de la discrepancia

Las mismas pruebas se ejecutaron sobre el original (§3) y sobre el corregido (§5), sin cambiar nada
salvo el script bajo prueba (`QSYM_SMOKE_UNDER_TEST`).

### 4.2 R1 · Propagación de las salidas 6 y 7

`http()` se ejecuta en una sustitución `$(…)`, que es una subshell: no puede terminar el script principal.
El diseño deja el motivo en `$WORK/stop` y la parada la aplica el script principal.

**Defecto encontrado por las pruebas y corregido:** en las líneas `code=$(http …)`, por ejemplo en el
alta anónima, la subshell terminaba con 7 y `set -e` cerraba el script **en silencio**. La salida era 7
y no salía ninguna petición más, pero faltaban el motivo, `DETENIDO` y el cierre del registro.
- **Corrección:** la subshell termina con 0 tras dejar el motivo, y la parada la aplica `check()` o
  `stop_pending()`.
- **Protección añadida:** si `stop_from_subshell` se llamase fuera de una subshell (`BASH_SUBSHELL`),
  se detiene en el acto.

**Cobertura de los caminos de propagación:**

| Camino | Casos |
| --- | --- |
| Sustitución dentro del argumento de `check()` | La mayoría de las posiciones |
| Sustitución en una asignación (`code=$(http …)`) y proceso posterior | Altas anónimas (5 y 17), asociación (16), lista (22), lectura del mensaje (24), consultas (25 y 26) |
| Sustitución anidada (`-d "$(registration …)"`) | Registros (4, 10, 12, 13, 18) |
| Dentro de un bucle `for` y de ramas `if` | Consultas ascendente y descendente (25 y 26) |
| Parada desde el script principal | Sesión anónima sin identificador (cuerpo vacío en 5 y 17) |

**Intérpretes:** Git Bash 5.3 (Windows, en local y en la CI de Windows) y `/bin/bash` 3.2 (macOS, en la CI).

### 4.3 R2 · Posiciones HTTP y comprobaciones sin petición

- **Tabla explícita:** la batería tiene, por modo, la lista ordenada de comprobaciones, marcadas `R`
  (evalúan una petición, posición *k*) o `L` (sin petición), con el conjunto de códigos aceptados de cada una.
- **Validación en cada control:** la ejecución sin inyección compara, línea a línea, las descripciones
  y los códigos del script con la tabla, y exige el número exacto de peticiones. Si el script cambia,
  la batería falla.

  | Modo | Comprobaciones | Peticiones | Sin petición |
  | --- | --- | --- | --- |
  | Mensajería | 36 | 33 | 3 |
  | Identidad | 18 | 18 | 0 |
  | Denegación total | 11 | 11 | 0 |

- **Código inyectado (`flip`):** se elige **fuera** del conjunto aceptado. Es 200 cuando la comprobación
  no acepta 200, que representa un acceso indebido o una existencia filtrada; si no, 403. Por ejemplo,
  «Segundo registro» acepta `400|403|409` y recibe 200.
- **Comprobación de la parada:** para cada caso se exige que falle **la comprobación concreta**, la de
  la posición *k* o la `L` siguiente, con el número exacto de ✅ previas.

### 4.4 R3 · Respuestas semánticamente incorrectas

| Inyección (cuerpo alterado, código correcto) | Comprobación que debe fallar | Resultado |
| --- | --- | --- |
| Alta anónima A sin identificador (5) | Parada «No se obtuvo sesión anónima» | Salida 6 |
| Alta anónima B sin identificador (17) | Parada «No se obtuvo la segunda sesión» | Salida 6 |
| Asociación sin el QSym ID (16) | «La asociación sigue apuntando…» | Salida 6 |
| Lista vacía (22) | «La lista de A contiene la conversación» | Salida 6 |
| Mensaje sin el texto exacto (24) | «B lee el mensaje con el texto exacto» | Salida 6 |
| **Consulta ascendente vacía (25)** | «La consulta ascendente devuelve 1 mensaje» | Salida 6 (el original daba 0) |
| **Consulta descendente vacía (26)** | «La consulta descendente devuelve 1 mensaje» | Salida 6 |
| Listado de identidad con un documento ajeno (18) | «Mensajería no habilitada: listado…» | Salida 6 |

### 4.5 R4 · Registro local para Q-R

- **Dónde:** `~/.qsym-smoke/smoke-<modo>-<UTC>-<aleatorio>.log` en `--remote`, con permisos privados y
  fuera del repositorio. En los demás modos, solo si se define `QSYM_SMOKE_RECORD_DIR`; las pruebas lo
  usan con un temporal.
- **Cuándo:** se escribe **antes** de cada envío y contiene:
  - la petición (método y ruta, con el UID oculto);
  - las identidades, la conversación y los mensajes previstos, incluidos los intentos que deben rechazarse;
  - cada resultado;
  - la parada.
- **Cierre:** la limpieza (`trap EXIT`) añade `fin: salida N` también ante TERM o INT.
- **Prueba de interrupción:** TERM con la petición 11 en curso → salida 143 y 11 peticiones. El registro
  contiene la identidad A prevista y el cierre, sin secretos, y los temporales quedan borrados.
- **Qué no contiene:** tokens, claves ni UID. Lo comprueba la detección de fugas de cada caso.

### 4.6 R5 · Mensajes del servidor sin datos sensibles

- **Qué se oculta:**
  - literalmente: los valores de esta ejecución (UID, tokens y clave);
  - por patrón: `AIza…`, JWT `eyJ…`, `Bearer …`, `ya29.…`, correos y `accounts/…` o `users/…`;
  - los caracteres de control.
- **Orden:** primero se depura el mensaje **completo** y después se recorta a 240 caracteres.
- **Defecto evitado:** recortar antes podía partir un secreto y dejar un fragmento que ningún patrón
  reconociera. Se detectó al inyectar el token real del emulador, que es largo. No hubo fuga, porque el
  patrón del token cubría el fragmento, pero se corrigió el orden.
- **Prueba:** cada inyección 429, 5xx o `flip` devuelve un cuerpo «canario» con el UID y el token reales
  de la sesión, la clave, una clave con forma `AIza…` y un correo. Se exige:
  - **0 apariciones** de cada secreto y de su prefijo de 10 caracteres, en la salida y en el registro;
  - que el mensaje sí se muestre, depurado: `«uid»`, `«clave»` y `«correo»` visibles.

## 5. Cobertura y resultados con el script corregido

### 5.1 Nivel A · sin red ni emulador

| Bloque | Casos | Resultado |
| --- | --- | --- |
| A1 · `--remote` **real** con curl guionizado (identidad, posiciones 1–7 × 429/500/503/flip) + sin respuesta (1 y 3) + alta sin sesión (5) | 31 | ✅ 31/31 |
| A2 · `--mock` identidad: control + 18 posiciones × 4 + cuerpo vacío (5 y 16) | 75 | ✅ 75/75 |
| A2 · `--mock` denegación total: control + 11 posiciones × 4 + cuerpo vacío (5) | 46 | ✅ 46/46 |
| A3 · TERM con una petición en curso | 1 | ✅ 1/1 |
| A4 · Guarda de documentos: 1 sin datos personales y 6 con ruta o UID | 7 | ✅ 7/7 |
| **Total** | **160** | ✅ **160/160** en Git Bash (local y CI de Windows) y en bash 3.2 (CI de macOS) |

### 5.2 Nivel B · emulador (secuencias completas)

| Modo | Control | flip | 429 | 503 | 500 | Semánticas | Sin respuesta | Casos | Resultado |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Mensajería | 1 | 33 (todas) | 33 (todas) | 33 (todas) | 5 (1, 5, 20, 23, 33) | 7 | 1 | 113 | ✅ 113/113 (local y CI) |
| Identidad | 1 | 18 (todas) | — | — | — | 2 | — | 21 | ✅ 21/21 (local y CI) |
| Denegación total | 1 | 11 (todas) | — | — | — | — | — | 12 | ✅ 12/12 (local y CI) |

**Ampliaciones respecto a la propuesta:**
- 500 también en `--remote` y `--mock`;
- inyecciones semánticas en las dos altas anónimas, en la asociación, en la lectura del mensaje y en
  el listado de identidad;
- «sin respuesta» en el emulador y en `--remote`;
- la prueba de interrupción.

### 5.3 Regresión

| Batería | Resultado |
| --- | --- |
| `--self-test` | ✅ 13/13 |
| `test-smoke-guards.sh` (protecciones del script) | ✅ 16/16 (local y CI) |
| Humo `--emulator` mensajería / identidad / denegación total | ✅ 36/36 · 18/18 · 11/11 (CI); en el ensayo de reversión, 19/19 y 11/11 |
| Batería C0 (85), negativa C4 (81) y ensayo de reversión C4 | ✅ 85/85 · 81/81 · reversión superada (CI) |
| Ensayo de despliegue y comprobación de integridad | ✅ superados (CI) |
| `check-guardrails.sh` y `check-doc-privacy.sh` | ✅ (local y CI de macOS y Windows) |

## 6. R7 · Rutas personales y fragmentos de UID

| Archivo | Corrección |
| --- | --- |
| `docs/Q3-PROCEDURE-001-C5.md` (3 comandos) | Ruta del plist → `"$QSYM_PLIST"`, que se define solo en la sesión local |
| `docs/PROPOSAL-001-C5-PROCEDURE.md` | Igual |
| `docs/PLAN-001-F1-IDENTITY-PREVIEW.md` | Igual |
| `docs/REMOTE-SMOKE-RESULTS-F1.md` (2 líneas) | Fragmento de UID → «UID no publicado» |
| `docs/SPRINT-001-B3-REPORT.md` | Otro fragmento de UID, encontrado por la guarda → «UID no publicado» |
| `docs/Q3-PROCEDURE-001-C5.md` §1 | Ya no anuncia fragmentos de cuenta; describe el registro local |

**Guarda** (`check-doc-privacy.sh`), en la CI de macOS (dentro de los guardrails) y de Windows. Falla si
`docs/`, `ROADMAP.md` o `README.md` contienen:
- rutas de usuario de Windows, Git Bash, macOS o Linux, salvo las de los equipos de GitHub;
- fragmentos de UID tras «cuenta» o «UID»;
- tokens de 28 caracteres con minúsculas, mayúsculas y dígitos, la forma de un UID de Firebase.

No hay falsos positivos en el repositorio actual.

**Historial de git:** no se reescribió ni se forzó nada, como indicó LF’AZ. Los datos corregidos siguen
en commits anteriores del repositorio público.

## 7. Tiempos de ejecución

| Batería | Git Bash 5.3 (Windows, local) | CI macOS (bash 3.2) | CI Windows (Git Bash) |
| --- | --- | --- | --- |
| Nivel A | ≈ 45 min | 71 s | 439 s |
| Nivel B mensajería | 67 min | 127 s | — |
| Nivel B identidad | 8 min | 21 s | — |
| Nivel B denegación total | 3 min | ≈ 10 s | — |

**Comparación con el original en local:**
- El nivel B de mensajería tardó **61 min** con el original, porque cada caso recorre la secuencia entera.
- Con la corrección, cada caso se detiene en *k*.

**Por qué Windows es más lento:** en Git Bash cada proceso cuesta mucho más. Para reducirlo, la
depuración guarda los secretos en memoria en lugar de releer las cabeceras en cada línea.

## 8. Evidencia de CI

| Ejecución · commit | Resultado |
| --- | --- |
| **48458496729 · `16632ed`** | **Intento 2 en verde** en macOS y Windows |
| 48458496729 · intento 1 | Falló el paso 4 (pruebas de la app) por **I-1**: `identitySwitchInSameInstance` acabó en `outcomeUnknown` a los 12,7 s. El código de la app es idéntico; el commit solo cambia scripts y CI. Los pasos posteriores se omitieron |
| 48454643167 · `16fe03d` | Windows en verde (guarda de documentos y nivel A en Git Bash). En macOS falló el paso nuevo: bash 3.2 no analiza un `case` dentro de `<( … )` **en el arnés de pruebas** (no en el humo). Corregido en `16632ed` |

**Intento 2 de 48458496729, macOS** (Xcode 26.6, `/bin/bash` 3.2.57):

| Paso | Resultado |
| --- | --- |
| Guardrails, incluida la guarda de documentos | ✅ |
| App: unitarias e integración | ✅ 276 (218 + 58), interfaz 8/8 |
| Ensayo de despliegue y reversión; integridad | ✅ |
| C0–C4 | ✅ C0 85/85 · C4 81/81 · humo con la candidata 36/36 · reversión superada |
| **Q3 · Detención inmediata** (3 min 49 s) | ✅ nivel A 160/160 (71 s) · mensajería 113/113 (127 s) · identidad 21/21 (21 s) · denegación total 12/12 |

**Windows** (Git Bash 5.3): guarda de documentos ✅ · nivel A **160/160** (439 s).

Huellas SHA-256 de los artefactos de macOS: `985539a7…` y `5565f4b2…`. Son los registros de la CI y no
contienen secretos.

**Incidencias de las ejecuciones locales**, ninguna atribuible al script:

- **Primer barrido en el emulador, inválido:** los proxys de aislamiento también se aplicaban al
  reenvío hacia el emulador local, así que esos casos no llegaron al emulador. Se corrigió el arnés:
  solo el bucle local queda exento del proxy cerrado. Se repitió entero: original y corregido de §3 y §5.
- **Resumen final perdido en mensajería (salida 127):** el arnés se editó mientras se ejecutaba. Los 113
  casos ya habían pasado y la CI lo confirma con su resumen completo.

## 9. Pendiente y fuera de alcance

- **Q3:** sigue sin autorización. Su procedimiento ya refleja la detención inmediata, el total de 36,
  `"$QSYM_PLIST"` y el registro local ([Q3-PROCEDURE](Q3-PROCEDURE-001-C5.md)).
- **I-1 e I-2:** las investigaciones de los fallos intermitentes siguen pendientes, como requisito
  obligatorio antes de Q4 ([Q2-RESULTS](Q2-RESULTS-001-C5.md) §6).
  - **I-1 volvió a aparecer**, por segunda vez, en la CI 48458496729 · intento 1: la misma prueba y el
    mismo `outcomeUnknown`. Queda anotado en Q2-RESULTS §6.
- **Sin cambios en:**
  - Firebase: ninguna petición al proyecto real; reglas e índices intactos; Spark;
  - GitHub: protecciones intactas; sin etiquetas, builds ni distribuciones;
  - `APPLE_UPLOAD_ENABLED=false`;
  - historial de git: no se reescribió.
