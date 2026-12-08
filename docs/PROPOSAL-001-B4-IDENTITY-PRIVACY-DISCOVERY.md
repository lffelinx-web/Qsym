# Propuesta arquitectónica: Sprint 001-B4 — Identity, Privacy & Discovery

> **Estado: PROPUESTA, pendiente de aprobación.** No se ha modificado la implementación, ni las reglas, ni el proyecto remoto. Base: commit `96cb3dc` (001-B3 aprobado). Las afirmaciones marcadas **[verificar en B4.0]** dependen de capacidades del lenguaje de reglas o de cuotas de Firebase que se comprobarán en el emulador antes de comprometer el diseño.

QSym pasa a ser una plataforma de **identidad digital, privacidad, vinculación y comunicación**. Esta propuesta cubre la identidad y el descubrimiento. La mensajería sigue fuera de alcance.

## 0. Principios

1. **La privacidad la impone el servidor.** Lo que un usuario no debe ver no se le entrega:
   - las reglas de Firestore deciden qué documentos puede leer cada solicitante;
   - la interfaz nunca filtra datos que ya ha recibido.
2. **Firestore no oculta campos sueltos.** Una regla autoriza o deniega la lectura de un documento entero. Por eso cada audiencia tiene **su propio documento**, con solo los campos que esa audiencia puede ver (§3).
3. **Mínimo dato y mínima exposición.**
   - El valor por defecto es **no listado**.
   - Los campos opcionales empiezan vacíos, y su visibilidad por defecto es la más restrictiva razonable.
4. **Ningún secreto legible.**
   - Las claves de vinculación nunca se guardan en claro.
   - Lo que se guarda (identificador y huella) solo lo lee su propietario (§5).
5. **Spark primero, sin engañarse.** Lo que solo un backend de confianza puede garantizar se declara como límite, con su alternativa (§8). No se sustituye por controles de interfaz.

## 1. Requisitos conceptuales y su traducción

| Requisito aprobado | Traducción técnica |
| --- | --- |
| Nombre personal obligatorio | `givenName`, de 1 a 40 grafemas y como máximo 160 bytes, con la política Unicode del 001-B3 (bidi, Cc y espacios). Validado en el cliente **y** en las reglas |
| Apellidos opcionales | `familyName`, opcional, con la misma política |
| Nombre de usuario único | Sin cambios: reserva `usernames/{username}` creada en una transacción. Pasa a ser **privada** (§3) |
| QSym ID permanente | Sin cambios: 80 bits aleatorios, inmutable (`accounts/{uid}` nunca cambia) |
| Foto y biografía opcionales | `bio` de hasta 160 grafemas. Foto: miniatura en Firestore en Spark (§8.2) |
| Tres modalidades: público, no listado y privado | `visibility ∈ {public, unlisted, private}` en la configuración del propietario. Las reglas la aplican al publicar las proyecciones (§3.2) |
| No listado por defecto | Valor inicial al crear la identidad y al migrar las existentes. Coincide con el comportamiento actual (búsqueda exacta) |
| Claves de vinculación para perfiles privados | `linkKeys/{keyId}` con huella del secreto, caducidad, usos máximos y revocación (§5) |
| Claves revocables, temporales y de un solo uso | Campos `revoked`, `expiresAt` y `maxUses`/`uses`, comprobados por las reglas con `request.time` y transacciones |
| Directorio de perfiles públicos | `directory/{qsymId}`, solo para perfiles públicos, con consultas acotadas (§6) |
| Permisos individuales de privacidad | Matriz por campo: `nadie`, `vinculados` o `cualquiera` (§3.3) |
| Solicitudes de vinculación aceptadas por el destinatario | `linkRequests/{requestId}`. El vínculo `links/{pairId}` solo lo crea el destinatario (§4.3) |
| Bloqueo de usuarios | `blocks/{ownerUid}/blocked/{qsymId}`, privado del que bloquea y consultado por las reglas (§4.4) |

