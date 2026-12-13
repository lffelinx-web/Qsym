# Q6 · Procedimiento de comprobación de solo lectura y reconciliación — Sprint 001-C, etapa C5

> **Estado:** **ejecutado y cerrado**; cierre aprobado por LF’AZ el 2026-12-13. Integridad confirmada. I-18 abierta (causa indeterminada, sin impacto observado en la integridad durante Q6). La comprobación de métricas de Google Cloud no se autorizó. Incorporado al repositorio con la consolidación de 001-C (K1), una vez saneado.
> **Versión publicada:** los nombres de usuario de prueba y de humo se sustituyen por marcadores (`<prueba A>`, `<prueba B>`, `<humo F1>`, `<humo Q3-1>`, `<humo Q3-2>`), y se omiten los fragmentos de identificadores y los datos de cuentas. Los recuentos y resultados no cambian.
> **Nota de consolidación (K1, 2026-12-13):** las autorizaciones, restricciones, propuestas y estados de este documento corresponden al momento en que se redactó y se conservan sin cambios como evidencia. Estado vigente: C5 y Q6 cerrados, I-8 en E4 con tres reservas, I-18 abierta y **First Connection — COMPLETED · INTERNAL PROTOTYPE** (ver `C5-REPORT-001-C5.md` §9).
> **Quién:** LF’AZ, en la consola de Firebase (proyecto `lfaz-qsym-dev`). **Solo lectura.**
> **Prohibido en Q6:** editar, añadir o borrar documentos; cambiar reglas, índices o configuración; enviar mensajes.

## 0. Reglas

- **Solo lectura.** En el visor de datos no se pulsa «Añadir», «Editar» ni «Eliminar».
- **El visor de la consola consume lecturas.** Se anota *Uso* al principio y al final.
- **No se publica** ningún QSym ID, UID ni captura. Al informe van solo recuentos y «coincide» o «no coincide».
- **Detención:** cualquier documento de más (mensaje o conversación), un remitente desconocido o una identidad nueva no prevista. Ante cualquiera de ellos, se registra y no se sigue sin evaluarlo.

## 1. Valores esperados

| Dato | Esperado | Fuente |
|---|---|---|
| Documentos en `conversations` | **2**: la conversación A–B y la de humo de Q3 (`dm1_<…>_<…>`) | Q3 §3 |
| Conversaciones de A (`members` contiene el QSym ID de A) | **1** | Q5 |
| Mensajes en `conversations/<A–B>/messages` | **182** | Q5 |
| … con `senderId` = A | **70** | Q5 (65 numerados + 5 del primer intento de la prueba 3) |
| … con `senderId` = B | **112** | Q5 (107 numerados + 5) |
| … con otro `senderId` | **0** | — |
| Mensajes en la conversación de humo | **1** | Q3 §3 |
| Documentos en `usernames` | Los mismos que antes de Q5. **Ninguno nuevo** con fecha del 12 o el 13 de diciembre | Q5 no creó identidades |

## 2. Pasos

**Q6-0 · Inicio.** Anota *Firebase → Uso* (lecturas, escrituras y eliminaciones) con la hora.

**Q6-1 · Conversaciones.** En *Firestore → Datos*, colección `conversations`:
- anota el número de documentos;
- identifica la conversación A–B: su ID es `dm1_` seguido de los dos QSym ID ordenados;
- comprueba que `members` contiene exactamente esos dos IDs y que `createdAt` corresponde a la sesión 1 (2026-12-12, alrededor de las 22:4x de México; en la consola puede mostrarse en otra zona horaria).

**Q6-2 · Recuento de mensajes.** En la subcolección `messages` de la conversación A–B, usa el **constructor de consultas** de la consola (*Query builder*), sin filtros. Anota el número de resultados.
- **Si la consola no muestra el recuento,** no cuentes a mano: avísame y buscamos otra vía de solo lectura.
- **Nota:** el campo `body` no tiene índice (exención de Q1), así que **no se puede filtrar por texto**. Se filtra por remitente.

