# I-3 · Investigación de causa raíz y propuesta de corrección (C5 de 001-C)

> **Autorización:** LF’AZ autorizó la investigación de I-3, el registro de su tercera aparición, el
> registro de I-4 y una propuesta de corrección. **No se ha modificado código.** Todo lo de §1–§3 procede
> de la lectura del código y de los registros de CI existentes.
> **Q3b:** suspendido hasta resolver el bloqueo de CI (P1–P5 siguen aprobadas para su preparación).
> **Q4:** requiere antes la investigación de I-1, I-2, I-3 e I-4.

## 0. Conclusión

**Causa raíz de I-3, demostrada con los registros de las apariciones 2.ª y 3.ª:**
`TCPToggleProxy.startListener` espera **como máximo 5 s** a que el *listener* esté listo, **ignora el
resultado de esa espera** y devuelve el puerto que tenga el *listener* en ese momento. Si no llegó a
`.ready`, el puerto es el solicitado, `.any`, cuyo valor es **0**. El proxy se crea «con éxito» con el
puerto 0. El SDK se configura contra `127.0.0.1:0`, la conexión falla con `EADDRNOTAVAIL` (errno 49) y
la prueba lo informa como un error de la app (`.temporarilyUnavailable`).

- **Dónde está el defecto:** en el código de apoyo de las pruebas (`IntegrationTests/Support`).
- **Dónde no está:** ni en la app, ni en las reglas, ni en Firebase.
- **El entorno:** solo determina **cuándo** la espera supera los 5 s, no el defecto.

**La 1.ª aparición tiene otra firma y no se debe a este defecto** (§2.3). Propongo tratarla como una
incidencia aparte.

## 1. Código analizado

`IntegrationTests/Support/TCPToggleProxy.swift` (122 líneas, sin cambios desde `b388fd5`, sprint 001-B3).
Lo usan `NetworkInterruptionTests` y `PersistenceIntegrationTests`: dos proxys por cliente, Auth → 9099
y Firestore → 8080.

### 1.1 Ciclo de inicialización (punto 1)

```swift
init(targetPort:) {
    let first = try Self.startListener(on: .any, queue: queue)   // puerto dinámico
    port = first.port!.rawValue                                   // ← se fija aquí, para siempre
    ...
}
static func startListener(on port:, queue:) throws -> NWListener {
    ...
    listener.stateUpdateHandler = { state in
        switch state {
        case .ready: ready.signal()
        case .failed, .cancelled: failed.set(); ready.signal()
        default: break                                            // .setup y .waiting: ignorados
        }
    }
    listener.start(queue: queue)
    _ = ready.wait(timeout: .now() + 5)                           // ← resultado descartado
    if failed.value || listener.port == nil { listener.cancel(); throw NWError.posix(.EADDRINUSE) }
    return listener                                               // ← también si no llegó a .ready
}
```

### 1.2 Disponibilidad del listener (punto 2)

`startListener` solo considera fallo los estados `.failed` y `.cancelled`. No distingue:
- **tiempo agotado** sin llegar a `.ready`;
- **`.waiting(error)`**: el sistema no puede escuchar todavía.

En esos dos casos devuelve el listener como si estuviera listo.

### 1.3 Asignación y devolución del puerto dinámico (punto 3)

Con `on: .any`, el puerto real solo existe cuando el listener está enlazado (`.ready`). Antes,
`listener.port` devuelve el puerto solicitado, `.any`, cuyo valor es **0**, y no `nil`. Por eso la
comprobación `listener.port == nil` no lo detecta. El `init` fuerza el desempaquetado y guarda 0.

**Demostración en los registros:** el único origen del puerto que usa el SDK es `first.port!.rawValue`.
Las URL fallidas son `http://127.0.0.1:0/www.googleapis.com/identitytoolkit/…`. Por tanto, `init` no
lanzó error y `port` valía 0.

### 1.4 Condición de carrera que devuelve 0 (punto 4)

La carrera es entre `ready.wait(5 s)` y la llegada de `.ready`. Si `.ready` llega después de 5 s, el
`init` ya ha leído y guardado 0. Un `.ready` posterior no lo corrige, porque `port` es inmutable.

