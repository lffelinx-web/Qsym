# Q5 · Protocolo de validación física — Sprint 001-C, etapa C5

> **Estado:** **ejecutado y cerrado** (autorizado y aprobado por LF’AZ el 2026-12-13). Prueba 12 aplazada. El registro de ejecución está al final de este documento. Incorporado al repositorio con la consolidación de 001-C (K1), una vez saneado.
> **Versión publicada:** los nombres de usuario de prueba y de humo se sustituyen por marcadores (`<prueba A>`, `<prueba B>`, `<humo F1>`, `<humo Q3-1>`, `<humo Q3-2>`), y se omiten los fragmentos de identificadores y los datos de cuentas. Los recuentos y resultados no cambian.
> **Nota de consolidación (K1, 2026-12-13):** las autorizaciones, restricciones, propuestas y estados de este documento corresponden al momento en que se redactó y se conservan sin cambios como evidencia. Estado vigente: C5 y Q6 cerrados, I-8 en E4 con tres reservas, I-18 abierta y **First Connection — COMPLETED · INTERNAL PROTOTYPE** (ver `C5-REPORT-001-C5.md` §9).
> **Build:** QSym 0.2.0 (5), etiqueta `first-connection/v1` → `429aeca`.
> **Dispositivos:**
> - **A:** iPhone 15 Pro, `<prueba A>`, iOS 27.2.1;
> - **B:** iPhone 11, `<prueba B>`, iOS 27.2.1.
>
> **Base:** el procedimiento Q5 (12 pruebas), el plan §7 (F-1 a F-3) y las precisiones de Q0 §8.2–8.3.

## 0. Reglas de esta etapa

- **Solo textos ficticios y numerados:** `C5-A-001…` desde A y `C5-B-001…` desde B.
- **Nunca se desinstala QSym** ni se borran identidades. La **prueba 12 (reinstalación) sigue aplazada** y no se da por superada.
- **Sin cambios** en el repositorio, Firebase (reglas, índices, datos), secretos ni variables. La consola de Firebase solo se usa para leer.
- **No se publican vídeos ni capturas** con notificaciones o datos de la cuenta. Al informe solo van resultados y tiempos.
- **Detención inmediata y aplicación de Q-R** (reglas de identidad sola; denegación total como medida extrema), ante cualquiera de estas situaciones:
  - un mensaje perdido;
  - una duplicación efectiva;
  - un orden distinto entre los dos iPhone;
  - un acceso indebido (mensaje, conversación o caché de otra identidad);
  - un bloqueo o congelación de la interfaz;
  - un `FAILED_PRECONDITION`;
  - una identidad nueva o una sesión perdida tras la actualización.
- **Cuota:** se pausa y se revisa si *Uso* supera **10 000 lecturas** (20 %) en el día. Se detiene si cualquier límite supera el 50 %.
- **Se anota todo,** también lo que salga mal. Nada se repite para «conseguir» un resultado.

## 1. Fase Q5-0 · Antes de empezar (solo lectura)

1. *Firebase → Uso*: captura local de inicio (lecturas, escrituras y eliminaciones).
2. *Firestore → Reglas*: la publicación vigente sigue siendo la 001-C de Q2 (anotar su fecha en el historial).
3. Verificador 18/18 y `APPLE_UPLOAD_ENABLED=false`.
4. App Store Connect: 0.2.0 (5) en «Ready to Test».
5. En cada iPhone, anotar: batería, modo de bajo consumo, red (Wi-Fi o 4G) y build instalada (0.1.0 (4)).

## 2. Fase Q5-1 · Asignar la build y actualizar (cambios en TestFlight)

1. **App Store Connect → TestFlight → grupo interno:** añadir la build **0.2.0 (5)** al grupo interno que ya usan los dos iPhone. **No** se añaden testers ni grupos externos.
2. **En cada iPhone, en la app TestFlight:**
   - pulsar **Actualizar** en QSym, que es una actualización y no una reinstalación;
   - anotar la versión que muestra TestFlight: 0.2.0 (5).
3. **Comprobación de continuidad inmediata (criterio de bloqueo).** Al abrir la app:
   - A sigue siendo `<prueba A>` y B sigue siendo `<prueba B>`;
   - no aparece la pantalla de creación de identidad;
   - el perfil y el QR son los de siempre.

   **Si cualquiera de estas condiciones falla, Q5 se detiene aquí.**

