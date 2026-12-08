# Validación física F1 (P4): QSym 0.1.0 (4) · variante `identity`

> **Resultado: satisfactorio en lo informado, con 4 pruebas aún no concluyentes.** Confirmado por
> LF’AZ el 2026-12-07/08 en el iPhone 15 Pro (A) y el iPhone 11 (B).
>
> Protocolo: [P4-PHYSICAL-PROTOCOL-F1.md](P4-PHYSICAL-PROTOCOL-F1.md). Build:
> [DISTRIBUTION-RESULTS-F1-P3.md](DISTRIBUTION-RESULTS-F1-P3.md) (IPA `318d65ed…f960`).

## Evidencia confirmada por LF’AZ

- Dos identidades independientes creadas, una por iPhone (`@lfaz_prueba_a` y `@lfaz_prueba_b`).
- Rechazo de un nombre de usuario duplicado.
- Recuperación del perfil tras una desconexión y la reconexión.
- Búsqueda bidireccional por nombre de usuario y por QSym ID.
- Búsquedas con conexiones independientes: un iPhone por 4G y el otro por Wi-Fi.
- Persistencia de las dos identidades tras reiniciar por completo los dos iPhone.
- Inspección visual de Firestore: 3 documentos en `accounts`, 3 en `profiles` y 3 en `usernames`. Corresponden a las dos identidades físicas y a la identidad de humo de P2 (`@smoke_cq8v9opo`).

## Clasificación por prueba

| # | Prueba | Estado | Base |
| --- | --- | --- | --- |
| 1 | Primer arranque (pantalla de creación, servidor remoto) | ✅ Aprobada | Implícita en la creación de las dos identidades |
| 2 | Crear `@lfaz_prueba_a` | ✅ Aprobada | Confirmada |
| 3 | Nombre duplicado desde el otro iPhone | ✅ Aprobada | Confirmada |
| 4 | **Registro de B con corte de red durante la transacción** | ⚠️ **No concluyente** | Ver abajo |
| 5 | Búsqueda cruzada por `@usuario` y QSym ID | ✅ Aprobada | Confirmada, también por 4G y Wi-Fi. El caso «nombre inexistente» no se informó |
| 6 | Cerrar desde el selector y reabrir | ⚠️ Sin evidencia específica | Probablemente cubierta: el reinicio completo (7) es más estricto |
| 7 | Reinicio del iPhone | ✅ Aprobada | Confirmada en los dos |
| 8 | Abrir en modo avión: identidad en caché, nunca el formulario | ✅ Aprobada | «Recuperación del perfil tras desconexión y reconexión». La pantalla exacta sin conexión no se documentó con captura |
| 9 | Reconectar y reintentar | ✅ Aprobada | Misma evidencia que la 8 |
| 10 | QR leído con la cámara del otro iPhone (`qsym://id/<QSYMID>`) | ⚠️ Sin evidencia | No informada |
| 11 | Icono V2 en inicio, selector y TestFlight | ⚠️ Sin evidencia | No informada; el icono V2 sí se veía en las capturas de F0 |
| 12 | Desinstalar y reinstalar (informativa) | — No realizada | — |
| 13 | Actualizar a otra build (informativa) | — No aplica | No se ha distribuido una build posterior |

**Criterio de aceptación del plan (1 a 11):**
- **7 aprobadas:** 1, 2, 3, 5, 7, 8 y 9.
- **4 pendientes de evidencia:** 4, 6, 10 y 11.

### Por qué la prueba 4 no es concluyente

- **Lo que demuestra la evidencia:**
  - `@lfaz_prueba_b` existe una sola vez;
  - los recuentos 3/3/3 no muestran documentos sobrantes.
- **Lo que no demuestra:** que el corte ocurriera **mientras la transacción estaba en curso**. Activar el modo avión a mano puede llegar:
  - antes de que salga la petición, en cuyo caso no se escribe nada y se reintenta;
  - después de que el servidor confirme, en cuyo caso la identidad ya existe.

  Solo el caso intermedio, con la respuesta perdida tras confirmar, ejercita la restauración sin duplicar. Sin capturas de los mensajes intermedios no se sabe cuál de los tres ocurrió.
- **Lo que ya está cubierto, en el emulador y sin dispositivo**, por `IntegrationTests/NetworkInterruptionTests.swift` y las reglas:
  - respuesta perdida tras confirmar: el reintento recupera la identidad sin duplicar;
  - registro interrumpido sin confirmar: se reintenta solo tras comprobar que no existe;
  - resultado imposible de confirmar: `outcomeUnknown`, sin registros adicionales;
  - en el servidor, las reglas exigen las tres escrituras juntas: un registro parcial da 403 (P2, comprobación 6).
- **Para cerrarla físicamente** (propuesta): repetir con una identidad nueva y ficticia (`@lfaz_prueba_c`) en el iPhone 11. Activar el modo avión 0,5–1 s después de pulsar «Crear identidad» y capturar cada pantalla. Repetirlo hasta observar el mensaje «No se pudo confirmar si tu identidad se creó…» y su restauración. Después, ejecutar la comprobación de integridad.

## Datos de prueba existentes (ficticios; no se borran)

| Identidad | Origen |
| --- | --- |
| `@lfaz_prueba_a` | iPhone 15 Pro (P4) |
| `@lfaz_prueba_b` | iPhone 11 (P4) |
| `@smoke_cq8v9opo` · `ZC6XVV9377MTA61B` | pruebas de humo de P2 |

Los QSym ID de A y B no se registraron en este informe. La comprobación de integridad los
inventaría.
