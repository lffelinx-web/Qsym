# Propuesta · Detención inmediata del humo remoto (previa a Q3 de C5)

> **Estado:** **aprobada** por LF’AZ el 2026-12-09, con siete requisitos adicionales, e
> **implementada**: ver [resultados](Q3-FAIL-FAST-RESULTS-001-C5.md). Se conserva el texto original
> de la propuesta; las diferencias de la implementación constan en los resultados.
> **Origen:** revisión independiente de [Q3-PROCEDURE-001-C5.md](Q3-PROCEDURE-001-C5.md). El
> procedimiento promete detenerse ante cualquier resultado inesperado, pero el script no lo garantiza.
> **Q3:** sigue sin autorización.

## 1. Discrepancia confirmada

| Caso | Hoy en `smoke-test.sh` | Lo que exige Q3 §4 |
| --- | --- | --- |
| Código inesperado en una comprobación: un 200 donde se esperaba 403, un 404 donde se esperaba 200… | `check()` (l. 47–58) imprime ❌, suma `fail` y **continúa**. Las peticiones siguientes se envían | Detener sin enviar nada más |
| **429** o **5xx** | Se tratan como cualquier código: ❌ y **continúa** | Detener |
| Sin respuesta (`000`, red, DNS) | `http()` se detiene en la primera (salida 5) | Detener ✅ |
| Destino no permitido, plist o bundle ajeno, mezcla con simulado | Se detiene antes de enviar (salidas 2 y 4) | Detener ✅ |
| Fallo de una comprobación sin petición («la lista contiene la conversación», «devuelve 1 mensaje») | ❌ y continúa | Detener |
| Alta anónima sin `localId` | Se detiene (salida 1) | Detener ✅ |

**Consecuencia concreta:** si en Q3 una negativa devolviera 200, es decir un acceso indebidamente
autorizado, el script seguiría escribiendo con esa regla defectuosa hasta el final. Solo la salida
final distinta de 0 lo delataría.

## 2. Corrección propuesta

### 2.1 `check()`: detención al primer resultado inesperado

- Tras imprimir el ❌ y el motivo del servidor, el script imprime
  `⛔ Detenido en la comprobación N («descripción»). No se envía ninguna petición más.` y
  `Resultado: P correctas, 1 fallida · DETENIDO · <hora UTC>`, y termina con la **salida 6**.
- La limpieza de temporales (`trap … EXIT`) se conserva: `exit` la ejecuta igual.
- Se aplica a **todos los modos que envían peticiones**: `--remote`, `--emulator` y `--mock`. No hay
  variable ni opción para desactivarla, así que ningún entorno heredado puede rebajar el modo remoto.
- `--self-test` no envía peticiones y sigue listando todas sus comprobaciones. La detención se activa
  justo después de fijar el modo, antes de la primera petición.
- Las comprobaciones sin petición usan el mismo `check()` y quedan cubiertas igual.

### 2.2 `http()`: 429 y 5xx se detienen en el acto

- Tras recibir el código, si es **429** o **5xx**, `http()` deja el motivo en `$WORK/stop` con
  `stop_from_subshell`: «Respuesta 503 de firestore.googleapis.com: cuota o error del servidor».
  Sale con la **salida 7**.
- Es una defensa en profundidad: aunque el código no llegase a `check()` (por ejemplo, porque se
  guarda en una variable y se procesa antes), el archivo `stop` ya existe. La primera línea de
  `http()` (`[[ -f "$WORK/stop" ]] && exit 4`) impide cualquier petición posterior, y el siguiente
  `check()` termina el script con el motivo guardado.
- 429 y 5xx no son un resultado esperado en ninguna comprobación, así que ningún total cambia.

### 2.3 Códigos de salida resultantes

| Salida | Significado | Cambio |
| --- | --- | --- |
| 0 | Todas correctas | — |
| 2 | Uso incorrecto, plist o bundle ajeno, mezcla con simulado | — |
| 3 | Transporte simulado ausente o mudo | — |
| 4 | Protección de destino | — |
| 5 | Sin respuesta | — |
| **6** | **Primer resultado inesperado** | Nuevo; sustituye al 1 de «fallos acumulados» |
| **7** | **429 o 5xx** | Nuevo |
| 1 | Alta anónima sin sesión | — |