## 3. Fase Q5-2 · Pruebas funcionales

Orden propuesto en cuatro sesiones cortas, con *Uso* anotado al final de cada una.

### Sesión 1 · Base (Wi-Fi en los dos)

| # | Prueba | Criterio |
|---|---|---|
| 11 | Regresión de identidad: perfil, búsqueda, QR y relanzamiento | Sin cambios respecto a F1 |
| 1 | Abrir la conversación desde la búsqueda, en A y en B | La misma conversación en los dos; un solo documento (se comprueba en Q6) |
| 2 | 10 mensajes alternos A ↔ B | Llegan en tiempo real (≤ 3 s), en el mismo orden en los dos |
| 10 | Mensajes con emoji, banderas, texto RTL y acentos | Se ven idénticos en los dos |
| 3 | 5 mensajes simultáneos desde cada lado | El mismo orden en los dos iPhone |

### Sesión 2 · Sin conexión

| # | Prueba | Criterio |
|---|---|---|
| 4 | Modo avión en A, enviar 10 mensajes y quitar el modo avión | «Enviando…» al instante; llegan una vez y en orden |
| 5 | Modo avión en A con mensajes pendientes, cerrar la app desde el selector, quitar el modo avión y abrir | Se envían solos al abrir, sin duplicados |
| 7 | Sin red en B, abrir la conversación | Historial desde la caché propia y aviso «sin conexión» |
| 6 | Reiniciar el iPhone B con mensajes por recibir | Al abrir, se pone al día sin huecos |

### Sesión 3 · Volumen y redes

| # | Prueba | Criterio |
|---|---|---|
| 8 | Llevar la conversación A–B a **≥ 120 mensajes** numerados (contando los anteriores) y desplazarse hasta el principio en cada iPhone («Cargar anteriores») | Páginas de 50, sin huecos ni repetidos; el orden coincide con el de envío |
| 9 | 4G en A y Wi-Fi en B, 10 mensajes alternos; después al revés | Igual que la prueba 2 |

### Sesión 4 · Correcciones de I-8 (condiciones de E3)

| # | Prueba | Criterio |
|---|---|---|
| F-1 | B envía una ráfaga de 20 mensajes mientras A entra y sale de la conversación 20 veces seguidas | La interfaz de A nunca se congela. Al final, los 20 mensajes, una vez y en orden |
| F-2 | Igual que F-1, pero A pasa la app a segundo plano y vuelve mientras llegan | Igual que F-1 |
| F-3 | Con mensajes de otra conversación llegando, A abre y cierra la lista de conversaciones 20 veces | La interfaz nunca se congela. La lista final está completa, sin duplicados ni conversaciones ajenas |

En F-3 hace falta una segunda conversación con A. Se propone usar una conversación ya existente entre `<prueba A>` y `<prueba B>`, si la hay. **Si no existe, no se crea ninguna identidad nueva:** F-3 se hace con la misma conversación A–B y se anota la limitación.

## 4. Mediciones (observación, no bloquean)

Según Q0 §8.3. Se graba con un tercer dispositivo a 240 fps; si no hay, con la grabación de pantalla de iOS, indicándolo. Las mediciones se reparten en las sesiones 1 y 3:

- **Entrega y confirmación:** 20 por sentido con Wi-Fi (más 10 con 4G si es posible). Mediana y p90.
- **Arranque en frío:** 5 por iPhone, más 1 tras reiniciar. Mediana y máximo.
- **Respuesta de la interfaz:** desplazamiento por los 120 mensajes y escritura de 30 caracteres, 3 veces. Contar los tirones de más de 100 ms y los caracteres perdidos.
- **Recuperación:** tras el modo avión (3 pendientes) y tras 5 minutos en segundo plano, 3 veces cada una.

Los vídeos no se publican.

## 5. Fase Q5-3 · Cierre de Q5

1. *Firebase → Uso*: captura local final.
2. Verificador 18/18 y `APPLE_UPLOAD_ENABLED=false`.
3. LF’AZ me pasa la hoja de resultados (§6). Con ella preparo el informe de Q5 (E3) y la propuesta de Q6, que es la comprobación de solo lectura en *Firestore → Datos* (recuentos, un único documento de conversación, sin duplicados) y la cuota.

