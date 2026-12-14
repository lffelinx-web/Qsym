# Q5 · Resultados de la validación física — Sprint 001-C, etapa C5

> **Estado:** **Q5 cerrado** (aprobado por LF’AZ el 2026-12-13). I-8 pasó a **E4** con tres reservas tras Q6 y la resolución de cierre de C5. Incorporado al repositorio con la consolidación de 001-C (K1), una vez saneado.
> **Versión publicada:** los nombres de usuario de prueba y de humo se sustituyen por marcadores (`<prueba A>`, `<prueba B>`, `<humo F1>`, `<humo Q3-1>`, `<humo Q3-2>`), y se omiten los fragmentos de identificadores y los datos de cuentas. Los recuentos y resultados no cambian.
> **Nota de consolidación (K1, 2026-12-13):** las autorizaciones, restricciones, propuestas y estados de este documento corresponden al momento en que se redactó y se conservan sin cambios como evidencia. Estado vigente: C5 y Q6 cerrados, I-8 en E4 con tres reservas, I-18 abierta y **First Connection — COMPLETED · INTERNAL PROTOTYPE** (ver `C5-REPORT-001-C5.md` §9).
> **Periodo:** 2026-12-12, 22:32, a 2026-12-13, 09:39 (México). **Build:** QSym 0.2.0 (5), `first-connection/v1` → `429aeca`.
> **Dispositivos:**
> - **A:** iPhone 15 Pro, `<prueba A>`, 5G;
> - **B:** iPhone 11, `<prueba B>`, Wi-Fi;
> - los dos con iOS 27.2.1.
>
> **Registro detallado:** `Q5-PROTOCOL-001-C5.md`, sección «Registro de ejecución».

## 1. Resultado

**Ninguna condición de detención en todo Q5**:
- ninguna pérdida ni duplicación observada;
- ningún desorden entre los dos iPhone;
- ningún acceso indebido;
- ninguna congelación;
- ningún `FAILED_PRECONDITION`;
- ningún cambio de identidad.

| # | Prueba | Resultado |
|---|---|---|
| Q5-1 | Actualización de 0.1.0 (4) a 0.2.0 (5) sin desinstalar | ✅ 7/7 en cada iPhone. Identidad, perfil, QR y sesión conservados |
| 1 | Abrir la conversación desde la búsqueda | ✅ |
| 2 | 10 mensajes alternos | ✅ ≤ 3 s a simple vista |
| 3 | 5 + 5 simultáneos | ✅ con Q5-D2 (dos ejecuciones; evidencia del primer intento sin transcribir) |
| 4 | 10 mensajes sin conexión | ✅ |
| 5 | Mensajes pendientes con la app cerrada | ✅ |
| 6 | Reinicio de B con mensajes por recibir | ✅ |
| 7 | Historial sin conexión | ✅ con O-3 |
| 8 | 120 o más mensajes | ✅ integridad. Paginación **no ejercitada** (O-4) |
| 9 | Redes cruzadas | **Parcial:** 9a ✅ y 9b no evaluada (B sin datos móviles) |
| 10 | Emoji, banderas, RTL, acentos | ✅ |
| 11 | Regresión de identidad | ✅ con la limitación conocida R2 de F1 (QR con la Cámara de iOS) |
| 12 | Reinstalación | **Aplazada** por excepción expresa. No se da por superada |
| F-1 | Entrar y salir de la conversación mientras llegan mensajes | ✅ 20/20 |
| F-2 | Segundo plano y vuelta mientras llegan mensajes | ✅ 20/20 |
| F-3 | Abrir y cerrar la lista de conversaciones mientras llegan mensajes | ✅ 20/20 (una sola conversación) |

**Recuento final observado:** 182 mensajes en los dos iPhone, en el mismo orden, y 1 conversación. **Pendiente de Q6:** el recuento en el servidor.

## 2. Evaluación de I-8 (congelación de la interfaz con los oyentes de mensajes)