Medición en los registros: en `NetworkInterruptionTests.errorTaxonomy`, los dos proxys (Auth y
Firestore) se crean uno detrás de otro. Cada línea `nw_listener_socket_inbox_create_socket` marca el
arranque de un listener, así que la separación entre las dos primeras es lo que tardó en volver el
primer `startListener`.

| CI · intento | Resultado de la prueba | Separación entre el listener de Auth y el de Firestore |
| --- | --- | --- |
| 48458496729 · 1 | ✅ | 2,8 ms |
| 48458496729 · 2 | ✅ | 3,5 ms |
| 48466675076 · 1 (1.ª aparición) | ❌ `.timedOut` (otra causa, §2.3) | 2,8 ms |
| 48499985707 · 1 | ✅ | 3,1 ms |
| **48489344284 · 1 (2.ª aparición)** | ❌ puerto 0 | **20,4 s** |
| **48499985707 · 2 (3.ª aparición)** | ❌ puerto 0 | **6,0 s** |

- **Cuando funciona:** el listener está listo en milisegundos.
- **En las dos apariciones con puerto 0:** el primer `startListener` tardó **más de 5 s**. Se agotó la
  espera, devolvió `.any` = 0 y el SDK de Auth quedó configurado contra el puerto 0.

**Factor agravante (hipótesis, por confirmar con la reproducción):**
- `ready.wait` bloquea un hilo del *pool* cooperativo de Swift Concurrency, porque las pruebas son
  `async`. `ensureListener` también lo hace con `Thread.sleep`: hasta 50 × 0,1 s, más 5 s por intento.
- En un equipo con pocos núcleos y muchas pruebas en paralelo, esos bloqueos pueden retrasar a otras
  tareas, entre ellas la propia preparación del listener.
- La separación de 20,4 s (más de 5 s de espera) indica que el hilo tardó mucho más en volver a ejecutarse.

### 1.5 Comportamiento ante errores de inicialización (punto 6)

| Situación | Hoy | Consecuencia |
| --- | --- | --- |
| Tiempo agotado sin `.ready` | Devuelve el listener con puerto 0 | La prueba falla con un error de la **app** (`.temporarilyUnavailable` o `.timedOut`), que se confunde con un defecto del motor |
| `.waiting(error)` | Ignorado | Igual que el caso anterior |
| `.failed` después de `.ready` | Ignorado; el listener muere en silencio | Las conexiones siguientes se rechazan sin explicación |
| Reapertura tras `.refuse` (`ensureListener`) | Hasta 50 intentos; si fallan todos, **sale sin error** con `listener = nil` | El proxy queda «en forward» sin escuchar |
| Error lanzado | `NWError.posix(.EADDRINUSE)` para cualquier causa | Diagnóstico engañoso |

## 2. Las tres apariciones

### 2.1 Segunda aparición: CI 48489344284 · 1 (`9fa96e6`)

- `NetworkInterruptionTests.swift:28`, `.temporarilyUnavailable` a los 27 s.
- Registro: `nw_endpoint_flow_failed_with_error [C2 127.0.0.1:0 …]` y `failed to connect 1:49` (EADDRNOTAVAIL).
- Primer listener a las 07:00:59,58 y segundo a las 07:01:19,97: **20,4 s**.

### 2.2 Tercera aparición: CI 48499985707 · 2 (`c1dfda2`)

- Misma prueba, `.temporarilyUnavailable` a los 11 s.
- `http://127.0.0.1:0/www.googleapis.com/identitytoolkit/v3/relyingparty/signupNewUser`, errno 49.
- Primer listener a las 08:58:29,80 y segundo a las 08:58:35,84: **6,0 s**.

### 2.3 Primera aparición: CI 48466675076 · 1 (`3382c6e`), con otra firma

- **4 pruebas** fallaron con `.timedOut` a los 63–67 s. **Tres de ellas no usan `TCPToggleProxy`**
  (`IdentityIntegrationTests`, `IdentityRulesTests` e `IdentityRulesAuditTests`).
- En la prueba de red, los dos listeners se crearon con **2,8 ms** de diferencia: el proxy estaba
  listo. **No hay puerto 0** en todo el registro.