## 6. Hoja de resultados (para rellenar)

| # | Fecha y hora | Red A / B | Resultado (✅ / ❌ / ⚠️) | Observaciones (sin datos personales) |
|---|---|---|---|---|
| Q5-1 continuidad A | | | | |
| Q5-1 continuidad B | | | | |
| 11 | | | | |
| 1 | | | | |
| 2 | | | | |
| 10 | | | | |
| 3 | | | | |
| 4 | | | | |
| 5 | | | | |
| 7 | | | | |
| 6 | | | | |
| 8 (total de mensajes: ___) | | | | |
| 9 | | | | |
| F-1 | | | | |
| F-2 | | | | |
| F-3 | | | | |
| 12 | — | — | Aplazada | Fuera de C5 por excepción expresa |

| Uso de Firebase | Lecturas | Escrituras | Eliminaciones |
|---|---|---|---|
| Inicio | | | |
| Tras la sesión 1 | | | |
| Tras la sesión 2 | | | |
| Tras la sesión 3 | | | |
| Final | | | |

| Medición | A → B (mediana / p90) | B → A (mediana / p90) | Método (240 fps o grabación de pantalla) |
|---|---|---|---|
| Entrega, Wi-Fi | | | |
| Confirmación, Wi-Fi | | | |
| Entrega, 4G | | | |
| Arranque en frío (A / B) | | | |

## 7. Autorización que se solicita

1. **Q5-1:** asignar la 0.2.0 (5) al grupo interno de TestFlight y actualizar la app en los dos iPhone, sin desinstalar.
2. **Q5-2:** pruebas 1–11 y F-1 a F-3 con textos ficticios. Incluye llevar la conversación A–B a ≥ 120 mensajes.
3. **Mediciones** con grabación local, sin publicar los vídeos.

**No se incluye:**
- la prueba 12;
- crear identidades nuevas;
- cambios en Firebase, el repositorio, secretos o variables;
- ninguna distribución adicional.

---

## Registro de ejecución

### Q5-0 · Comprobaciones previas (2026-12-12, hora de México) ✅

| Comprobación | Resultado |
|---|---|
| Protecciones (Claude, solo lectura) | Verificador 18/18. `APPLE_SIGNING_ENABLED=true`, `APPLE_UPLOAD_ENABLED=false`. 0 variables de repositorio. Sin ejecuciones después de 49063464277. `first-connection/v1` → `429aeca` |
| Firebase → Uso al inicio | 21 lecturas · 0 escrituras · 0 eliminaciones |
| Reglas | Última publicación: 2026-12-09, 16:21 (México) = **22:21 UTC**. Coincide exactamente con la publicación de las reglas 001-C registrada en Q2 (huella `8a4c51d9…bbe31f`, 194 líneas). No hay publicaciones posteriores |
| TestFlight | Grupo interno «Yo». La build 0.2.0 (5) se **asignó automáticamente** a ese grupo al terminar su procesamiento (distribución automática del grupo), lo que explica la notificación recibida. Queda dentro del alcance autorizado (solo el grupo interno). No se hizo ninguna asignación ni actualización manual |
| A · iPhone 15 Pro | 0.1.0 (4) · batería 36 % · sin bajo consumo · 5G · `<prueba A>` |
| B · iPhone 11 | 0.1.0 (4) · batería 46 % · sin bajo consumo · Wi-Fi · `<prueba B>` |
| Mediciones | Grabación de pantalla de iOS. Orientativas y privadas |

**Observación Q5-O1:** asignación automática de la build al grupo interno (configuración previa del grupo, no un cambio de Q5).

### Q5-1 · Actualización y continuidad de identidad (2026-12-12, hora de México; 2026-12-13 UTC) ✅

| Dispositivo | Hora (México) | Red | Build | Criterios | Conversaciones |
|---|---|---|---|---|---|
| B · iPhone 11 | 22:32 | Wi-Fi | 0.2.0 (5) | 7/7: identidad `<prueba B>`, perfil y QR conservados, sin pantalla de creación, sin errores ni cierres, relanzamiento correcto | 0 |
| A · iPhone 15 Pro | 22:35 | 5G | 0.2.0 (5) | 7/7: identidad `<prueba A>`, perfil y QR conservados, sin pantalla de creación, sin errores ni cierres, relanzamiento correcto | 0 |