**Q6-3 · Recuento por remitente.** Con el mismo constructor:
- filtro `senderId == <QSym ID de A>` → anota el número;
- filtro `senderId == <QSym ID de B>` → anota el número;
- comprueba que **A + B = total**.

**Q6-4 · Identidades.** En la colección `usernames`, anota cuántos documentos hay y confirma que no aparece ningún nombre nuevo desde el inicio de Q5. Los esperados son `<prueba A>`, `<prueba B>`, los dos `smoke_…` de Q3 y los anteriores a Q3, si los hay.

**Q6-5 · Fin.** Anota *Uso* con la hora.

## 3. Reconciliación de las escrituras

| Dato | Valor |
|---|---|
| Escrituras anotadas en Q5 | 134 (12-dic) + 76 (13-dic) = **210** |
| Documentos que debió crear Q5 | 182 mensajes + 1 conversación = **183** |
| Diferencia | **27** (sesiones: +2, 0, +9, +16) |

**Interpretación según el resultado de Q6:**
- **Si Q6 encuentra exactamente 183 documentos de Q5:** las 27 escrituras de más **no crearon datos**. No hay duplicación ni impacto en la integridad. Se registra como una diferencia de medición sin causa atribuida (no se atribuye sin evidencia) y se cierra la condición de detención.
  > *Nota de consolidación (K1):* esta interpretación se fijó antes de ejecutar Q6 y se conserva como evidencia. Al cerrar Q6 se precisó que los recuentos confirman que no hay documentos de más, pero no descartan modificaciones de documentos existentes. I-18 sigue abierta, de causa indeterminada y sin impacto observado en la integridad durante Q6.
- **Si Q6 encuentra más documentos:** es un hallazgo que **detiene el avance**. Se analiza qué documentos sobran a partir de sus IDs, su remitente y su hora, sin borrar nada.

**Comprobación opcional (requiere autorización aparte, porque amplía Q6):** en *Google Cloud Console → Monitoring → Metrics Explorer*, la métrica `firestore.googleapis.com/document/write_count` desglosada por tipo de operación (`op`) indicaría, también en solo lectura, si las escrituras de más fueron creaciones o actualizaciones. Solo se propone si Q6 no basta para cerrar la reconciliación.

## 4. Lo que se me pasa

1. *Uso* al inicio y al final.
2. El número de documentos de `conversations` y si la de A–B tiene los `members` correctos.
3. El total de mensajes de A–B, el número de A y el de B.
4. El número de documentos de `usernames` y si hay alguno nuevo.
5. Cualquier anomalía, descrita sin IDs.

---

## Registro de ejecución

### Resultados preliminares (2026-12-13)

| Paso | Resultado | Esperado | Evaluación |
|---|---|---|---|
| Q6-0 (09:57) | 615 lecturas · 85 escrituras · 0 eliminaciones | — | **+9 escrituras desde el cierre de la sesión 4 (09:39, 76) sin envíos de mensajes.** Ver más abajo |
| Q6-1 | 2 conversaciones; `members` correctos; `createdAt` el 12-dic a las 22:44 | 2 | ✅ (22:44 = sesión 1, prueba 1) |
| Q6-2 | 182 mensajes | 182 | ✅ |
| Q6-3 | 70 de A, 112 de B, suma exacta | 70 + 112 | ✅ |
| Q6-4 | 5 en `usernames`: A, B y tres `smoke_…` | Ver contraste | ✅, pendiente de confirmar los nombres |

**Contraste de las cinco identidades con los registros anteriores a Q5:**

| `usernames` | Origen | Registro |
|---|---|---|
| `<prueba A>`, `<prueba B>` | Identidades físicas de F1 | PHYSICAL-RESULTS-001-B |
| `<humo F1>` | Humo remoto de F1 (P2) | REMOTE-SMOKE-RESULTS-F1 §70-71; F1-CLOSURE-REPORT §143 («las 3 identidades son ficticias») |
| `<humo Q3-1>`, `<humo Q3-2>` | Humo de mensajería de Q3 | Q3-RESULTS §3 |