### 2.4 Sin datos de la cuenta en la salida

- Se eliminan los fragmentos `(cuenta ${UID_:0:6}…)` y `(cuenta ${UID2:0:6}…)` de las líneas 253 y 328.
- Se siguen imprimiendo el QSym ID y el `@smoke_…` de cada identidad de humo y el ID de la
  conversación, porque los necesita la verificación de una reversión.
- Ningún UID, token ni clave llega a la salida (ya hoy no se imprimen tokens).

### 2.5 Lo que se conserva sin cambios

- Lista de destinos permitidos, rechazo de proyecto y bundle ajenos, temporales privados con
  `umask 077`, cabeceras desde archivo, prohibición de `QSYM_SMOKE_MOCK` en remoto y transporte
  simulado marcado.
- Las 35, 18 (19) y 11 (12) comprobaciones de cada modo, con los mismos códigos esperados.
- Las baterías C0 (85) y C4 (81), el ensayo de reversión y las 16 protecciones de
  `test-smoke-guards.sh`. Todas esperan 0 fallos, así que la detención no altera su resultado en verde.

## 3. Pruebas que lo demuestran

Archivo nuevo, `scripts/remote/testing/test-smoke-fail-fast.sh`, que la CI ejecuta junto a
`test-smoke-guards.sh`. Mantiene el mismo aislamiento de red que esas pruebas:
- un `curl` trampa primero en el `PATH`;
- proxys hacia `127.0.0.1:9`;
- destinos `.invalid` o del bucle local.

Ningún caso puede alcanzar Google.

**Criterio común:** el transporte registra cada petición. En cada caso se exige:

1. Salida 6 o 7, según el caso.
2. **Número de peticiones registradas = posición de la inyección**, de modo que **0 peticiones
   posteriores**.
3. Ninguna línea ✅ después del ❌.
4. La línea `DETENIDO` presente.
5. Ningún token, clave ni UID en la salida.
6. Temporales borrados.

### 3.1 Nivel A · Sin red ni emulador (también en Windows)

- **Modo remoto real con transporte guionizado.** Un `curl` falso, que nunca conecta, responde según
  un guion por posición, con el cuerpo del alta anónima ficticio. El plist es ficticio
  (`FAKE_KEY_NOT_REAL`, `lfaz-qsym-dev`, `com.lfaz.qsym`). Así se ejerce el modo `--remote` en sí,
  con su lista de destinos.
  - **429** en la 1.ª petición → salida 7, 1 petición.
  - **503** en la 3.ª → salida 7, 3 peticiones.
  - **500** en el alta anónima (5.ª) → salida 7, 5 peticiones.
  - **200 en lugar de 403** («sin sesión: listado de perfiles», 2.ª) → salida 6, 2 peticiones.
  - **200 en lugar de 403** con sesión («listado de perfiles», 7.ª) → salida 6, 7 peticiones.
  - **404 en lugar de 200** → salida 6.
  - Sin respuesta → salida 5, 1 petición (comportamiento actual, ahora con la cuenta de peticiones).
- **`mock-transport.sh` ampliado** con `QSYM_MOCK_INJECT_AT` y `QSYM_MOCK_INJECT`
  (`429`, `500`, `503`, `flip`). Cubre todas las posiciones de `--mock --expect identity` y
  `--expect deny-all`.

### 3.2 Nivel B · Secuencias completas contra el emulador (CI macOS)

El modo `--remote` solo se puede recorrer entero contra el servidor real. Por eso la secuencia
completa de mensajería se demuestra con `--emulator`, que comparte `check()` y `http()`.

- **Inyector.** Un envoltorio llamado `curl`, primero en el `PATH`, reenvía al `curl` real solo
  hacia `127.0.0.1`. En la posición *k* sustituye la respuesta:
  - `429`, `500` o `503`: no reenvía.
  - `flip`: reenvía y cambia el código. 403 → 200 representa el acceso indebido; cualquier otro
    código pasa a 403.
  - `emptybody`: 200 con cuerpo vacío. Sirve para las comprobaciones sin petición.