- **Firebase → Uso:** 47 lecturas, 0 escrituras y 0 eliminaciones (+26 lecturas desde Q5-0).
- **Actualización 0.1.0 (4) → 0.2.0 (5):** conserva la identidad y la sesión en los dos iPhone. Sin reinstalaciones, búsquedas ni envíos. Sin condiciones de detención.
- **Desviación Q5-D1 (decidida por LF’AZ):** A en 5G y B en Wi-Fi desde la sesión 1 (el protocolo preveía Wi-Fi en los dos), para comprobar la comunicación entre redes distintas. Las mediciones de la sesión 1 se etiquetan «5G ↔ Wi-Fi». La prueba 9 se mantiene: consiste en intercambiar las redes.

### Sesión 1 · Pruebas 11, 1, 2, 10 y 3 (2026-12-12, 22:42–23:00 México) — ✅ cerrada con reservas (ver cierre complementario)

**Condiciones:** A en 5G con cargador; B en Wi-Fi (Q5-D1). Grabación de pantalla en los dos.

| # | Resultado | Observaciones |
|---|---|---|
| 11 | ⚠️ Parcial | Identidades, perfiles y búsqueda correctos. QR sin evaluar: la app no lee QR, pero F1 (prueba 10 del plan físico) lo leía con la **cámara del sistema** (`qsym://id/<QSYMID>`). Pendiente de completarlo así |
| 1 | ✅ | Una única conversación A–B en los dos iPhone |
| 2 | ✅ | 10/10, ≤ 3 s a simple vista, mismo orden |
| 10 | ✅ | 4/4, sin diferencias visuales |
| 3 | ⚠️ | **Dos ejecuciones.** La primera se vio afectada por un error humano (no se observó ningún fallo de QSym); se repitió. Segunda ejecución con la misma secuencia en los dos iPhone: B-008, A-008, B-009, A-009, B-010, A-010, B-011, A-011, B-012, A-012. **Desviación Q5-D2:** repetición no prevista. Se conservan los mensajes de los dos intentos. Pendiente de evaluar los 10 mensajes del primer intento con los mismos criterios |

- **Recuento:** 34 mensajes en cada iPhone (24 previstos + 10 del primer intento de la prueba 3).
- **Firebase → Uso:** 341 lecturas (+294), 32 escrituras (+32), 0 eliminaciones.
  - Las escrituras esperadas eran **≥ 35** (34 mensajes y la conversación); el registro muestra **32**. Como los 34 mensajes se ven en los dos iPhone, se atribuye provisionalmente al retraso de las métricas de *Uso*, sin darlo por resuelto. Se volverá a leer más tarde y se reconciliará con el recuento de *Firestore → Datos* en Q6.
  - Lecturas: ≈ 8,6 por mensaje, dentro de la estimación de ≈ 10 (Q0 §8.4).
- **Batería al final:** A 40 % (con cargador), B 36 %.
- **Mediciones de las grabaciones:** pendientes.

#### Cierre complementario de la sesión 1 (23:12 México)

| Punto | Resultado | Evaluación |
|---|---|---|
| C-1 · Primer intento de la prueba 3 | Error humano: los textos enviados desde A llevaban la letra B. Los 10 aparecen en los dos iPhone, una vez cada uno, en el mismo orden, con el orden de cada emisor conservado y todos en «Enviado». **Secuencia no transcrita**; coincidencia confirmada a simple vista | ✅ con la desviación Q5-D2 y **evidencia incompleta** (sin secuencia escrita). En Q6 se contrasta con el servidor (remitente y orden). Para los recuentos: hay mensajes `C5-B-0xx` **enviados por A** en el primer intento |
| C-2 · QR con la Cámara de iOS | Ilegible en los dos sentidos | **No es una regresión: es la limitación conocida R2 de F1.** `QRCodeView` no ha cambiado desde `identity-preview/v7`; el contenido (`QSymContactCode(...).payload` = `qsym://id/<QSYMID>`) lo verifican las pruebas unitarias en verde; la app no registra el esquema `qsym://`. F1 aprobó la prueba con esa limitación («la Cámara detecta el código pero no encuentra datos utilizables»), y la propuesta de un lector integrado quedó fuera de 001-C. Pendiente: que LF’AZ confirme que el síntoma es el mismo (lo detecta pero sin datos) |
| C-3 · Firebase → Uso | 353 lecturas (+12), 37 escrituras (+5), 0 eliminaciones | Ya llega a las ≥ 35 esperadas: lo que faltaba era el retraso de *Uso*. La reconciliación exacta queda para Q6 |

