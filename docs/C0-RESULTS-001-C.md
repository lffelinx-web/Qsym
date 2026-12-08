# Resultados de C0 · Sprint 001-C «First Connection» (bloqueo previo a C1)

> **Resultado: C0 superado en el emulador.** Los criterios de [SPEC-001-C](SPEC-001-C-FIRST-CONNECTION.md)
> rev. 3 se cumplen. **C1 no empieza** sin la revisión y la autorización de LF’AZ.
>
> - Rama: `sprint/001-c-first-connection`, creada desde `main` (`c0e137e`).
> - CI en verde sobre `9f238f5`: [48000810066](https://github.com/lffelinx-web/Qsym/actions/runs/48000810066).
> - Nada desplegado: las reglas remotas, `firebase/firestore.rules` y `firebase/firestore.indexes.json` no cambian.
> - No se distribuyó nada: `APPLE_UPLOAD_ENABLED=false`.

## 1. Qué se entregó

| Pieza | Archivo | Uso |
| --- | --- | --- |
| Borrador de reglas | `firebase/drafts/001-c/firestore.rules` | Reglas de identidad aprobadas **sin cambios** + bloque 001-C entre marcadores |
| Borrador de índices | `firebase/drafts/001-c/firestore.indexes.json` | Índice compuesto de `conversations` y exención de `messages.body` (§7) |
| Configuración del emulador | `firebase.c0-draft.json` | Carga el borrador **solo** en el emulador |
| Batería de reglas | `scripts/remote/testing/test-c0-messaging-rules.sh` | 85 comprobaciones contra el emulador |
| Comprobación de CI | `scripts/ci/check-c0-messaging-rules.sh` y un paso nuevo en `ci.yml` | Integridad del borrador, regresión de identidad, batería y sonda del compilador |
| Contratos de §3 | `Tests/QSymMessagingTests/FirstConnectionContractProbeTests.swift` | Contratos con errores tipados, `MessagingStream` y un doble mínimo, en el target de pruebas |
| Sonda del compilador | `scripts/ci/c0-probes/AsyncThrowingStreamTypedFailure.swift` | Comprueba si `AsyncThrowingStream` admite un error concreto |

## 2. Criterios de C0 (§10) y resultado

| Criterio | Resultado |
| --- | --- |
| `<` entre cadenas funciona en las reglas | ✅ A–B y D–A se crean, y D–A es `dm1_0000…9_AAAA…`: el dígito va antes que la letra, por bytes ASCII. Las invertidas dan 403 |
| La concatenación funciona (`'dm1_' + m0 + '_' + m1`) | ✅ Un cid que no coincide con sus miembros da 403 |
| `dm1_B_A` → 403 | ✅ También cuando la canónica **todavía no existe** |
| La regla del ULID acepta `7ZZ…Z` y rechaza `8000…0` | ✅ y también `ZZZ…Z` (130 bits) |
| Los contratos compilan con Swift 6 estricto y un doble los implementa | ✅ 7/7 pruebas (Swift 6.3.3, Xcode 26.6) |
| **No hay regresión de identidad con el borrador** | ✅ `smoke-test.sh --expect identity`: 16/16 con las reglas del borrador |

## 3. Batería de reglas en el emulador: 85 correctas, 0 fallidas

| Grupo | Casos | Resultado |
| --- | --- | --- |
| Orden canónico (§4.2) | 24 | ✅ Se rechazan invertidas, A–A, prefijo o sufijo falsos, 1 o 3 miembros, miembro sin perfil, `createdBy` ajeno, tercero, suplantación, campo extra, `createdAt` ausente o del cliente, sesión sin identidad y sin sesión. Las canónicas se aceptan. La segunda creación da 409; sobrescribir o borrar da 403 |
| Lectura (§4.3) | 13 | ✅ Miembros 200. Ajena 403 **exista o no**. Propia inexistente **404 («no existe»)**. cid malformado 403. La lista solo funciona con `array-contains <mi ID>`: 3 conversaciones; sin filtro o con el ID de otro, 403 |
| Concurrencia (§4.3) | 2 | ✅ 10 creaciones simultáneas de B–C desde B y C: **exactamente 1 → 200 y 9 → 409**. Un solo documento |
| ULID de 128 bits (§15 P1) | 12 | ✅ Primer carácter de 0 a 7. Se rechazan minúsculas, I, L, O y U, y longitudes de 25 y 27 |
| Autoría y campos (§5.2) | 12 | ✅ Suplantación, no miembro, sin identidad, conversación inexistente, campos de más o de menos, `createdAt` del cliente, `clientCreatedAt` no fecha → 403. Edición y borrado → 403. Reenvío del mismo ID → 409 |
| Límites y bytes (§5.3, §15 P4) | 12 | ✅ 1 byte y **16 384 bytes exactos** (4 096 emoji) se aceptan. 16 385 bytes, vacío, U+0000 y no texto → 403. RTL aceptado. **NFC (`c3 a9`) y NFD (`65 cc 81`) se guardan y se leen byte a byte**. El cuerpo de 16 384 bytes vuelve íntegro |
| Orden y cursores (§2, §6.3) | 10 | ✅ A y B ven el mismo orden. Tres mensajes con **la misma hora del servidor** salen ordenados por ID. **Páginas de 2 con cursor `(createdAt, __name__)` = consulta completa** (11 mensajes, 6 páginas, sin huecos ni repetidos). No miembros → 403 |

**Integridad del borrador** (antes del emulador):
- sin el bloque 001-C, el archivo es **idéntico** a las reglas aprobadas;
- un único bloque, sin `update`, `delete` ni `write`;
- conserva la denegación final;
- ninguna configuración de despliegue (`firebase.json`, `firebase.deny-all.json`) apunta al borrador;
- la estructura de índices coincide con §7.

## 4. Contratos asíncronos con errores tipados (§15 P7)

- **Sonda del compilador (confirmado):** `AsyncThrowingStream<_, MessagingError>` **no se puede construir**. El diagnóstico de Swift 6.3.3 es: *«initializer 'init(_:bufferingPolicy:_:)' requires the types 'ProbeMessagingError' and 'any Error' be equivalent»*.
- **Alternativa ya prevista, compilada y probada:** `MessagingStream<Element>`, un `AsyncSequence` propio con `Failure = MessagingError`.
- **Pruebas (7/7):**
  - `live` entrega un lote y después propaga `.notAllowed`; se captura con `do throws(MessagingError)`;
  - un `switch` exhaustivo sin `default` sobre el error de `store` compila: el error es tipado, no `any Error`;
  - `ConversationID` es canónico, simétrico y ordenado por bytes, y A–A falla;
  - abrir la conversación es idempotente desde los dos lados;
  - `store` devuelve el recibo con hora, y un reenvío idéntico da `alreadyStored` con la misma hora;
  - P4: `"Caf\u{E9}" == "Cafe\u{301}"` es **verdadero** en Swift, pero la reconciliación por bytes da `idCollision`;
  - páginas por cursor hacia delante y hacia atrás.
- **Para C1:** los contratos pasan del target de pruebas al módulo `QSymMessaging` y sustituyen a los provisionales.

## 5. Incidencias durante C0 (todas resueltas o anotadas)

| # | Incidencia | Causa | Estado |
| --- | --- | --- | --- |
| 1 | El borrador no compiló en el emulador (`Unexpected 'x'`) | Error mío: la expresión de U+0000 llevaba una sola barra invertida (`\x{0000}`) | ✅ Corregido (`\\x{0000}`, como en la especificación) |
| 2 | La concurrencia dio «0 confirmadas» | Error del script: los 10 códigos se escribían sin salto de línea. Los códigos reales eran 1 × 200 y 9 × 409 | ✅ Corregido; el resultado era el correcto |
| 3 | El lote de tres mensajes con la misma hora devolvió **400** una vez | **Sin explicar.** El script no guardó la respuesta y la misma petición dio 200 en la ejecución siguiente | ⚠️ Anotado. Ahora el script guarda la respuesta y repite el lote sin reglas para distinguir la causa. La app no envía lotes: cada mensaje es su propia transacción (§6.1) |
| 4 | `test01_IdentityPersistsAcrossRealRelaunches` agotó el tiempo una vez | Prueba de interfaz de identidad ya existente; este cambio no la tocó | ✅ Pasó al relanzarla y en las ejecuciones siguientes. Se vigila |

## 6. Lo que C0 no cubre (por diseño)

- **Índices:** el emulador **no** exige índices. Su validación en el proyecto remoto es la precisión P6, en C5 y con autorización.
- **Concurrencia con transacciones del SDK:** C0 probó la unicidad en el servidor (precondición `exists:false`). La apertura transaccional con reintentos del SDK y los solapamientos tras un tiempo agotado (§16) son pruebas de C1 y C3 en el emulador.
- **Coste de cuota:** las reglas hacen como máximo 4 lecturas de documentos distintos por operación, dentro de los límites; el consumo real se mide en C5.

## 7. Siguiente paso, sujeto a autorización

C1 · Conversaciones, según la tabla de §10:
- mover los contratos al módulo `QSymMessaging`;
- `ConversationRepository` transaccional y la lista;
- «Enviar mensaje» desde la búsqueda o el perfil;
- pruebas de integración en el emulador, incluidas las 10 aperturas concurrentes con transacciones del SDK.

Sin desplegar reglas ni índices y sin distribuir.
