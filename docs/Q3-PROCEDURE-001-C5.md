# Q3 · Procedimiento — humo remoto de las reglas 001-C (C5 de 001-C)

> **Estado:** **ejecutado** una vez el 2026-12-10 (06:35–06:37 UTC): 36/36, sin reversión ([resultados](Q3-RESULTS-001-C5.md)). Se conserva como referencia.
> **Ejecuta:** Claude, desde la estación Windows (Git Bash), con `scripts/remote/smoke-test.sh`.
> LF’AZ ejecuta la reversión en la consola si hiciera falta.
> **Destino único:** proyecto `lfaz-qsym-dev`, base de datos **(default)**. El script rechaza cualquier
> otro proyecto o bundle antes de enviar nada.
> **Reglas bajo prueba:** la candidata 001-C publicada en Q2 (2026-12-09 22:21 UTC,
> `8a4c51d9…1bbbe31f`; ver [resultados de Q2](Q2-RESULTS-001-C5.md)).
> **Precede a:** Q3b (protecciones de GitHub) y Q4 (build 0.2.0), que son otras autorizaciones.

## 1. Qué comprueba y qué deja

**Una sola ejecución** de:

```bash
bash scripts/remote/smoke-test.sh --remote "$QSYM_PLIST" --expect messaging
```

`QSYM_PLIST` se define solo en la sesión local de la estación, con la ruta privada del
`GoogleService-Info.plist`. Esa ruta no se escribe en ningún documento ni informe.

- **Red:** solo `firestore.googleapis.com` (proyecto `lfaz-qsym-dev`) e `identitytoolkit.googleapis.com`
  (alta anónima). Cada petición se valida contra esa lista antes de enviarse.
- **Credenciales:** solo la clave de API pública del plist y los tokens de las dos sesiones anónimas,
  en temporales privados que se borran al salir. Nada administrativo.
- **Residuo que queda (no se borra):** 2 cuentas anónimas, 2 identidades `@smoke_…`, 1 conversación
  entre ellas y 1 mensaje ficticio. El script imprime los QSym ID, los nombres y la conversación, que
  se registran en el informe. **Nunca** imprime UID, tokens ni claves, ni fragmentos de ellos.
- **Registro local para Q-R:** el script anota en `~/.qsym-smoke/` (privado y fuera del repositorio),
  **antes** de cada envío, la petición y las identidades, la conversación y los mensajes previstos.
  Lo cierra aunque la ejecución se interrumpa. No contiene tokens, claves ni UID, y no se publica.
- **Consumo estimado:** del orden de 30 lecturas y 10 escrituras, muy por debajo del 1 % de Spark.

## 2. Condiciones previas, todas obligatorias

1. **Autorización expresa de Q3** por LF’AZ.
2. **Reglas:** el historial de *Reglas* muestra como última publicación la de Q2 (22:21 UTC). Si hubo
   otra, no se ejecuta. Opcional y recomendado: QSym SHA-256 sobre el editor recargado =
   `9e6e4ac5…8284c6d2` (candidata sin salto final).
3. **Índice:** el compuesto `CICAgOjXh4EK` de `conversations` en **Habilitado**.
4. **Captura de *Firebase → Uso*** inmediatamente antes (no se publica).
5. **Reversión lista:** LF’AZ con *En mi iPhone/QSym-Q2* y QSym Recovery a mano (copias `.txt`), y
   disponible en la consola durante toda la ejecución.
6. **Estación (Claude):**
   - repositorio en el commit aprobado de la corrección de detención inmediata
     ([resultados](Q3-FAIL-FAST-RESULTS-001-C5.md)), o en uno posterior con CI en verde que no cambie
     `scripts/remote/smoke-test.sh` ni los archivos de reglas;
   - `bash scripts/remote/testing/test-smoke-fail-fast.sh --offline` en verde en la estación, y la
     batería completa en verde en la CI de ese commit;
   - `bash scripts/remote/smoke-test.sh --self-test` → **13 correctas, 0 fallidas** (sin red;
     comprobado el 2026-12-09);
   - el plist existe; su `PROJECT_ID` y `BUNDLE_ID` los comprueba el propio script.

## 3. Resultado esperado: 36 correctas, 0 fallidas

La última línea debe ser `Resultado: 36 correctas, 0 fallidas · <hora UTC>`, con el mismo total que
en el emulador de la CI. Son 33 peticiones y 3 comprobaciones sin petición. La corrección de detención
inmediata añadió una: la consulta de mensajes se comprueba ahora en **cada** dirección.

| Bloque | Comprobaciones | Código esperado |
| --- | --- | --- |
| Sin sesión: lectura y listado de perfiles, reserva y registro | 4 | 403 |
| Alta anónima en Firebase Auth | 1 | 200 |
| Regresión de identidad: perfil inexistente (404), listados y escritura parcial (403), registro atómico y búsqueda exacta (200), segundo registro rechazado y sin restos (400/403/409, 403, 404, 404), asociación intacta (200) | 11 | según la línea |
| Segunda alta anónima y registro de la identidad B | 2 | 200 |
| A lee la conversación antes de crearla → «no existe» | 1 | 404 |
| A abre la conversación (orden canónico, hora del servidor); B la lee | 2 | 200 |
| **Lista de A con el índice compuesto** (`array-contains` + `createdAt desc`) y la contiene | 2 | 200 · 1 |
| A envía un mensaje (ULID, transacción con precondición); B lo lee exacto | 2 | 200 |
| B consulta los mensajes, ascendente y descendente, y cada consulta devuelve 1 | 4 | 200 · 1 · 200 · 1 |
| Negativas: suplantación, edición, borrado del mensaje, borrado de la conversación, lectura sin sesión, conversación ajena, consulta de grupo | 7 | 403 |
| **Total** | **36** | |

