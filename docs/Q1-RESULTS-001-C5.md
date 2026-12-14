# Q1 · Resultados — C5 de 001-C (First Connection)

> **Autorización:** solo Q1, «Configuración de índices de Firebase», tras aprobarse formalmente Q0
> ([resultados](Q0-RESULTS-001-C5.md)).
> **Candidato a la distribución 0.2.0 (5):** `d61b99d`, aceptado por LF’AZ con la CI 48354132651. Queda sujeto a las validaciones posteriores.
> **Ejecución:** manual, por LF’AZ, en la consola de Firebase del proyecto `lfaz-qsym-dev`, el 2026-12-09.
> **Supervisión y contraste:** Claude, a partir del registro y las capturas de LF’AZ. Las capturas
> no se publican porque contienen datos de la cuenta; aquí solo constan los valores.
> **Estado:** Q1 completado. Q2 y los pasos siguientes **no se han ejecutado** y esperan autorización expresa
> ([procedimiento de Q2](Q2-PROCEDURE-001-C5.md)).

## 0. Resumen

| # | Comprobación | Resultado |
| --- | --- | --- |
| 1 | Índice compuesto de `conversations` igual al archivo aprobado | ✅ Habilitado (§2) |
| 2 | Exención de `messages.body` igual al archivo aprobado | ✅ Registrada (§3) |
| 3 | Reglas desplegadas sin cambios | ✅ La última publicación sigue siendo la de identidad, del 2026-12-07 a las 23:08 UTC (§4) |
| 4 | Operaciones pendientes en Firebase | ✅ Ninguna en ejecución |
| 5 | Consumo | ✅ +20 lecturas en la ventana de 24 h, sin atribución exclusiva a Q1 (§5) |

**Lo que no se hizo:**
- No se publicaron reglas ni se tocaron las protecciones de GitHub.
- No hay etiquetas, builds ni fusiones.
- No se cambió la indexación automática de la base de datos ni ningún otro campo.

**Lo que sigue igual:**
- `APPLE_UPLOAD_ENABLED=false` y Firebase en Spark.
- Las identidades y los datos existentes.
- Los dos iPhone: no se reinstaló nada.

## 1. Archivo aprobado

`firebase/drafts/001-c/firestore.indexes.json`, SHA-256 `f21de03ee6a8b8bb3587ac80298c2ad6a1946a2bf6a3bb30b3be155a4e902654`
(383 bytes). Es la misma huella registrada en Q0 §4 y en el commit `d61b99d`. Coincide con la especificación,
SPEC-001-C §7.

```json
{
  "indexes": [
    { "collectionGroup": "conversations", "queryScope": "COLLECTION",
      "fields": [ { "fieldPath": "members", "arrayConfig": "CONTAINS" },
                  { "fieldPath": "createdAt", "order": "DESCENDING" } ] }
  ],
  "fieldOverrides": [
    { "collectionGroup": "messages", "fieldPath": "body", "indexes": [] }
  ]
}
```

## 2. Índice compuesto: contraste con el archivo

| Atributo | Archivo aprobado | Consola (LF’AZ) | |
| --- | --- | --- | --- |
| Colección | `conversations` | `conversations` | ✅ |
| Campo 1 | `members`, `arrayConfig: CONTAINS` | `members` · Arrays | ✅ |
| Campo 2 | `createdAt`, `order: DESCENDING` | `createdAt` · Descendente | ✅ |
| Campo implícito | — (no se declara) | `__name__` · Descendente, añadido por Firestore | ✅ Esperado (ver nota) |
| Alcance | `queryScope: COLLECTION` | Colección | ✅ |
| Estado | — | **Habilitado** | ✅ |
| ID | — | `CICAgOjXh4EK` | Informativo |

**Nota sobre `__name__`:**
- Firestore añade siempre `__name__` al final de un índice compuesto, con la dirección del último campo.
- El archivo no lo declara, igual que la mayoría de los archivos de índices; `firebase deploy` lo trataría como el mismo índice.
- Es lo que hace estable el orden cuando dos conversaciones tienen el mismo `createdAt`.

**No hay ningún otro índice compuesto en el archivo.** Las consultas de `messages` (`orderBy(createdAt)`, `orderBy(__name__)`) usan los índices simples automáticos de `createdAt`, que no se tocaron.

## 3. Exención de `messages.body`: contraste con el archivo

| Atributo | Archivo aprobado | Consola (LF’AZ) | |
| --- | --- | --- | --- |
| Colección | `messages` | `messages` | ✅ |
| Campo | `body` | `body` | ✅ |
| Alcance *Colección* | `indexes: []`, sin índices | Ascendente, Descendente y Matrices **deshabilitados** | ✅ |
| Alcance *Grupo de colecciones* | `indexes: []`, sin índices | Deshabilitados, como ya estaban por la configuración automática | ✅ |

