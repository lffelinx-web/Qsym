# Informe del Sprint 001-B4.0 — Prototipo de capacidades de reglas (emulador)

> **Alcance:** prototipo aislado en Firebase Emulator Suite (`demo-qsym-b4`), en `prototypes/b4/`. **No modifica las reglas del producto**: la CI comprueba en cada ejecución que `firebase/firestore.rules` mantiene la huella aprobada `e5bd7ff5…c35d`. No se ha desplegado nada ni se ha contactado ningún proyecto remoto.

Evidencia: workflow `B4.0 prototipo (emulador)`, [ejecución 47703104248](https://github.com/lffelinx-web/Qsym/actions/runs/47703104248) sobre `07891f9`.

- **Resultado:** 11 de 11 pruebas (`node:test`, sin dependencias npm).
- **Entorno:** Linux, Java 21 y firebase-tools 15.38.1.
- **Artefacto:** `qsym-b4-prototype-47703104248` con el registro completo.

## 1. Capacidades verificadas

| # | Capacidad | Resultado observado | Consecuencia para el diseño |
| --- | --- | --- | --- |
| C1 | `hashing.sha256` en las reglas de Firestore | Huella correcta → 200, incorrecta → 403 | **Disponible.** El plan B del §5.3 de la propuesta (la huella como credencial) **se descarta** |
| C2 | `get()` dentro de las reglas lee documentos ilegibles para el cliente | Lectura directa → 403; regla que lo consulta → 200 | `owners`, `linkKeys` y `privacy` pueden ser ilegibles para terceros y aun así alimentar las reglas |
| C3 | `request.query.limit` | `limit` 20 → 200 (20 documentos); 21 → 403; sin `limit` → 403 | El directorio puede imponer páginas de 20 como máximo |
| C4 | Accesos `get()`/`exists()` | 10 por operación → 200, 11 → 403. Lote de 20 → 200, de 30 → 403 | **Presupuesto efectivo:** 10 por operación y 20 por lote. El canje de clave usa 5, dentro del límite |
| C5 | Canje de clave verificado por las reglas | Prueba errónea → 403; destinatario ajeno → 403; secreto dentro de la solicitud → 403; válido → 200 | Funciona sin backend. El destinatario es obligatorio |
| C6 | Caducidad y revocación con `request.time` | Caducada → 403, revocada → 403 | Las claves de 7 días se aplican en el servidor |
| C7 | Atomicidad de canjes concurrentes | Clave de 1 uso con 10 canjes simultáneos → **1** éxito (`uses=1`; los demás 409/403). De 3 usos → **3** (`uses=3`) | El uso único y el máximo de usos se respetan bajo concurrencia **en el emulador** |
| C8 | Proyecciones obsoletas | Pasar a privado sin borrar `cards` y `lookup` → 403. Borrándolas en el mismo lote → 200. Después, 404/404. Republicar en privado → 403 | Las reglas impiden dejar datos públicos huérfanos |
| C9 | Reserva de nombres y flujo transaccional actual | **Ilegible:** la lectura dentro de la transacción → **403**, el flujo actual se rompe. **Solo existencia:** transacción ocupado → 200 (0 campos), libre → 404 y commit 200. **Duplicado con precondición** → **409 ALREADY_EXISTS** en ambas variantes | Ver el §3.4 |
| C10 | Límite de frecuencia por uid | 1.ª solicitud → 200; 2.ª en menos de 10 s → 403; **otra sesión anónima → 200** (elusión). 20 de 20 sesiones anónimas creadas en ráfaga en el emulador | El límite por uid funciona, pero **se elude** creando sesiones anónimas. Ver el §4 |

## 2. Diseño del canje sin persistir el secreto en las solicitudes

Corrección de LF’AZ: «No persistir el secreto original de vinculación en documentos de solicitudes». El prototipo lo cumple así:

```
Lote del canjeante (atómico):
  1. linkKeys/{keyId}.uses += 1                       ← la regla exige el +1 exacto, sin otros cambios
  2. redemptions/{keyId}_{uid} = {keyId, proof, target, by}
       · la regla calcula sha256("qsym-link-v1:" + keyId + ":" + proof) y lo compara con la huella de la clave
       · ilegible para TODOS (canjeante, propietario y terceros: 403)
  3. linkRequests/{keyId}_{uid} = {fromUid, to, via:'key', keyId, createdAt}
       · la regla PROHÍBE cualquier campo «proof»: incluir el secreto → 403
Inmediatamente después, el canjeante borra redemptions/{keyId}_{uid} (comprobado: 200, y queda 404).
```

| Garantía | Estado |
| --- | --- |
| El secreto no está en la solicitud ni en la clave | ✅ Comprobado (C5) |
| Nadie puede leer el secreto a través de las reglas | ✅ La redención es ilegible para todos |
| La huella **no** es una credencial | ✅ La regla calcula la huella del secreto presentado. Conocer la huella no sirve para canjear |
| El secreto **nunca** se almacena | ⚠️ **No se puede cumplir en Spark.** El secreto viaja en una escritura y queda en `redemptions` hasta que el canjeante la borra, normalmente milisegundos después. Mientras tanto solo lo podría ver quien tenga acceso administrativo a la base de datos. Con un solo uso, ese secreto ya está consumido. Si el borrado falla, el propietario lo limpia al aceptar o rechazar. Solo un backend de confianza (por ejemplo, una Cloud Function que valide y descarte el secreto) evita esta persistencia breve |

**Perfiles privados:** el canje exige el QSym ID del destinatario y que coincida con el propietario de la clave. Un destinatario ajeno da 403 (C5). El QR propuesto lleva ambos: `qsym://link/<QSymID>/<clave>`.

## 3. Respuesta a las correcciones arquitectónicas

### 3.1 Secreto en las solicitudes
Resuelto con `redemptions` ilegible y borrada a continuación (§2). Queda declarada la persistencia breve que Spark no puede evitar.

### 3.2 Huella como credencial reutilizable
Descartado. Con `hashing.sha256` disponible (C1), la huella solo la lee el propietario y no basta para canjear.

### 3.3 Atomicidad y proyecciones obsoletas
Comprobadas en el emulador (C7 y C8).

**Lo que falta verificar:** el comportamiento ante concurrencia del servicio real. Se comprobará en el remoto, con autorización, cuando las reglas de B4 estén listas. Es la misma semántica documentada (escrituras serializadas por documento con contención), pero el emulador no la garantiza.

### 3.4 Reserva privada de nombres y transacciones existentes
**Hallazgo (C9):** si `usernames` fuera totalmente ilegible, la transacción actual de la app (`FirebaseIdentityRepository`, que lee la reserva antes de crearla) fallaría con **permiso denegado**.

| Opción | Compatibilidad | Exposición |
| --- | --- | --- |
| **A. Solo existencia** (recomendada): la reserva no tiene campos y la correspondencia vive en `owners`/`lookup` | **Sin cambios** en la transacción actual. Comprobado: ocupado → 200, libre → 404 y commit 200 | Revela solo si un nombre está ocupado. Ya lo revela el registro: es inherente a la unicidad |
| B. Ilegible + crear con precondición | Requiere cambiar la transacción: escribir sin leer y traducir `ALREADY_EXISTS` (409, comprobado) a «nombre ocupado» | La misma en la práctica, porque el error del registro revela la ocupación |

Con A, la búsqueda de perfiles privados sigue siendo imposible: la reserva no dice a quién pertenece el nombre y `lookup` no existe para privados.

### 3.5 Límites efectivos y automatización con cuentas anónimas
- **Presupuesto de accesos:** 10 por operación y 20 por lote (C4).
- **Consultas:** acotables con `request.query.limit` (C3).
- **Automatización:** el límite por uid funciona, pero se elude con una sesión anónima nueva (C10). Firebase Auth en producción limita las altas por IP. Esa cifra **no se puede verificar en el emulador** y no se ha medido en remoto (pruebas remotas no autorizadas).

## 4. Garantías que **no** pueden cumplirse en Spark (declaración explícita)

| Garantía | Por qué no | Alternativa |
| --- | --- | --- |
| El secreto de vinculación nunca se almacena, ni siquiera brevemente | Las reglas solo validan datos escritos en documentos | Backend de confianza (Cloud Functions: Blaze) |
| Límite de frecuencia por persona o dispositivo | Cada sesión anónima es un uid nuevo (C10). Las reglas no ven la IP | App Check (compatible con Spark, pendiente de decisión) o un backend |
| Límite por IP con cifras conocidas | El límite de altas anónimas lo gestiona Google y no es configurable en Spark | Backend o Identity Platform (Blaze) |
| Huella con secreto del servidor (*pepper*) | Las reglas no guardan secretos | Backend |
| Limpieza programada (claves caducadas, solicitudes antiguas) | No hay tareas programadas | TTL de Firestore (disponibilidad en Spark por confirmar en la consola) o limpieza oportunista por el cliente |
| Concurrencia idéntica a producción | El emulador no es el servicio real | Prueba remota autorizada |

## 5. Lo que este sprint no hace

- No cambia las reglas del producto, el código de la app ni el proyecto remoto.
- No implementa el 001-B4: el prototipo es una prueba de capacidades, no el modelo final.
- No activa Blaze ni App Check.

## 6. Resolución de LF’AZ y alternativas (análisis; nada implementado)

LF’AZ acepta el prototipo como experimental. **No aprueba** el almacenamiento temporal del secreto en Firestore como solución definitiva. Una interrupción de la red o del proceso entre el canje y el borrado dejaría el documento `redemptions` con el secreto original.

### 6.1 Alternativas sin persistir el secreto original

| # | Alternativa | Qué se almacena | Interrupción antes del borrado | Spark | Valoración |
| --- | --- | --- | --- | --- | --- |
| A | **Backend de confianza: Cloud Function invocable** `redeemLinkKey` | Nada del secreto. La función recibe el secreto por TLS, comprueba `HMAC(pepper, keyId‖secreto)` y escribe la solicitud con Admin SDK. Las reglas prohíben a los clientes escribir en `linkRequests` con `via:'key'` | Sin efecto: no hay nada que borrar | **No** (Blaze) | **Recomendada** para producción: cumple todos los requisitos y añade límite de frecuencia y App Check en el servidor |
| B | Backend externo (Cloud Run fuera de Firebase, Cloudflare Workers…) con credencial de servicio | Igual que A | Igual que A | Parcial: Firestore en Spark, pero el backend aparte necesita una credencial administrativa fuera del repositorio | Viable, aunque añade una credencial de servicio que hay que custodiar. Peor que A en simplicidad y auditoría |
| C | **Solo Spark: prueba derivada de un solo uso.** La clave guarda `v = SHA-256(SHA-256("qsym-link-v1:"‖keyId‖secreto))`. El canjeante envía `p = SHA-256("qsym-link-v1:"‖keyId‖secreto)` y la regla comprueba `SHA-256(p) == v` (C1). Todas las claves son de un solo uso, y el canje las consume en el mismo lote (C5, C7) | `p`: **no es el secreto original**. Queda en un documento ilegible, y cuando se escribe la clave ya está consumida, así que `p` no sirve para nada | El `p` que queda es una prueba gastada y no revela el secreto (resistencia a preimagen). Borrarlo es higiene, no seguridad | **Sí** | Opción **interina** viable. Límites: no admite claves de varios usos (requiere A o B), y el canje sigue sin límite por dispositivo |

La opción C cumple literalmente «sin persistencia del secreto original» y elimina el riesgo de la interrupción, porque lo que pueda quedar ya no tiene valor. **No** cumple:

- las claves de varios usos;
- la protección frente a quien lea la base de datos con privilegios **antes** del canje. Esa persona ve `v`, del que no puede obtener `p` sin el secreto.

**Propuesta para decidir en B4.3:** C para la vista previa interna en Spark (claves de un uso), y A cuando LF’AZ decida sobre Blaze y App Check, antes de cualquier distribución pública. Ninguna de las dos se implementa sin aprobación.

### 6.2 Reserva de nombres: solo disponibilidad

Requisito de LF’AZ: la reserva solo puede revelar si un nombre está disponible, nunca el QSym ID ni información del propietario privado.

| Variante | Qué revela una lectura de `usernames/{nombre}` | Compatible con la transacción actual | Cumple |
| --- | --- | --- | --- |
| Actual (001-B2) | El documento contiene `qsymId` | Sí | **No**: revela el QSym ID |
| «Solo existencia» (C9) | 200 sin campos (ocupado) o 404 (libre) | **Sí**, sin cambiar el código | **Sí** |
| Ilegible + precondición (C9) | 403 siempre. Al crear, 409 si está ocupado | No: hay que cambiar la transacción | **Sí** |

**Recomendación:** «solo existencia». El documento de reserva no tiene **ningún campo**, y una regla impone `request.resource.data.keys().size() == 0`. La correspondencia con el QSym ID pasa a `owners` y a `lookup` (`lookup` solo existe para perfiles públicos o no listados). Se implementaría en B4.1 junto con la migración, que sí cambia las reglas del producto y requiere aprobación.