- **Criterio físico de E3** (plan §7): F-1 a F-3 sin congelaciones, con los mensajes una vez y en orden.
- **Resultado:** 60 de 60 ciclos y 22 de 22 criterios superados. Las pruebas 4, 5, 6 y 7 confirman además la recuperación sin pérdidas ni duplicados.
- **Reservas:**
  - la fluidez de A se valoró a simple vista, sin grabación (Q5-D3);
  - se usó el método alterno, no una ráfaga real;
  - F-3 se hizo con una sola conversación, no con mensajes de otra.
- **Propuesta:** I-8 **cumple los criterios físicos de E3, con esas reservas**, a falta de que Q6 confirme que no hay documentos duplicados en el servidor. No se propone E4 (cierre) hasta Q6 y el informe de C5.

## 3. Desviaciones

| Id | Descripción |
|---|---|
| Q5-D1 | A en 5G y B en Wi-Fi desde la sesión 1, por decisión de LF’AZ |
| Q5-D2 | Prueba 3 ejecutada dos veces por error humano; en el primer intento, los textos de A llevaban la etiqueta «B». Se conservan los 20 mensajes |
| Q5-D3 | Sin grabación en A por su rendimiento al grabar (espacio libre medido: ≈ 24,9 GB). Grabación solo en B |
| Q5-D4 | Dos mensajes enviados por accidente en la sesión 3 (`C5-A-065` y `C5-B-047`); el recuento a mano no los detectó. La numeración se ajustó |

## 4. Observaciones (ninguna bloquea)

| Id | Descripción | Propuesta |
|---|---|---|
| Q5-O1 | TestFlight asignó la build al grupo interno «Yo» automáticamente (distribución automática del grupo) | Tenerlo en cuenta en futuras builds |
| O-3 | Sin conexión, la conversación muestra el QSym ID del interlocutor: su perfil no se guarda en el dispositivo | Guardar el perfil del interlocutor en la caché (etapa posterior) |
| O-4 | «Ver mensajes anteriores» no aparece mientras la caché tiene todo el historial. La paginación queda sin validación física (la cubren las pruebas automáticas) | Validarla junto con la prueba 12 |
| O-5 | La conversación se abre por el principio y se desplaza sola hasta el final | Abrir en el final, sin animación (etapa posterior) |

## 5. Consumo de Firebase (*Uso*, contador diario)

| Día (México) | Momento | Lecturas | Escrituras | Mensajes enviados |
|---|---|---|---|---|
| 12-dic | Inicio de Q5-0 | 21 | 0 | — |
| 12-dic | Fin de la sesión 3 (00:45 del 13) | 1 100 | 134 | 122 |
| 13-dic | Fin de la sesión 4 | 540 | 76 | 60 |
| **Total de Q5** | | **≈ 1 620** | **210** | **182** |

- **Lecturas:** ≈ 8,9 por mensaje, dentro de la estimación de ≈ 10. El máximo diario fue ≈ 2,2 % del límite de Spark, muy lejos del umbral del 20 %.
- **Escrituras:** se esperaban ≥ 183 (182 mensajes y la conversación) y hubo **210, es decir, 27 de más**. Por sesión: +2 en la 1, 0 en la 2, +9 en la 3 y +16 en la 4.
  - **Dato del código:** la app solo escribe en Firestore en tres sitios: crear la identidad, crear la conversación si no existe y crear cada mensaje si no existe. Todo va en transacciones que no escriben si el documento ya existe.
  - **Sin causa atribuida.** Se reconcilia en Q6.
- Si se descuenta la ventana del día 12 anterior a Q5 (21 lecturas), el total de lecturas es ≈ 1 620.

## 6. Pendiente para cerrar C5

1. **Q6**: comprobación de solo lectura en *Firestore → Datos* y reconciliación de las escrituras.
2. Informe de C5 con E3 por incidencia.
3. Prueba 12 y la paginación física, aplazadas fuera de C5.