- **Corrección de lo informado antes:** en mi mensaje inicial sobre I-3 atribuí los errores
  «Connection refused» de `127.0.0.1:52490` a este fallo. Son de las 04:08:03, **posteriores** a los
  fallos (04:07:16–18), y corresponden a las pruebas de corte deliberado (`.refuse`), que los esperan.
- Lo que sí consta: el registro del proceso no muestra **ninguna actividad entre las 04:06:15 y las
  04:06:50** (35 s), y las cuatro pruebas, que dependen del alta en el emulador de Auth, agotaron su
  plazo a la vez.
- **Hipótesis (sin evidencia suficiente para atribuirla):** una parada general del proceso de pruebas,
  del emulador de Auth o del equipo. Pertenece a la misma familia que I-1 e I-2 (latencia o bloqueo
  del entorno de pruebas), no al defecto del puerto 0.

**Propuesta de clasificación (decide LF’AZ):**
- **I-3:** defecto de inicialización de `TCPToggleProxy` (puerto 0). Apariciones 2.ª y 3.ª. Causa raíz
  demostrada.
- **I-5 (nueva):** parada simultánea de 35 s o más con `.timedOut` en 4 pruebas. Antigua 1.ª aparición
  de I-3, con causa pendiente; se investiga junto con I-1 e I-2.

## 3. I-4, registro formal

| Campo | Valor |
| --- | --- |
| CI · intento | 48499985707 · 1 (`c1dfda2`, solo documentación) |
| Prueba | `QSymUITests.test00_DiagnosticsScreen` (`UITests/QSymUITests.swift:39`) |
| Síntoma | «Failed to get background assertion for target app with pid …: Timed out». XCUITest no consigue el control de la app recién lanzada en el simulador; la prueba falla a los 261 s. Las otras 7 pruebas de interfaz pasaron |
| Relanzamiento | Intento 2: 8/8 pruebas de interfaz en verde (aunque el trabajo falló por I-3) |
| Estado | Registrada; causa por investigar antes de Q4. No se atribuye al entorno |

## 4. Propuesta de corrección de I-3

**Principios fijados por LF’AZ:**
- no se aumenta ningún tiempo de espera arbitrariamente;
- no se deshabilitan pruebas;
- no hay reintentos que oculten el fallo;
- todo fallo de infraestructura debe **identificarse como tal**.

Solo cambian `IntegrationTests/Support/TCPToggleProxy.swift` y los dos puntos que lo crean, en
`NetworkInterruptionTests` y `PersistenceIntegrationTests`. No se toca código de la app.

| # | Cambio | Efecto |
| --- | --- | --- |
| C1 | **Disponibilidad explícita:** el listener solo se da por bueno en `.ready`. Tiempo agotado, `.waiting(error)`, `.failed` y `.cancelled` lanzan `TCPToggleProxy.Error.notReady(estado, ms)` | Desaparece el camino que devolvía un listener no listo |
| C2 | **Puerto validado:** el puerto se lee **en** `.ready`; si es 0 o no existe, se lanza `.invalidPort`. Nunca se fuerza el desempaquetado | El puerto 0 no puede salir del `init` |
| C3 | **Sin bloquear hilos de Swift Concurrency:** creación asíncrona (`static func start(targetPort:) async throws`, mediante continuación sobre `stateUpdateHandler`), en lugar de semáforo y `Thread.sleep` | Elimina el factor agravante de §1.4 |
| C4 | **Mismo límite, medido:** se conserva el límite de 5 s, sin ampliarlo. La latencia real hasta `.ready` se anota y se incluye en el error | Si la CI muestra latencias cercanas al límite, se decide **con datos** |
| C5 | **Reapertura tras `.refuse` con error explícito:** `ensureListener` pasa a ser asíncrona, sin bucle de 50 intentos con `sleep`. `setMode` lanza `.notReady` si no puede volver a escuchar, en lugar de salir en silencio | Sin proxys «en forward» que no escuchan |
| C6 | **Vigilancia tras `.ready`:** un `.failed` posterior se registra, y el siguiente `setMode` o acceso al puerto lo informa | Sin muertes silenciosas del listener |
| C7 | **Clasificación del fallo:** los asistentes de las pruebas envuelven estos errores como «Infraestructura de prueba: proxy no listo (estado, ms)» | Un fallo del proxy ya no aparece como `.temporarilyUnavailable` o `.timedOut` de la app |

