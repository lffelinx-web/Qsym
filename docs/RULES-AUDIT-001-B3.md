# Auditoría de reglas de Firestore — Sprint 001-B3

Archivo auditado: `firebase/firestore.rules` (SHA-256 `9e58064ce0bc3ebc70a9616efcb5932e12efd88ec0ca6649d8e886ac0d4ab85e` en el cierre del 001-B3; la huella vigente, tras añadir U+061C, está en `firebase/firestore.rules.sha256` y en DEPLOYMENT-RULES-PLAN.md). Todas las pruebas se han hecho **solo en el emulador**.

## 1. Revisión de las condiciones

| Colección | Operación | Condición | Análisis |
| --- | --- | --- | --- |
| `accounts/{uid}` | get | `request.auth.uid == uid` | Solo el propietario lee la asociación privada. ✅ |
| | create | Propietario, claves exactas, `qsymId` válido, `createdAt == request.time`, perfil inexistente **antes** y existente **después** (`existsAfter`) | Impide asociarse a un QSym ID ajeno: el perfil ya existe antes, así que `!exists` falla. ✅ |
| | update/delete/list | — (denegación por defecto) | La asociación es inmutable. ✅ |
| `profiles/{qsymId}` | get | Con sesión | Necesario para la búsqueda exacta. Riesgo residual de sondeo (§4). |
| | create | Claves exactas, ID coherente, usuario y nombre válidos, hora del servidor, **la sesión no tenía cuenta** (`!exists(account)`), y `getAfter` de la cuenta y de la reserva apuntan a este perfil | Garantiza que los tres documentos llegan juntos y son coherentes. ✅ |
| | update | Propietario vía `get(accounts/uid)`, solo `displayName`, valor válido | No se puede cambiar el usuario, el ID ni añadir campos. ✅ |
| `usernames/{username}` | get | Con sesión | Búsqueda exacta por nombre de usuario. |
| | create | Usuario válido, solo `qsymId`, la sesión no tenía cuenta, `getAfter(cuenta).qsymId` y `getAfter(perfil).username` coherentes | La reserva solo puede crearse junto a su propio perfil. ✅ |
| `/{document=**}` | todo | `false` | Denegación por defecto conservada. La CI comprueba que sigue al final. ✅ |

**Atomicidad con `getAfter()`:** cada uno de los tres documentos exige el estado final de los otros dos. Un lote con 1 o 2 documentos, o con referencias cruzadas incoherentes, se rechaza entero. Cada lote evalúa como máximo 8 llamadas `get/exists/getAfter`, por debajo del límite de 20 para escrituras por lotes.

**Unicidad:** crear sobre un documento existente se evalúa como `update`, que no está permitido para `usernames` ni `accounts`. Las transacciones concurrentes sobre la misma reserva se serializan en el servidor y solo una se confirma.

## 2. Pruebas negativas y de concurrencia (emulador)

| Caso | Suite | Resultado |
| --- | --- | --- |
| Lectura o escritura sin sesión | `IdentityRulesTests.unauthenticated` | Denegado ✅ |
| Leer, sobrescribir o listar la asociación ajena | `privateAssociation` | Denegado ✅ |
| Modificar, reemplazar o borrar un perfil ajeno, o asociarse a su QSym ID | `foreignProfiles` | Denegado ✅ |
| Sobrescribir o borrar una reserva ajena; registrarse con un usuario reservado | `usernameOverwrite` | Denegado ✅ |
| Lotes incompletos (sin reserva o sin cuenta), campo extra (UID expuesto), mayúsculas, nombre reservado, ID inválido, nombre vacío, hora del cliente | `manipulated` | Denegado ✅ (el control válido se acepta) |
| Segunda identidad por escritura directa | `secondIdentityRaw` | Denegado ✅ |
| Cambiar el propio usuario o ID, añadir campos o borrar el propio perfil | `ownProfileUpdates` | Denegado ✅ (se permite cambiar `displayName`) |
| Listados, consultas por campo y `collectionGroup` | `noListing`, `enumeration` | Denegado ✅ |
| Escrituras parciales de un solo documento (cada una de las tres colecciones) | `IdentityRulesAuditTests.partialWrites` | Denegado ✅ |
| Tipos manipulados (`createdAt` texto, `displayName` número, campo `verified`) | `typeConfusion` | Denegado ✅ |
| Reserva que apunta al perfil de otra identidad | `reservationHijack` | Denegado ✅ |
| Dos registros simultáneos de la **misma** sesión con usuarios distintos | `concurrentSameSession` | 1 identidad, 1 cuenta, 1 reserva ✅ |
| Dos sesiones distintas por el **mismo** usuario (3 rondas) | `IdentityIntegrationTests.concurrentSameUsername` | 1 ganador por ronda ✅ |
| Cinco registros simultáneos distintos | `concurrentDistinct` | 5 identidades únicas ✅ |
| Política Unicode (8 válidos, 18 prohibidos y el límite exacto de 160 bytes) | `unicodePolicy` | Coherente cliente-servidor ✅ |