**Resultado de la sesión 1:** 1, 2, 3 y 10 ✅; 11 ✅ con la limitación R2. Sin fallos de QSym ni condiciones de detención. **Recuento: 34 mensajes.**

**Desviación Q5-D3 (antes de la sesión 2, decidida por LF’AZ):** el iPhone 15 Pro (A) tiene poco almacenamiento libre y la grabación de pantalla le causa problemas de rendimiento. Desde la sesión 2, solo se graba en B; en los dos iPhone se observa a simple vista. Los criterios funcionales y las condiciones de detención no cambian.
- **Qué se puede medir:** A → B (entrega, en la grabación de B) y la confirmación en B. B → A solo de forma orientativa.
- **Factor de confusión:** el almacenamiento casi lleno puede afectar a la caché y a la cola de salida de A (pruebas 4 y 5). Se anota el espacio libre de A al principio y al final de la sesión.

**Confirmación de C-2 (QR):** la Cámara detecta el código pero no encuentra datos utilizables, que es exactamente el síntoma de R2 en F1. Prueba 11 ✅ con la limitación R2.

### Sesión 2 · Sin conexión, pruebas 4, 5, 7 y 6 (2026-12-12, 23:22–23:34 México) — ✅ cerrada

**Condiciones:** A en 5G y B en Wi-Fi, los dos con cargador. Grabación solo en B (Q5-D3). Espacio libre de A: 24,93 GB al inicio y 24,89 GB al final; no es un factor relevante.

| # | Resultado | Observaciones |
|---|---|---|
| 4 | ✅ | 10/10 enviados solos al recuperar la red, sin pérdidas, duplicados ni desorden. Último recibido a las 23:25 |
| 5 | ✅ | 3/3 enviados solos al reabrir la app, sin pérdidas ni duplicados. Último recibido a las 23:28 |
| 7 | ✅ con observación O-3 | Los 47 mensajes disponibles desde la caché, en orden. El aviso «sin conexión» aparece y se retira solo al volver el Wi-Fi. Sin errores ni bloqueos |
| 6 | ✅ | 5/5 recibidos tras apagar y encender B. Identidad e historial conservados |

- **Recuento:** 52 mensajes en los dos iPhone, mismo orden, ninguno pendiente ni en error. Sin condiciones de detención.
- **Firebase → Uso (23:35):** 534 lecturas (+181), 55 escrituras (+18), 0 eliminaciones. Las **+18 escrituras coinciden exactamente con los 18 mensajes** de la sesión.
- **Batería al final:** A 57 % y B 50 %.

**Observación O-3 (interfaz, no funcional):** sin conexión, la conversación muestra el QSym ID del interlocutor en lugar de su nombre, y el nombre vuelve solo al reconectar.
- **Dato del código:** `ConversationViews.swift:272` muestra `row.profile?.displayName ?? row.other.formatted`.
- **Explicación:** el perfil del interlocutor se carga desde el servidor y no se guarda en la caché del dispositivo, así que sin red se usa el QSym ID como alternativa prevista.
- **Valoración:** no afecta a mensajes, aislamiento ni integridad. Es una propuesta de mejora para una etapa posterior (guardar el perfil del interlocutor en la caché), fuera del alcance de C5.

### Sesión 3 · Ajustes previos (2026-12-12)

- **9b no evaluada:** el iPhone 11 (B) no tiene datos móviles, solo Wi-Fi. La prueba 9 queda **parcial** (9a). Su cobertura entre redes distintas (5G ↔ Wi-Fi, en un solo sentido) también la aportan las sesiones 1 y 2 (Q5-D1).
- **Corrección aritmética de la prueba 8 (detectada por LF’AZ):** 52 + 10 (9a) + 58 = 120. Numeración: `C5-A-036` a `C5-A-064` y `C5-B-018` a `C5-B-046` (29 + 29). La numeración alternativa de las instrucciones (A hasta 059 y B hasta 041) solo sumaba 48 y daba 110: era un error de Claude.