## 2. Modelo de datos ampliado

Notación: **P** = propietario (`request.auth.uid` asociado), **V** = vinculado con P, **S** = cualquier sesión (anónima incluida), **—** = nadie.

| Colección | Clave | Contenido | Lectura | Escritura |
| --- | --- | --- | --- | --- |
| `accounts/{uid}` *(existe)* | uid | `qsymId`, `createdAt` | P | Solo creación, inmutable |
| `usernames/{username}` *(existe)* | username | `qsymId` | **— (cambia: hoy S puede leerla)** | Creación y liberación por P en una transacción |
| `owners/{qsymId}` *(nueva)* | QSym ID | `uid`, `visibility`, `schemaVersion` | P, y las reglas mediante `get()` | P |
| `privacy/{qsymId}` *(nueva)* | QSym ID | Configuración completa: visibilidad, matriz por campo y quién puede enviar solicitudes | P | P |
| `privateProfiles/{qsymId}` *(nueva)* | QSym ID | Todos los campos del perfil (copia maestra) | P | P |
| `cards/{qsymId}` *(sustituye a `profiles`)* | QSym ID | **Tarjeta pública:** solo los campos con permiso `cualquiera`. Siempre `username` | S, si no es privado | P, validada contra `privacy` |
| `linkedCards/{qsymId}` *(nueva)* | QSym ID | Campos con permiso `vinculados` o `cualquiera` | V y P | P, validada contra `privacy` |
| `lookup/{username}` *(nueva)* | username | `qsymId` (búsqueda exacta) | S, si no es privado | P (existe solo si la visibilidad no es privada) |
| `directory/{qsymId}` *(nueva)* | QSym ID | `username`, `searchKey`, campos de la tarjeta | S, con lista acotada | P (existe solo si es público) |
| `linkKeys/{keyId}` *(nueva)* | 64 bits aleatorios | `ownerQsymId`, `secretHash`, `expiresAt`, `maxUses`, `uses`, `revoked`, `createdAt` | P | P crea y revoca. El canjeante solo incrementa `uses` (§5) |
| `linkRequests/{requestId}` *(nueva)* | aleatorio | `from`, `to`, `via` (`request`/`key`), `keyId?`, `status`, `createdAt` | Emisor y destinatario | Emisor crea y cancela. Destinatario acepta o rechaza |
| `links/{pairId}` *(nueva)* | `min(a,b)_max(a,b)` | `members` [a, b], `createdAt` | Miembros | Destinatario al aceptar, o canje de clave. Cualquiera de los dos borra |
| `blocks/{uid}/blocked/{qsymId}` *(nueva)* | — | `createdAt` | P | P |
| `throttle/{uid}` *(nueva)* | uid | Contadores y ventanas (§7) | P | Solo en el mismo lote que la acción limitada |

**Por qué `owners/{qsymId}`:** las reglas necesitan saber a qué uid pertenece un QSym ID y cuál es su visibilidad sin exponer la asociación. `get()` dentro de las reglas no está sujeto a las reglas de lectura, así que puede consultarla aunque nadie más pueda **[verificar en B4.0]**.

**Coste:** cada `get()` de una regla cuenta como una lectura, con un máximo de 10 por solicitud simple y 20 por lote. El diseño se ajusta a 3–6 por operación (§9).

## 3. Separación de datos públicos, privados y restringidos

### 3.1 Proyecciones

```
privateProfiles/{id}   ← copia maestra (solo P)
        │  el cliente de P publica, en el MISMO lote:
        ├─► linkedCards/{id}  campos ∈ {vinculados, cualquiera}      (V)
        ├─► cards/{id}        campos ∈ {cualquiera}                  (S, salvo privado)
        ├─► lookup/{username} solo si no es privado                  (S)
        └─► directory/{id}    solo si es público                     (S, lista acotada)
```