## 3. Discrepancia de 40 grafemas frente a las unidades de Firestore

**Resolución:** se sustituye `size() <= 160`, cuya unidad no está documentada, por `toUtf8().size() <= 160` (bytes UTF-8, inequívocos). El cliente aplica además ≤ 160 bytes, así que **todo nombre válido en el cliente es válido en el servidor**, y la prueba en el emulador lo confirma. El cliente sigue siendo más estricto (40 grafemas); un cliente manipulado puede guardar hasta 160 bytes sin caracteres prohibidos. Detalle en [UNICODE-POLICY.md](UNICODE-POLICY.md).

## 4. Abuso de la búsqueda exacta y enumeración

| Vector | Estado | Mitigación actual | Recomendación |
| --- | --- | --- | --- |
| Listar o recorrer usuarios o perfiles | **Bloqueado** (sin `list`, sin consultas) | Reglas | — |
| Sondear si existe un `@usuario` concreto | **Posible por diseño** (es la búsqueda exacta) | Requiere sesión. El espacio de nombres es grande | Limitación de frecuencia en servidor (fase futura) y App Check |
| Adivinar QSym IDs | **Impracticable** (80 bits aleatorios) | — | — |
| Crear muchas cuentas anónimas para sondear | Posible | Cuotas de Firebase Auth (por IP) | App Check y, si se activa, las cuotas de Identity Platform |
| Consumo de cuota de lecturas (plan Spark) | Posible | Cuota diaria de Spark (la facturación no puede crecer) | App Check y supervisión del uso |

## 5. Evaluación de App Check (sin activarlo)

- **Qué aporta:** con **App Attest** en iOS, Firestore y Auth solo aceptan peticiones de la app QSym auténtica en un dispositivo real. Reduce los scripts que usan la API key, la creación masiva de cuentas y el sondeo automatizado.
- **Coste e impacto:**
  - Producto `FirebaseAppCheck` (nueva dependencia autorizable).
  - Capacidad *App Attest* en el App ID.
  - Proveedor de depuración para el simulador y la CI.
  - Modo *monitorización* antes de *aplicación*.
  - En el emulador no se aplica, así que las pruebas actuales no cambian.
- **Riesgos:**
  - Dispositivos sin App Attest (no aplica a iOS 26).
  - Bloquear a usuarios legítimos si se activa la aplicación sin monitorizar antes.
  - El token de depuración nunca debe publicarse.
- **Recomendación:** introducirlo en una fase posterior en este orden:
  1. Dependencia y proveedor App Attest.
  2. Dos semanas en *monitorización*.
  3. Revisión de métricas.
  4. *Aplicación* en Firestore y Auth.

  No se activa en el 001-B3.

## 6. Hallazgos

| # | Hallazgo | Severidad | Estado |
| --- | --- | --- | --- |
| 1 | `size()` con unidad no documentada para `displayName` | Media | **Corregido** (bytes UTF-8 y política Unicode en el servidor) |
| 2 | Las reglas no compilaban con `\s` (001-B2) | Alta (todo denegado) | **Corregido.** La CI verifica la compilación en el emulador |
| 3 | Sondeo de existencia de `@usuario` | Baja | **Aceptado** (búsqueda exacta por diseño). Mitigación futura: App Check y límites |
| 4 | Un cliente manipulado puede guardar nombres de hasta 160 bytes | Baja | **Aceptado y documentado** |
| 5 | Sin límite de frecuencia en las lecturas | Baja (Spark acota el coste) | Pendiente de una fase futura |