### Sesión 3 · Redes y volumen, pruebas 9a y 8 (2026-12-13, 00:29–00:44 México) — ✅ cerrada con reservas

**Condiciones:** A en 5G y B en Wi-Fi, los dos con cargador. Grabación solo en B (Q5-D3).

| # | Resultado | Observaciones |
|---|---|---|
| 9a | ✅ | 10/10 en ≤ 3 s a simple vista, mismo orden, sin pérdidas, duplicados, errores ni bloqueos |
| 9b | No evaluada | B no tiene datos móviles. La prueba 9 queda **parcial** |
| 8 · integridad | ✅ | 58 mensajes nuevos (29 + 29), enviados en bloques seguidos porque el portapapeles universal se compartía entre los dos iPhone. 120 mensajes en los dos tras cerrar y relanzar QSym, mismo orden, sin huecos ni duplicados, numeración continua (salvo Q5-D2), todos en «Enviado». B fluido, sin caracteres perdidos |
| 8 · paginación | **No ejercitada (O-4)** | «Ver mensajes anteriores» no apareció en ningún iPhone: 0 pulsaciones en cada uno |

**O-4 · Paginación no ejercitada (comportamiento previsto, no un fallo):**
- **Diseño** (`ConversationSynchronizer`, SPEC §6.3):
  - la interfaz muestra primero la **caché propia**;
  - al abrir la conversación por primera vez sin cursor, se descargan los 50 más recientes;
  - después llega todo **en vivo** y se guarda en la caché;
  - el historial antiguo se pide al servidor solo si la caché indica que hay más (`hasOlderOnServer`), y solo entonces aparece el botón «Ver mensajes anteriores» (`ConversationViews.swift:98`).
- **Por qué no apareció:** los dos iPhone abrieron la conversación cuando estaba vacía (prueba 1) y recibieron los 120 en vivo, así que su caché los tiene todos y no hay nada que pedir.
- **Cuándo se ejercita:** al abrir con más de 50 mensajes y la caché vacía, es decir, en una reinstalación o en un dispositivo nuevo. Ese caso es la prueba 12 y la identidad desechable de Q0 §8.1, ambas **aplazadas**.
- **Cobertura automática** (en la CI en verde): `SyncEngineTests.swift:432-436` (primera página y dos `loadOlder`), `ConversationMessagingTests.swift:292-293` y `SecurityIsolationIntegrationTests.swift:269`.
- **Valoración:** la paginación del historial antiguo queda **sin validación física**, pendiente junto con la prueba 12. No es un fallo.

**O-5 · Desplazamiento inicial (interfaz, no funcional):** al abrir la conversación se ve primero el principio y después se desplaza solo hasta el final.
- **Dato del código:** `ConversationViews.swift:126-129`, `.onChange(of: items.last?.id)` → `withAnimation { proxy.scrollTo(last, anchor: .bottom) }`. El desplazamiento se hace con animación cuando se carga la caché, no antes.
- **Valoración:** propuesta para una etapa posterior (abrir ya en el final, sin animación), fuera de C5.

**Firebase → Uso (00:45):** 1 100 lecturas (+566) y 134 escrituras (+79), 0 eliminaciones.
- **Escrituras:** en la sesión hubo 68 mensajes, pero +79 escrituras (11 más). En total, 134 escrituras frente a ≥ 121 esperadas (120 mensajes y la conversación), es decir, **13 más**. En la sesión 2 coincidían exactamente.
- **Sin explicación atribuida.** Cada mensaje es un documento con un ID propio y se crea en una transacción que no hace nada si el documento ya existe, y no se ve ningún duplicado en los dos iPhone.
- **Se resuelve en Q6:** contar los documentos de `messages` de la conversación (deben ser exactamente 120) y los de `conversations` (exactamente 1). **Cualquier documento de más es un hallazgo que detiene el avance.**
- **Lecturas:** ≈ 8,3 por mensaje en la sesión, dentro de lo estimado.

**Batería al final:** A 89 % y B 98 %.

### Pausa antes de la sesión 4 (2026-12-13, decidida por LF’AZ)