- **Ámbito:** el ID de colección `messages` abarca todas las subcolecciones con ese nombre. En el modelo de 001-C solo existe `conversations/{cid}/messages`.
- **Efecto esperado:** `body` no ocupa espacio de índice ni genera escrituras de índice (SPEC §7 y §8). Ninguna consulta de la app filtra ni ordena por `body`.

## 4. Reglas desplegadas

| Comprobación | Resultado |
| --- | --- |
| Última publicación visible | 2026-12-07, 17:08 h de México = **23:08 UTC** |
| Corresponde a | El despliegue de las reglas de identidad (F1 · P1), `firebase/firestore.rules`, `e5bd7ff5…c35d` |
| Publicaciones posteriores | Ninguna |

Los índices no conceden acceso a nada. Con las reglas de identidad, la mensajería sigue denegada en el servidor hasta Q2.

## 5. Consumo

Captura de *Firebase → Uso*. Todos los valores son de la ventana de **últimas 24 horas**, no de la cuota del día.

| Métrica | Antes (11:59) | Después (12:15) | Diferencia |
| --- | --- | --- | --- |
| Lecturas | 32 | 52 | +20 |
| Escrituras | — | — | — |
| Eliminaciones | — | — | — |
| Listeners máximos | 2 | 2 | 0 |
| Conexiones máximas | 2 | 2 | 0 |
| Autorizaciones | 4 | 4 | 0 |
| Rechazos | 1 | 1 | 0 |
| Errores | — | — | — |

*«—»: sin valor numérico visible.*

**Interpretación:**
- Las +20 lecturas **no se atribuyen en exclusiva a Q1**. En esos 16 minutos también estuvo abierta la consola, y los dos iPhone con la 0.1.0 (4) pueden leer.
- La creación de índices y exenciones se cobra como trabajo de índice, no como lecturas de documentos.
- Respecto a la cuota diaria de Spark (50 000 lecturas), son el **0,04 %**.

**Referencia anterior**, registrada por LF’AZ el mismo día de 09:54 a 09:56: 20 lecturas en 24 h y 194 en 30 días. Es el punto de partida de la reconciliación de Q0 §8.4.

**Almacenamiento:** no aparece en las capturas. Se intentará anotar en Q6.

## 6. Cronología

Hora de México (UTC−6). Las horas son las de las capturas, no necesariamente el instante exacto de cada operación.

| Hora local | UTC | Evento |
| --- | --- | --- |
| 11:59 | 17:59 | Registro inicial de consumo |
| 12:00 | 18:00 | Inicio de la configuración |
| 12:01 | 18:01 | Formulario del índice compuesto configurado |
| 12:06 | 18:06 | Creación del índice en ejecución |
| 12:08 | 18:08 | Configuración de la exención |
| 12:10 | 18:10 | Exención registrada |
| 12:11 | 18:11 | Verificación del alcance *Grupo de colecciones* |
| 12:12 | 18:12 | Índice **Habilitado** |
| 12:14 | 18:14 | Verificación de la fecha de publicación de las reglas |
| 12:15 | 18:15 | Registro posterior de consumo. Firebase no indica operaciones en ejecución |

## 7. Alcance y límites de la verificación

- **Cómo se hizo el contraste:** contra lo que LF’AZ observó y registró en la consola. No hubo una lectura automática de la configuración remota: no se usa la CLI ni credenciales administrativas, como en Q1 de la propuesta.
- **Verificación funcional pendiente:** que el índice sirve a la consulta real (lista de conversaciones sin `FAILED_PRECONDITION`, §15 P6) se comprueba en **Q3**, con el humo remoto `--expect messaging`. Ahora no puede comprobarse, porque las reglas actuales deniegan esa consulta antes de que llegue a usar el índice.
- **Antes de Q2:** conviene confirmar de nuevo que el índice sigue en *Habilitado* (procedimiento de Q2, paso 0).

## 8. Riesgos y observaciones

| Riesgo | Estado |
| --- | --- |
| `outcomeUnknown` intermitente en la integración C4 (Q0 §10) | En vigilancia. No se ha repetido. Se investiga antes de Q4 si vuelve a aparecer |
| Índice creado, pero sin ejercer hasta Q3 | Previsto (§7) |
| Lecturas de 24 h sin atribución por operación | Se reconcilian en Q6 (Q0 §8.4) |
| Los índices no se revierten en Q-R | Correcto: no conceden acceso. Si hubiera que retirarlos, sería un paso aparte con autorización |

## 9. Siguiente paso

**Q2, publicación de las reglas 001-C:** necesita autorización expresa de LF’AZ y sigue el
[procedimiento de Q2](Q2-PROCEDURE-001-C5.md), con sus verificaciones de integridad y su reversión.