Las reglas validan cada proyección con `getAfter(privacy/{id})` y `getAfter(privateProfiles/{id})`:

- **Un campo no autorizado no puede aparecer.** Ejemplo: `familyName` está en `cards` solo si el permiso de `familyName` es `cualquiera`. Si no, la escritura se rechaza.
- **El valor debe ser idéntico** al de la copia maestra. Así no se publica un nombre distinto del verdadero.
- **Las proyecciones deben existir o no según la visibilidad.** Un cambio de visibilidad que deje un `directory/{id}` huérfano se rechaza: el lote tiene que borrarlo.

Así la privacidad no depende de que el cliente «se porte bien». Un cliente modificado que intente publicar de más es rechazado por el servidor.

### 3.2 Modalidades de visibilidad

| | Público | No listado *(predeterminado)* | Privado |
| --- | --- | --- | --- |
| Aparece en el directorio | Sí | No | No |
| Búsqueda exacta por @usuario o QSym ID | Sí | Sí | **No** (resultado idéntico a «no existe») |
| Tarjeta pública (`cards`) | Sí | Sí | No existe |
| Cómo vincularse | Solicitud | Solicitud | **Solo con una clave** |
| Datos para vinculados (`linkedCards`) | Sí | Sí | Sí |

### 3.3 Permisos individuales

Cada campo opcional tiene un permiso: `nadie`, `vinculados` o `cualquiera`.

| Campo | Por defecto propuesto | Notas |
| --- | --- | --- |
| `username` | Siempre `cualquiera` (si no es privado) | Es el identificador de búsqueda |
| `givenName` | `cualquiera` | Obligatorio, pero se puede restringir a `vinculados`. En ese caso la tarjeta pública solo muestra @usuario |
| `familyName` | `vinculados` | |
| `photo` | `vinculados` | |
| `bio` | `cualquiera` | |
| Quién puede enviar solicitudes | `cualquiera` | O `nadie`, que solo admite claves |

**Decisión de LF’AZ:** los valores por defecto de esta tabla (§12).

## 4. Nuevas reglas de autorización (resumen)

### 4.1 Identidades de las reglas

```
function me() { return get(/databases/$(db)/documents/accounts/$(request.auth.uid)).data.qsymId; }
function ownerOf(id) { return get(/databases/$(db)/documents/owners/$(id)).data.uid; }
function linked(a, b) { return exists(/databases/$(db)/documents/links/$(pairId(a, b))); }
function blocked(byId, whoId) { return exists(/databases/$(db)/documents/blocks/$(ownerOf(byId))/blocked/$(whoId)); }
```

### 4.2 Lecturas

- `cards/{id}`: lectura con sesión. El documento solo existe si no es privado. Las listas están denegadas.
- `linkedCards/{id}`: lectura si `me() == id` o `linked(me(), id)`, y además `!blocked(id, me())`.
- `directory`: lista con `request.query.limit <= 20` y orden por `searchKey` **[verificar en B4.0]**. `get` libre.
- `lookup/{username}`: `get` con sesión y lista denegada.
- `usernames`: ninguna lectura. La unicidad se sigue garantizando en la transacción de creación.

### 4.3 Solicitudes y vínculos

- **Crear una solicitud** (`from = me()`) exige:
  - el destino no es privado;
  - su configuración admite solicitudes;
  - no hay bloqueo en ninguno de los dos sentidos;
  - no hay vínculo ni solicitud pendiente;
  - el límite de frecuencia lo permite (§7).
- **Aceptar:** solo el destinatario. En el mismo lote cambia el estado a `accepted` y crea `links/{pairId}`. La regla de `links` exige `getAfter(linkRequests/{rid}).status == 'accepted'` y que el que escribe sea `to`.
- **Rechazar o cancelar:** el destinatario rechaza y el emisor cancela. No se notifica el motivo.
- **Desvincular:** cualquiera de los dos borra `links/{pairId}`.