- **La sesión 4 se suspende por la hora.** No se ha enviado ningún mensaje de F-1.
- **Desviación Q5-D4 (error humano, sesión 3):** se enviaron por accidente **dos mensajes de más**, `C5-A-065` y `C5-B-047`.
  - El recuento real de la sesión 3 es **122**, no 120. El recuento hecho a mano en esa sesión no los detectó.
  - No se borra ningún mensaje. **El recuento de referencia será el del servidor en Q6.**
- **Escrituras con el recuento corregido:** la sesión 3 tiene 70 mensajes y +79 escrituras (9 de más). En total, 134 escrituras frente a ≥ 123 esperadas (122 mensajes y la conversación), es decir, **11 de más**. Siguen sin explicación y se resuelven en Q6.
- **Nueva numeración de la sesión 4** (todo desde B):
  - F-1: `C5-B-048` a `C5-B-067`;
  - F-2: `C5-B-068` a `C5-B-087`;
  - F-3: `C5-B-088` a `C5-B-107`.
  - **Objetivo final: 182 mensajes.** En el servidor, Q6 debe contar 182 mensajes y 1 conversación. Por remitente: **70 de A y 112 de B**, suponiendo que el primer intento de la prueba 3 fueron 5 envíos de cada lado (pendiente de confirmar: los 5 de A llevaban la etiqueta «B»).
- **Sin cambios:** criterios, condiciones de detención y comprobaciones de Q6.

### Comprobación previa a la reanudación de la sesión 4 (2026-12-13, 09:19 México) ✅

- **Dispositivos:** los dos con 0.2.0 (5), `<prueba A>` y `<prueba B>` conservadas, 122 mensajes en cada uno, ninguno pendiente ni en error.
- **Prueba 3:** confirmado que el primer intento fueron 5 envíos de cada lado. Q6 debe encontrar **182 mensajes: 70 de A y 112 de B**, y 1 conversación.
- **Firebase → Uso:** 2 lecturas, 0 escrituras, 0 eliminaciones.
  - El contador se ha reiniciado desde la sesión 3, probablemente por el reinicio diario de las cuotas de Spark (medianoche del Pacífico, 02:00 en México). No es la ventana móvil de 24 h que se supuso en Q2.
  - **Consecuencia:** *Uso* solo sirve para el consumo de cada día. La reconciliación de Q6 se hace con los recuentos de documentos y con la suma de lo anotado en cada sesión del 12 de diciembre (134 escrituras).
- **Protecciones (Claude, solo lectura):**
  - verificador 18/18;
  - `APPLE_SIGNING_ENABLED=true` y `APPLE_UPLOAD_ENABLED=false`;
  - 0 variables de repositorio;
  - ninguna ejecución después de 49063464277;
  - `first-connection/v1` → `429aeca`, que es también la cabeza de First Connection;
  - `main` sin cambios (`c0e137e`).

### Sesión 4 · F-1, F-2 y F-3 (2026-12-13, 09:19–09:37 México) — ✅ cerrada

**Condiciones:** A en 5G y B en Wi-Fi, los dos con cargador. Grabación solo en B (Q5-D3); la fluidez de A se valoró a simple vista. **Método alterno:** un envío en B y un ciclo en A.

| # | Mensajes (B) | Ciclos en A | Resultado | Observaciones |
|---|---|---|---|---|
| F-1 | `C5-B-048`–`067` | 20/20 entrar y salir | ✅ 7/7 | Fluida. Persiste O-5. Terminó a las 09:29 |
| F-2 | `C5-B-068`–`087` | 20/20 segundo plano y vuelta | ✅ 7/7 | Fluida. Terminó a las 09:33 |
| F-3 | `C5-B-088`–`107` | 20/20 abrir y cerrar «Conversaciones» | ✅ 8/8 | Fluida. Limitación: solo hay una conversación. Terminó a las 09:37 |

- **Resultado final:** 182 mensajes en los dos iPhone, mismo orden, 1 conversación, sin pérdidas ni duplicados, ninguna congelación de más de 2 s, sin errores ni cierres, ninguno pendiente. Identidades conservadas.
- **Firebase → Uso (09:39):** 540 lecturas (+538), 76 escrituras (+76), 0 eliminaciones. Hubo 60 mensajes, así que hay **16 escrituras de más**.
- **Batería al final:** 100 % en los dos.