- **Nombres que no deben aparecer:** los cuatro de los intentos rechazados en Q3 (ver Q3-RESULTS).
- **Integridad:** los 183 documentos que debía crear Q5 (182 mensajes y 1 conversación) están, sin ninguno de más, en `conversations`, `messages` y `usernames`.

**Escrituras posteriores a la sesión 4:** +9 entre las 09:39 y las 09:57, sin mensajes enviados. Escrituras pendientes de explicar: 27 + 9 = **36**.
- Puede ser retraso del panel de *Uso*, como en la sesión 1, o escrituras que no son mensajes.
- **Por qué se amplía la comprobación:** el código de la app escribe en `accounts`, `profiles`, `usernames`, `conversations` y `messages`, y en las tres colecciones ya contadas no hay nada de más. Por eso se comprueban también las colecciones raíz y los recuentos de `profiles` y `accounts`, siempre en solo lectura y dentro de «verificación de identidades».

### Resultados finales (2026-12-13, 09:57–10:29 México) — ✅ integridad confirmada

| Paso | Resultado | Evaluación |
|---|---|---|
| Q6-0 | 615 lecturas · 85 escrituras · 0 eliminaciones | — |
| Q6-1 | 2 conversaciones: la de humo de Q3 y la A–B. `members` exactos; `createdAt` 12-dic 22:44 | ✅ |
| Q6-2 | 182 mensajes, contados con el constructor de consultas | ✅ |
| Q6-3 | A 70 · B 112 · suma 182 · ningún remitente desconocido | ✅ |
| Q6-4 | Colecciones raíz: las 4 esperadas. `accounts` 5 · `profiles` 5 · `usernames` 5, que coinciden con F1 (3) y Q3 (2). Ninguno de los 4 nombres rechazados en Q3. Ninguna identidad nueva | ✅ |
| Q6-5 (10:29) | 2 500 lecturas (+1 885) · 86 escrituras (+1) · 0 eliminaciones | Lecturas del visor y del constructor de consultas; el día queda en el 5 % del límite de lecturas |

- Entre las 09:39 y las 09:57, QSym estaba en segundo plano en los dos iPhone.
- Durante Q6 se abrieron ventanas de edición en la consola y se cerraron sin aplicar cambios.
- No se hicieron modificaciones, eliminaciones ni envíos.

**Reconciliación de escrituras:**

| Concepto | Escrituras |
|---|---|
| Anotadas desde Q5 hasta el final de Q6 | 134 + 86 = **220** |
| Documentos creados por Q5 (182 mensajes y 1 conversación) | **183** |
| Escrituras sin documento correspondiente | **37**: Q5 27 + 9 con la app en segundo plano + 1 durante Q6 |

- **Sin impacto observado en la integridad durante Q6.** Los recuentos no descartan modificaciones de documentos existentes.
  - No hay ningún documento de más en las cinco colecciones de la app.
  - La app solo crea documentos con transacciones que no escriben si el documento ya existe, y los documentos de identidad no han cambiado de número.
  - No hay eliminaciones.
- **Causa: sin determinar.** No se atribuye ni al panel de *Uso* ni a la app.
  - En contra de que sea solo retraso del panel: hubo escrituras con la app en segundo plano y sin envíos.
  - Las ventanas de edición de la consola se cerraron sin guardar y no se puede afirmar que escribieran.
- **Registro:** nueva incidencia **I-18** (escrituras registradas en *Uso* sin documento correspondiente), abierta, de causa indeterminada y sin impacto observado en la integridad durante Q6. La consulta de métricas de Google Cloud, que separaría creaciones de actualizaciones, sigue fuera de lo autorizado.

**Q6 queda propuesto para su cierre:** los recuentos y la integridad son correctos.