### 4.4 Bloqueo

- Solo el que bloquea lo escribe y lo lee: el bloqueado no puede saber que lo está.
- **Efecto en el servidor:**
  - deniega solicitudes y canjes de clave del bloqueado;
  - deniega su lectura de `linkedCards`;
  - en el mismo lote del bloqueo, el cliente borra el vínculo y las solicitudes pendientes, y la regla del bloqueo lo exige con `existsAfter`.
- **La tarjeta pública sigue siendo pública.** Un bloqueado podría verla con otra sesión anónima, así que bloquearle la tarjeta daría una falsa sensación de seguridad. Se documenta así.

## 5. Claves de vinculación seguras

### 5.1 Formato

```
qsym-key:  K-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX     (Crockford Base32)
           └── keyId: 64 bits ──┘ └────── secret: 96 bits ──────┘
```

- Ambas partes salen de `SecRandomCopyBytes`, como el QSym ID.
- Se comparte por QR (`qsym://link/<clave>`) o como texto.
- **Fuerza:** 96 bits de secreto. Probar claves al azar es inviable incluso sin límites de frecuencia. Conocer el `keyId` sin el secreto no sirve.

### 5.2 Almacenamiento

- `linkKeys/{keyId}` guarda `secretHash = SHA-256("qsym-link-v1:" + keyId + ":" + secret)`, **nunca el secreto**.
- Solo el propietario puede leer el documento.
- El propietario ve la clave completa una única vez, al crearla (y como QR). Después solo verá su estado.

### 5.3 Canje sin backend: validación dentro de las reglas

El canjeante escribe en un lote:

1. `linkRequests/{rid}` con `via: 'key'`, `keyId` y `proof = secret`;
2. el incremento de `linkKeys/{keyId}.uses`.

Las reglas comprueban:

- `hashing.sha256(...) == get(linkKeys/{keyId}).data.secretHash` **[verificar en B4.0: disponibilidad y tipo de `hashing.sha256` en las reglas de Firestore]**;
- que la clave no está revocada, que `request.time < expiresAt` y que `uses + 1 <= maxUses`;
- que no hay bloqueo;
- que el único cambio en `linkKeys` es `uses → uses + 1`.

Después:

- **La clave está validada y el destinatario acepta**, como en cualquier solicitud. Queda pendiente de decidir si una clave debe crear el vínculo **directamente**, sin aceptación (§12).
- **Uso único** = `maxUses: 1`. La transacción serializa los canjes concurrentes, así que dos canjes simultáneos no pueden consumir la misma clave dos veces. Se probará con el proxy TCP y en paralelo, como en el 001-B3.
- **Revocar** = `revoked: true`, por el propietario. Las solicitudes pendientes creadas con esa clave se pueden rechazar en el mismo lote.

**Lo que queda guardado:** `proof` vive en la solicitud, que solo leen el emisor y el destinatario, y ambos ya conocían el secreto. Al aceptar o rechazar, el lote del destinatario borra `proof`. Ningún tercero lo lee en ningún momento.

**Plan B** si `hashing.sha256` no estuviera disponible en Firestore: usar `secretHash` como identificador del documento (`linkKeys/{secretHash}`), con `get` permitido y lista denegada. Saber el identificador equivale a saber la clave: es seguro frente a terceros, pero no frente a quien lea la base de datos con privilegios de administración. Esa protección adicional (huella con un secreto del servidor, «pepper») solo la da un backend de confianza (§8).

## 6. Directorio y búsqueda

- **Solo perfiles públicos.** `directory/{qsymId}` contiene `username`, `searchKey` (`givenName` y `familyName` normalizados en NFKC y minúsculas, solo si son `cualquiera`) y los campos de la tarjeta.
- **Búsqueda por prefijo** con `orderBy(searchKey).startAt(q).endAt(q + '')` y `limit ≤ 20` impuesto por la regla.
- **Exacta** por `lookup/{username}` y por `cards/{qsymId}` (no listado o público).
- **No es búsqueda de texto completo.** Una búsqueda real (fuzzy, por relevancia) requiere un servicio externo como Algolia o Typesense, y por tanto una función de sincronización (Blaze) (§8).