**Qué no cambia:**
- `allowLocalEndpointReuse` y los modos `.forward`, `.refuse` y `.blackhole`;
- la reutilización del mismo puerto tras `.refuse`;
- los plazos de las pruebas y sus aserciones.

## 5. Reproducción y pruebas de regresión (punto 5)

La estación es Windows y no tiene `Network.framework`, así que la reproducción solo puede hacerse en
macOS. Propongo hacerla en la CI, en una rama aparte `investigation/i3-tcp-proxy`, creada desde `c1dfda2`.
- **Cómo se lanza:** `ci.yml` admite `workflow_dispatch`, así que se lanza a mano en esa rama. No afecta
  a la CI de `sprint/001-c-first-connection` ni se fusiona.

**Paso 1 · Demostrar el defecto con el código actual, antes de corregir:**

| Prueba nueva (`TCPToggleProxyTests`, sin emulador: destino un listener local de eco) | Esperado con el código **actual** | Esperado **corregido** |
| --- | --- | --- |
| R1 · **Determinista:** límite de disponibilidad inyectable solo en pruebas, fijado en 1 ms | Devuelve **puerto 0** | Lanza `.notReady` |
| R2 · **Determinista:** el destino no escucha y el modo es `forward` | Conexión cerrada | Igual, sin cambio de semántica (control) |
| R3 · **Carga:** 200 proxys creados en paralelo con el *pool* cooperativo saturado por tareas que bloquean | Algún puerto 0 o algún tiempo agotado; mide p50, p95 y máximo hasta `.ready` | Todos los puertos ≠ 0 y conectables, o un error `.notReady` explícito; mide lo mismo |
| R4 · **Reapertura:** `refuse` → `forward` repetido 100 veces | Algún caso sin listener y sin error | Siempre escucha, o lanza un error explícito |
| R5 · **Integridad de datos:** 1 MiB de eco por el proxy en `forward` | Bytes idénticos | Bytes idénticos |

- **El límite inyectable de R1** es un parámetro solo de pruebas que permite provocar el caso límite de
  forma determinista. No cambia el límite real de 5 s.
- **Si R1 y R3 no reproducen el defecto con el código actual,** me detengo y lo informo antes de corregir.

**Paso 2 · Corrección (§4) en la misma rama:** R1–R5 deben pasar.
- **Repetición:** `NetworkInterruptionTests` y `PersistenceIntegrationTests` se repiten **10 veces** en
  la CI de esa rama (`-test-iterations 10`). Se registran el número de fallos y las latencias hasta `.ready`.

**Paso 3 · Incorporación:** con evidencia y tu aprobación, se lleva a `sprint/001-c-first-connection`
en un commit independiente y se valida su CI. Las pruebas R1–R5 quedan como regresión permanente.

## 6. Relación con otras incidencias (hipótesis, sin atribución)

- `PersistenceIntegrationTests` también crea estos proxys. Los bloqueos de hilos de §1.4 (semáforo y
  `Thread.sleep`) podrían contribuir a picos de latencia en pruebas concurrentes.
- **I-2** (`transactionAliveBeyondGrace`, con un límite de 1 s por intento) está en ese archivo.
- Se comprobará en la investigación de I-1 e I-2, después de C3, comparando latencias. **No se da por
  resuelta I-1 ni I-2 por esta corrección.**

## 7. Decisiones para LF’AZ

| # | Decisión | Recomendación |
| --- | --- | --- |
| H1 | Aceptar la causa raíz de I-3 (§0–§2.2) | — |
| H2 | Reclasificar la 1.ª aparición como **I-5** (§2.3) | Sí |
| H3 | Autorizar la reproducción en la rama `investigation/i3-tcp-proxy` con `workflow_dispatch` (paso 1) | Sí |
| H4 | Autorizar la corrección C1–C7 y las pruebas R1–R5 en esa rama (paso 2), sin incorporarlas todavía | Sí |

**Sin cambios:**
- Firebase, protecciones, secretos y variables de distribución;
- `APPLE_UPLOAD_ENABLED=false`;
- sin etiquetas, builds ni distribuciones;
- Q3b suspendido y Q4 no autorizado.
