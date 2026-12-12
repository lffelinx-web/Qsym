# C5 · Aceptación experimental condicionada de First Connection (001-C)

> **Decisión de LF’AZ (opción R2):** aceptación experimental condicionada, **exclusivamente aplicable a First Connection**.
> - Limitada a una futura **distribución experimental entre los dos dispositivos de prueba**, previa revisión y autorización independientes de Q3b y Q4.
> - **No declara que E2 cumpla su criterio original** (una única CI de First Connection completamente satisfactoria). Se registra como **E2-X**, un estado distinto que no sustituye a E2.
> - Q3b sigue suspendido hasta su autorización; Q4 no está autorizado; `APPLE_UPLOAD_ENABLED=false`.

## 1. Commit evaluado

**`af4e35a`**: First Connection tras la fusión de la PR #5. Árbol `079dd24`.

| Ejecución | Contexto | Mismo contenido que `af4e35a` | Resultado |
|---|---|---|---|
| **49011092834** | CI de la PR #5 (fusión de `b83588b` sobre `4d406a6`) | **Sí**: árbol idéntico (`b83588b` y `af4e35a` tienen el árbol `079dd24`; la base no cambió antes de fusionar) | **Todos los trabajos obligatorios en verde en una misma ejecución**, con 0 omitidas |
| **49015866244 · 1** | First Connection (`push`) | Es `af4e35a` | Falla `ios`: I-16 en `test01a` y 3 fallos derivados |
| **49015866244 · 2** | Relanzamiento autorizado como excepción al §2.2 | Es `af4e35a` | Falla `ios`: reaparición de I-6 e I-10 en `SyncEngineTests` |

**Por qué esto no es el criterio original de E2:** la única ejecución completamente satisfactoria se hizo en el contexto de la PR, no sobre First Connection. En First Connection, los dos intentos fallaron, cada uno en una parte distinta.

## 2. Evidencia combinada por trabajo obligatorio

| Trabajo | 49011092834 (PR #5) | 49015866244 · 1 | 49015866244 · 2 |
|---|---|---|---|
| Windows (herramienta de firma, privacidad, detención inmediata) | ✅ 160/160 | ✅ | ✅ |
| I-3 · R3 × 5 y R4 | ✅ | ✅ | ✅ |
| Unitarias (12, 30, 37, 111, 6, 39) | ✅ | ✅ | ❌ 3 de `SyncEngineTests` (I-6, I-10) |
| Integración (65) | ✅ I-14: 1245 ms | ✅ I-14: 180 ms | ✅ I-14: 587 ms |
| Interfaz (8) | ✅ | ❌ I-16 en `test01a` + 3 derivadas | ✅ |
| Reglas: ensayo de despliegue y reversión, reglas candidatas, detención inmediata del humo | ✅ | — (no llegaron a ejecutarse tras el fallo de las pruebas) | — (ídem) |
| Omitidas (`QSYM_REQUIRE_NO_SKIPS=1`) | 0 | 0 en lo ejecutado | 0 en lo ejecutado |

**Señales de un equipo de CI extremadamente lento en los dos fallos:**
- **Intento 1:** 73,5 s hasta la primera pantalla (unos 10 s habitualmente).
- **Intento 2:** unos 24 s con el proceso de pruebas casi parado (3 muestras del planificador en 28 s).

**No se atribuye definitivamente al entorno.**

## 3. Garantías verificadas y pendientes

### 3.1 Verificadas (CI con emulador y pruebas unitarias; sin fallos de estas garantías en ninguna ejecución de C5)

| Garantía | Evidencia |
|---|---|
| **Aislamiento entre identidades** | Cambio de identidad en la misma instancia: 0 violaciones en las 3 ejecuciones de `af4e35a` y en las 20 repeticiones de 48999163717, con vigilancia continua. Aislamiento de la caché y del outbox (C3/C4); auditoría de reglas; denegación (403) siempre `notAllowed` |
| **Sin duplicados** | Deduplicación por `MessageID` (`alreadyStored`); en 49015866244 · 2, 16/16 clasificaciones de `SyncEngineTests` sin documento duplicado; D1–D3 de I-9 |
| **Integridad del estado** | Ningún mensaje sale de `sent` (16/16 en 49015866244 · 2; I-6 e I-9) |
| **Entrega** | Mensajería bidireccional byte a byte; 50 mensajes sin conexión entregados una vez y en orden; persistencia y red 20/20 (C5) |
| **Sin bloqueo del producto (I-8)** | Regresiones de I-8 (mensajes y lista de conversaciones) en verde en todas las ejecuciones desde la integración; la variante anterior se bloqueaba (E1) |
| **Reglas y seguridad del servidor** | Reglas 001-C publicadas en Q2; humo remoto 36/36 en Q3; ensayo de despliegue y reversión; batería negativa de reglas en verde (49011092834) |
| **Infraestructura de pruebas (I-3/I-11)** | R3 × 5 y R4 en verde en todas las ejecuciones |

### 3.2 Pendientes

| Pendiente | Dónde se resuelve |
|---|---|
| Una CI de First Connection completamente satisfactoria (criterio original de E2) | Siguiente cambio en First Connection o etapa posterior. No se declara cumplida |
| Comportamiento en dispositivos reales: red móvil, segundo plano, relanzamientos, latencia de Firestore real | Q5 (protocolo físico §7 del plan), F-1 a F-3 de I-8 |
| Prueba física 12 (reinstalación) | Aplazada por decisión de LF’AZ; no se da por superada |
| Incidencias abiertas: I-1/I-7, I-2, I-6, I-10, I-12, I-13, I-14, I-15, I-16 | Siguen registradas y vigiladas; **ninguna se declara resuelta** |
| Consumo real frente a la cuota de Spark | Q6 |

## 4. Condiciones de detención inmediata

Detienen el avance en cualquier etapa (CI, Q3b, Q4, Q5 o Q6) y vuelven a la decisión de LF’AZ:
- **Pérdida de mensajes:** un mensaje confirmado que no llega, o que desaparece de la caché propia.
- **Duplicación efectiva:** más de un documento por `MessageID`, o un mensaje mostrado dos veces.
- **Acceso entre identidades:** una identidad que recibe, guarda, muestra o envía mensajes de otra.
- **Bloqueo del producto:** la app que deja de responder, sin que sirva el reintento ni el relanzamiento.

Se añaden a las de §8 del plan, que siguen vigentes.

## 5. Alcance y límites de esta aceptación

**Aplica:**
- solo al contenido de `af4e35a`, que es el mismo árbol (`079dd24`) que `b83588b`. La etiqueta de Q4 se propone sobre `b83588b`, el único de los dos con una CI con éxito, como exige `scripts/dist/verify-ref.sh` (plan, §10, paso 4);
- solo a una distribución experimental a los dos iPhone de prueba (`@lfaz_prueba_a`, `@lfaz_prueba_b`), con textos ficticios.

**No aplica:**
- a una distribución pública, a otros usuarios ni a otro sprint;
- al resto de criterios del plan, que no cambian.

**Q3b y Q4** necesitan cada uno su propia revisión y autorización. **Producción y pruebas sin cambios.**