## 7. Enumeración, automatización abusiva e intentos masivos

| Vector | Mitigación en Spark | Límite residual |
| --- | --- | --- |
| Recorrer perfiles no listados o privados | Lista denegada en `cards`, `lookup`, `linkedCards` y `usernames`. Los privados no tienen `cards` ni `lookup` | Un no listado se encuentra si se adivina el @usuario exacto (es la definición de «no listado») |
| Saber si existe un @usuario privado | `usernames` ilegible. La búsqueda devuelve «no existe» igual que para uno inexistente | El **registro** revela que un nombre está ocupado (es inherente a la unicidad). Se limita con la frecuencia de intentos de registro |
| Volcar el directorio público | `limit ≤ 20` por consulta | Paginando se puede recorrer: lo público es público. Sin backend no hay límite por IP |
| Adivinar claves | 96 bits de secreto | Inviable |
| Spam de solicitudes | `throttle/{uid}` actualizado en el mismo lote: N solicitudes por ventana y una por destinatario. Lo validan las reglas con `request.time` y `getAfter` | **Las sesiones anónimas son gratuitas:** un atacante crea muchas. Firebase Auth limita las altas por IP, pero solo App Check o un backend lo cierran de verdad (§8) |
| Repetir solicitudes rechazadas | Enfriamiento por par (`from`, `to`) tras un rechazo | — |
| Automatización con un cliente modificado | Toda la validación vive en las reglas; la interfaz no confía en sí misma | Sin App Check no se distingue la app oficial de un script |

**Recomendación:** activar **App Check** (App Attest) cuando LF’AZ lo autorice. Es compatible con Spark, pero hoy está fuera de alcance por instrucción. Es la medida que más reduce la automatización con sesiones anónimas.

## 8. Plan Spark y backend de confianza

### 8.1 Qué cabe en Spark

- Toda la lógica de los §3–§7 se aplica con reglas y transacciones del cliente. **No requiere Cloud Functions.**
- **Cuotas gratuitas diarias:** 50.000 lecturas, 20.000 escrituras, 20.000 borrados y 1 GiB almacenado **[verificar en B4.0: cifras vigentes en la consola]**.
- **Estimación para la vista previa** (2 iPhone y pruebas): menos del 1 % de la cuota. Cada operación cuesta de 1 a 6 lecturas extra por los `get()` de las reglas.

### 8.2 Qué **no** cabe en Spark

| Necesidad | Por qué | Alternativa |
| --- | --- | --- |
| Fotos en Cloud Storage | Desde finales de 2024, los buckets nuevos de Cloud Storage for Firebase exigen Blaze **[verificar en B4.0]** | **(a)** Miniatura JPEG de 256×256 y ≤ 48 KB dentro de Firestore. Se reencodea en el cliente y se eliminan los metadatos EXIF (sin GPS). La regla limita el tamaño del campo `bytes`. **(b)** Blaze con alertas de presupuesto. **(c)** Almacenamiento externo |
| Límite de frecuencia por IP o dispositivo, detección de abuso | Las reglas solo conocen `request.auth` y `request.time` | App Check (Spark). Cloud Functions o un backend externo (Blaze o un servicio aparte) |
| Huella de claves con secreto del servidor (*pepper*) | Las reglas no guardan secretos | Backend de confianza. Mientras tanto, 96 bits y documentos ilegibles |
| Limpieza de claves caducadas, solicitudes viejas o cuentas abandonadas | No hay tareas programadas | Políticas TTL de Firestore **[verificar en B4.0: disponibilidad en Spark]**, o limpieza oportunista desde el cliente del propietario. Sin borrado automático de cuentas anónimas, como exige LF’AZ |
| Búsqueda de texto completo | Firestore no la ofrece | Servicio externo con función de sincronización (Blaze) |
| Moderación de fotos o biografías | Requiere procesamiento en el servidor | Fuera de alcance de la vista previa. Para una versión pública, Blaze y un servicio de moderación |
| Notificar una solicitud nueva | Push fuera de alcance | La app consulta sus solicitudes al abrirse |