- **Barrido:**

  | Inyección | Posiciones | Modos |
  | --- | --- | --- |
  | `flip` | **todas** | `messaging` (35), `identity` (18), `deny-all` (11) |
  | `429` y `503` | **todas** | `messaging` |
  | `500` | 1.ª, alta anónima, apertura de la conversación, envío y última | `messaging` |
  | `emptybody` | lista de conversaciones y consulta de mensajes | `messaging` |

  El orden es de ~200 ejecuciones cortas. El tiempo real se medirá en la primera CI. Si excede unos
  minutos, se propondrá reducir el barrido de 429/503 a posiciones representativas, nunca el de `flip`.
- **Control:** la misma batería sin inyección da 35/35, 18/18 y 11/11, con 0 ❌.

## 4. Documentos: rutas personales y fragmentos de UID

**Hallazgos en la rama:**

| Archivo | Contenido | Propuesta |
| --- | --- | --- |
| `docs/Q3-PROCEDURE-001-C5.md` (l. 17, 107, 119) | Ruta del plist con el usuario de Windows | `"$QSYM_PLIST"`, una variable que se define solo en la sesión local |
| `docs/PROPOSAL-001-C5-PROCEDURE.md` (l. 55) | La misma ruta | Igual |
| `docs/PLAN-001-F1-IDENTITY-PREVIEW.md` (l. 49) | La misma ruta | Igual |
| `docs/REMOTE-SMOKE-RESULTS-F1.md` (l. 69, 72) | Inicio del UID de la cuenta anónima de humo de F1 | «UID de la cuenta anónima (no se publica)» |
| `docs/Q3-PROCEDURE-001-C5.md` §1 | Anuncia que se registrarán 6 caracteres de cada cuenta | Solo QSym ID, `@smoke_…` y conversación |

**Además:**

- **Regla de redacción para los informes de C5:** no publicar rutas personales ni fragmentos de UID.
- **Guarda en la CI:** se añade a la comprobación de documentación existente. Falla si `docs/` o
  `ROADMAP.md` contienen:
  - `/c/Users/<nombre>` o `C:\Users\<nombre>`;
  - un fragmento de UID tras «cuenta» o «UID» (los 6 primeros caracteres seguidos de «…»);
  - un UID con forma de Firebase.

  Las rutas de los equipos de GitHub (`/Users/runner/…`) de las evidencias de F0 no son personales
  y quedan fuera de la guarda.

**Límite que hay que decidir:** el repositorio es **público**. Corregir los archivos no borra esos
datos del historial de git. Reescribir el historial exigiría forzar la rama y no lo propongo: los
datos son el nombre de usuario de Windows y 6 caracteres de una cuenta anónima de pruebas. Queda a
decisión de LF’AZ.

## 5. Cambios en Q3-PROCEDURE tras implementar

1. **§4:** el script detiene la operación ante el primer resultado inesperado (salida 6) y ante
   429 o 5xx (salida 7), y la tabla de códigos de salida se añade al procedimiento.
2. **Requisito nuevo en §2:** `test-smoke-fail-fast.sh` en verde en la CI del commit aprobado, y
   ejecutado en local el nivel A.
3. **Comandos** con `"$QSYM_PLIST"` y residuo sin fragmentos de UID.

## 6. Orden de implementación (cuando se apruebe)

1. Ampliar `mock-transport.sh` y escribir `test-smoke-fail-fast.sh`. Primero se prueba contra el
   script **actual**, que debe **fallar**, para demostrar que la prueba detecta la discrepancia.
2. Modificar `check()`, `http()` y las dos líneas de residuo de `smoke-test.sh`.
3. Ejecutar el nivel A en local y comprobar que las baterías existentes siguen igual.
4. Conectar la prueba a la CI y añadir la guarda de documentación.
5. Corregir los documentos de §4 y actualizar Q3-PROCEDURE.
6. Un solo commit en `sprint/001-c-first-connection`, con su CI en verde. Después, informe y espera
   de la autorización de Q3.

Nada de esto toca reglas, índices, Firebase, protecciones de GitHub, etiquetas ni builds.
`APPLE_UPLOAD_ENABLED` sigue en `false`.