La comprobación que solo puede hacerse contra el servidor real es la **lista con el índice compuesto**:
en el emulador no hay índices. Un `400` con `FAILED_PRECONDITION` en esa línea indica que el índice de
Q1 no está sirviendo.

## 4. Criterios de interrupción

**El script los aplica por sí mismo** ([resultados de la corrección](Q3-FAIL-FAST-RESULTS-001-C5.md)):

| Salida | Causa | Peticiones posteriores |
| --- | --- | --- |
| 6 | Primer resultado inesperado (❌), incluidos un acceso indebidamente autorizado y una respuesta semánticamente incorrecta | Ninguna |
| 7 | 429 (cuota) o 5xx (error del servidor) | Ninguna |
| 5 | Sin respuesta (000) | Ninguna |
| 2 · 4 | Plist, proyecto, bundle o destino rechazados | Ninguna (antes de enviar) |

En todos los casos imprime `DETENIDO`, depura el mensaje del servidor y cierra el registro local.

Además, se detiene la operación, no se relanza y se informa a LF’AZ si ocurre **cualquiera** de estos:

- Una línea **❌**, sea cual sea.
- Un código **000** (sin respuesta), **5xx** o **429** (cuota).
- Un **⛔** del script (destino, plist o protección) o una salida distinta de 0.
- Un total distinto de 36, o una línea final ausente.
- Cualquier dato o comportamiento inesperado, aunque las comprobaciones pasen.

**Sin reintentos automáticos.** Cada ejecución deja residuo nuevo; una segunda ejecución necesita el
visto bueno de LF’AZ.

**Qué se decide después de una interrupción:**

| Situación | Acción |
| --- | --- |
| Falla una negativa (un acceso que debía ser 403 se concede) | **Q-R inmediata** (§5.1). Es un fallo de seguridad |
| `FAILED_PRECONDITION` en la lista | Sin Q-R urgente: no hay exposición. Revisar el índice en la consola y proponer |
| 000, 5xx o 429 aislado, con todo lo demás correcto | Sin Q-R. Analizar y proponer; repetir solo con autorización |
| Falla una positiva de mensajería (abrir, enviar, leer) | Sin exposición, pero las reglas no sirven a la build: Q-R recomendada (§5.1) |
| Falla la regresión de identidad | **Q-R inmediata** (§5.1) |

## 5. Reversión (Q-R)

No se borra nada: la conversación y el mensaje de humo quedan guardados e inaccesibles.

### 5.1 Preferente: volver a las reglas de identidad (LF’AZ, desde el iPhone)

1. **QSym Recovery** con `QSym-identity.txt` → huella `e5bd7ff5…9df7c35d`.
2. En *Reglas*: Seleccionar todo → Pegar. Antes de publicar: Seleccionar todo → Copiar → QSym SHA-256 =
   `700d4aa1…f20ffb5d`; el editor llega a la línea 119 y no tiene los marcadores 001-C.
3. **Publicar.** Anotar la hora local y UTC y la entrada del historial.
4. Recargar → Seleccionar todo → Copiar → QSym SHA-256 = `700d4aa1…f20ffb5d`.
5. Verificación funcional (Claude), pasando la conversación de humo de Q3 para comprobar que queda
   inaccesible:
   ```bash
   QSYM_SMOKE_KNOWN_CONVERSATION="<conversación de Q3>" \
     bash scripts/remote/smoke-test.sh --remote "$QSYM_PLIST" --expect identity
   ```
   **Esperado: 19 correctas, 0 fallidas** (18 sin la variable). Deja una identidad de humo más
   como residuo; está incluida en la autorización de Q3 solo si LF’AZ lo confirma en ese momento.

### 5.2 Extrema: denegación total

Igual que 5.1 con `QSym-deny-all.txt` (`61a677f4…e00dbff5`, sin salto final `8e61ea81…19c32e3a`,
13 líneas) y la verificación:

```bash
QSYM_SMOKE_KNOWN_USERNAME="<identidad A de Q3, sin @>" \
  bash scripts/remote/smoke-test.sh --remote "$QSYM_PLIST" --expect deny-all
```

**Esperado: 12 correctas, 0 fallidas** (11 sin la variable). Con la denegación total, la app de los
iPhone no puede crear ni confirmar identidades (plan de despliegue §5.C).

## 6. Evidencia y entregable

- **Claude:** la salida completa del script, sin cabeceras ni tokens (el script nunca los imprime), con
  la hora UTC de inicio y fin; el residuo exacto; el commit y el resultado del `--self-test`.
- **LF’AZ:** *Uso* antes y después (solo valores); estado del índice; historial de *Reglas* sin
  publicaciones nuevas, salvo una Q-R.
- **Informe:** `docs/Q3-RESULTS-001-C5.md`, publicado en la rama con su CI, sin capturas con datos de la cuenta.

## 7. Fuera de Q3

- Q3b (protecciones de GitHub), Q4 (build, etiqueta `first-connection/v1`, TestFlight), Q5 y Q6.
- La investigación de los fallos intermitentes I-1 e I-2 ([Q2-RESULTS](Q2-RESULTS-001-C5.md) §6):
  obligatoria antes de Q4, con su propia autorización.
- Cambiar reglas (salvo Q-R), índices, Auth, App Check o el plan de facturación.
- Borrar el residuo de humo o cualquier otro dato.
- Reinstalar QSym en los iPhone. `APPLE_UPLOAD_ENABLED` sigue en `false`.