**Recomendación:** completar el 001-B4 entero en Spark. Antes de cualquier distribución abierta, LF’AZ decide entre **Blaze con presupuesto y alertas** (Functions y App Check) y **un backend propio**. No hay que tomar esa decisión para empezar.

## 9. Compatibilidad con las identidades existentes y migración

**Estado actual:**

- `lfaz-qsym-dev` tiene denegación total y ninguna identidad real; solo existe la cuenta anónima de prueba.
- Las identidades existentes viven en el emulador y en las pruebas.
- Aun así, la migración se diseña como si hubiera datos reales.

| Paso | Detalle |
| --- | --- |
| Versionado | `owners/{qsymId}.schemaVersion`: 1 = modelo 001-B2 (`profiles`), 2 = este modelo |
| Mapeo | `displayName` → `givenName` (el nombre visible actual pasa a ser el nombre personal). `familyName`, `bio` y `photo` vacíos. `visibility = unlisted` (equivale a hoy). Permisos por defecto (§3.3) |
| Quién migra | **El propio cliente**, al iniciar con v1. En un único lote crea `owners`, `privacy`, `privateProfiles`, `cards`, `linkedCards` y `lookup`, y borra `profiles/{id}`. Sin backend y sin credenciales de administración |
| Reglas de transición | Las reglas v2 aceptan leer `profiles` v1 y permiten un único lote de migración del propietario v1 → v2. Una vez verificado que no quedan v1, una versión posterior elimina las reglas v1 |
| Clientes antiguos | La 0.1.0 (si llega a distribuirse) leería `profiles`, que desaparece tras migrar. Mientras no haya usuarios reales, se acepta. Si los hay, la búsqueda debe leer ambos esquemas durante la transición |
| Restauración | `SessionRestoration` sigue igual. La restauración lee `accounts` → `owners` → `privateProfiles` |
| Reversión | Las reglas v2 se pueden sustituir por la denegación total. No hay ruta inversa v2 → v1: se migra en el emulador y solo después en remoto, con aprobación |

## 10. Estrategia de pruebas

Todo contra el emulador y en la CI, con la misma disciplina que en el 001-B3: sin omitidas, con evidencia en el registro y con el ensayo de despliegue y reversión.

1. **Matriz de autorización generada:** visibilidad (3) × relación del lector (P, V, S, bloqueado y sin sesión) × colección × operación (`get`, `list`, `create`, `update`, `delete`). Cada celda esperada se prueba, y una tabla en el documento coincide con la prueba.
2. **Proyecciones:** por cada campo y permiso, que un cliente modificado no pueda publicar de más ni publicar valores distintos de la copia maestra.
3. **Claves:**
   - canje válido, caducado (con `request.time`), revocado, agotado y con secreto erróneo;
   - concurrencia: N canjes simultáneos de una clave de un uso, con exactamente 1 éxito;
   - el secreto nunca aparece en documentos legibles por terceros.
4. **Antienumeración:**
   - listas denegadas y límite de consulta;
   - un privado y uno inexistente dan la **misma** respuesta;
   - la frecuencia de solicitudes se aplica.
5. **Migración:** fixtures v1 (incluidos los del 001-B3) → lote de migración → equivalencia de datos y de búsqueda exacta.
6. **Interfaz (XCUITest):** solo cuando LF’AZ entregue los diseños. La interfaz no participa en la seguridad, y las pruebas de interfaz no sustituyen a las de reglas.
7. **Unicode:** la política del 001-B3 se aplica a `givenName`, `familyName` y `bio`.

## 11. División del Sprint 001-B4

Cada entregable es pequeño, se verifica en la CI y se detiene para aprobación.

| # | Entregable | Contenido | Verificación |
| --- | --- | --- | --- |
| **B4.0** | Prototipo de capacidades | En el emulador: `hashing.sha256`, `get()` sin reglas de lectura, `request.query.limit`, `getAfter` y límites de `get()` por lote. Cuotas de Spark, TTL y Storage. Documento de decisiones | Pruebas exploratorias en la CI. Ningún cambio en el producto |
| **B4.1** | Modelo v2 y migración | Nombre y apellidos, biografía, `owners`, `privacy` y `privateProfiles`. Lote de migración v1 → v2. Visibilidad fija en **no listado** | Migración y equivalencia de búsqueda exacta |
| **B4.2** | Visibilidad y proyecciones | Público, no listado y privado. `cards`, `linkedCards`, `lookup`, `directory`. Permisos por campo | Matriz de autorización y pruebas de proyecciones |
| **B4.3** | Claves de vinculación | Crear, mostrar una vez, revocar, caducar, uso único y QR | Canje, concurrencia y secreto no legible |
| **B4.4** | Solicitudes y vínculos | Enviar, aceptar, rechazar, cancelar, desvincular y frecuencia | Estado y antispam |
| **B4.5** | Bloqueo | Bloquear y desbloquear con efecto en el servidor | Matriz con el actor bloqueado |
| **B4.6** | Foto de perfil | Según la decisión del §8.2 | Tamaño, sin EXIF y permisos |
| **B4.7** | Auditoría y endurecimiento | Revisión completa de reglas, uso de Spark e informe | Auditoría tipo RULES-AUDIT-001-B3 |

La interfaz de cada entregable se integra cuando LF’AZ entregue los diseños. Hasta entonces, cada entregable incluye solo la capa de datos y las reglas, más una pantalla mínima de verificación cuando sea imprescindible para XCUITest.

## 12. Decisiones pendientes de LF’AZ

1. Permisos por defecto de cada campo (§3.3).
2. ¿Un no listado se encuentra por @usuario **y** por QSym ID, o solo por uno de ellos?
3. ¿Una clave válida crea el vínculo directamente o genera una solicitud que el destinatario acepta? Propuesta: solicitud, por coherencia y control.
4. Valores por defecto y límites de las claves: caducidad (propuesta: 7 días), usos máximos (propuesta: 1) y claves activas por usuario (propuesta: 10).
5. Foto: miniatura en Firestore (Spark), Blaze o almacenamiento externo.
6. Momento de decidir sobre App Check y sobre un backend de confianza (antes de cualquier distribución abierta).
7. ¿Los apellidos y la biografía se buscan en el directorio, o solo el nombre y el @usuario?

## 13. Distribución interna: protección del entorno

### 13.1 Estado actual (revisión de solo lectura, sin cambios)

- Repositorio **público** de una cuenta personal. `main` **sin protección** y sin *rulesets*.
- **No existe ningún entorno** de despliegue, tampoco `testflight`. Si alguien con permiso de escritura lanzara `distribute.yml` hoy, GitHub crearía `testflight` **sin protección**.
- El workflow fallaría en «Instalar firma» porque no hay secretos, así que hoy no expone nada. Pero el entorno debe existir y estar protegido **antes** de cargar cualquier secreto.

### 13.2 Propuesta: solo referencias autorizadas

1. **Etiquetas de versión en lugar de ramas.** Restringir `testflight` a etiquetas `identity-preview/v*`, con *Deployment branches and tags → Selected* y solo ese patrón; ninguna rama. Así solo se distribuye un commit concreto y revisado.
2. **Proteger esas etiquetas con un ruleset** (disponible en repositorios públicos): solo la dirección de LF’AZ puede crearlas, y no se pueden mover ni borrar.
3. **Revisores obligatorios:** la dirección de LF’AZ. En una cuenta personal el propietario es el único revisor posible. *Prevent self-review* lo bloquearía, así que se deja desactivado y se compensa con el punto 2.
4. **Endurecer `distribute.yml`:**
   - aceptar solo `github.ref_type == 'tag'` y el patrón `refs/tags/identity-preview/v*`;
   - verificar que la etiqueta apunta a un commit con CI en verde, consultándolo con permiso `actions: read`.
5. **Fijar la protección de `main`** según [BRANCH-PROTECTION-PROPOSAL.md](BRANCH-PROTECTION-PROPOSAL.md) (pendiente de autorización), para que lo etiquetado proceda de PR revisados.

### 13.3 Verificación efectiva antes de cargar secretos

Con el entorno creado y **sin ningún secreto**:

| Prueba | Resultado esperado |
| --- | --- |
| Lanzar `distribute.yml` desde `sprint/001-b-identity` | GitHub lo rechaza: «Branch is not allowed to deploy». Si no, la protección no funciona |
| Crear una etiqueta `identity-preview/v0` con una cuenta sin permiso, o moverla | Rechazado por el ruleset |
| Lanzarlo desde la etiqueta autorizada | Queda en **espera de aprobación**. Al aprobarlo, falla en «Instalar firma» con «Falta QSYM_DIST_CERT_P12_BASE64…», que demuestra que no hay secretos |
| Revisar *Settings → Environments → testflight* | Revisores y patrón de etiquetas registrados. Captura para el informe |

Solo después de estas cuatro comprobaciones se cargan los secretos. Crear el entorno, el ruleset y los cambios del workflow modifica permisos y protecciones, así que requiere **autorización expresa**.

## 14. Validación física temprana (sin esperar al 001-B4)

El objetivo es validar en el iPhone 15 Pro y el iPhone 11 lo que no depende de las funciones nuevas: instalación, firma, conectividad real, persistencia de la sesión en el llavero, reinicio, modo avión e icono V2.

| Fase | Requisito | Qué valida | Cambios necesarios |
| --- | --- | --- | --- |
| **F0: diagnóstico con denegación total** | Solo la distribución (§13); las reglas pueden seguir en denegación total | Instalación por TestFlight e icono V2. Alta anónima real en Firebase Auth. Firestore accesible (con denegación total, «permiso denegado» demuestra que se llega al servidor). **El mismo UID** tras cerrar la app, reiniciar, activar el modo avión y reinstalar | Una **pantalla de diagnóstico** de solo lectura (prefijo del UID, backend, estado de la conexión y versión). En la 0.1.0 actual, con denegación total, la app mostraría «El servidor rechazó la operación» sin datos útiles. Es un cambio pequeño y requiere aprobación |
| **F1: identidad completa** | LF’AZ publica las reglas `e5bd7ff5`, y las pruebas de humo se ejecutan con su confirmación | El plan físico completo de PHYSICAL-VALIDATION-PLAN.md (13 pruebas) | Ninguno |
| **F2: privacidad y vínculos** | Entregables B4.2 a B4.5, con sus reglas desplegadas | La matriz de privacidad entre los dos iPhone | La que aporte cada entregable |

**Recomendación:** F0 en cuanto se autoricen la protección del entorno y la carga de secretos. No escribe datos, no requiere desplegar reglas y deja verificada la cadena Windows → GitHub Actions → TestFlight → iPhone antes de que el 001-B4 avance.

## 15. Lo que esta propuesta no hace

- No modifica código, reglas, entornos, protecciones ni el proyecto remoto.
- No activa Blaze ni App Check, y no carga secretos.
- No inicia la mensajería ni el 001-B4.
- No toca Isocaus.
