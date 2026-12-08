# Validación física F1 (P4): QSym 0.1.0 (4) · variante `identity`

> **Resultado consolidado (2026-12-07): satisfactorio, con reservas documentadas.**
> - 9 de 11 pruebas aprobadas, 1 aprobada con una limitación registrada (10) y 1 cerrada por evidencia combinada con reserva (4).
> - Integridad referencial de Firestore comprobada por consola (opción A): 15/15 y cero discrepancias.
> - Pendiente: el recuento de usuarios en Firebase Authentication y la evidencia restante del icono (11).
>
> Dispositivos: iPhone 15 Pro (A) e iPhone 11 (B). Protocolo:
> [P4-PHYSICAL-PROTOCOL-F1.md](P4-PHYSICAL-PROTOCOL-F1.md) y
> [F1-PENDING-TESTS-PROCEDURE.md](F1-PENDING-TESTS-PROCEDURE.md). Build:
> [DISTRIBUTION-RESULTS-F1-P3.md](DISTRIBUTION-RESULTS-F1-P3.md) (IPA `318d65ed…f960`).

## Evidencia confirmada por LF’AZ

**Primera ronda (P4):**
- Dos identidades independientes creadas, una por iPhone (`@lfaz_prueba_a` y `@lfaz_prueba_b`).
- Rechazo de un nombre de usuario duplicado.
- Recuperación del perfil tras una desconexión y la reconexión.
- Búsqueda bidireccional por nombre de usuario y por QSym ID.
- Búsquedas con conexiones independientes: un iPhone por 4G y el otro por Wi-Fi.
- Persistencia de las dos identidades tras reiniciar por completo los dos iPhone.

**Segunda ronda (procedimiento seguro, sin tocar las identidades de A y B):**
- Prueba 6: cierre desde el selector y reapertura repetidos; funcionamiento correcto.
- Prueba 10: el QR se genera con el contenido esperado (ver limitación abajo).
- Prueba 11: icono V2 correcto en Inicio y en TestFlight del dispositivo fotografiado.
- Integridad referencial por consola (siguiente sección).

## Integridad referencial (opción A, consola)

Inspección manual de solo lectura hecha por LF’AZ. No se generaron credenciales ni tokens.

| Colección | Documentos |
| --- | --- |
| `accounts` | 3 |
| `profiles` | 3 |
| `usernames` | 3 |

| UID (parcial) | QSym ID | Username | displayName |
| --- | --- | --- | --- |
| `y0Uhi…` | `C8SSV0NF4BMY1E8T` | `lfaz_prueba_a` | Prueba A |
| `X3oiAf…` | `PRHHH849VWG575GS` | `lfaz_prueba_b` | Prueba B |
| `jlvpXw…` | `ZC6XVV9377MTA61B` | `smoke_cq8v9opo` | Smoke Test |

- **15 de 15** comprobaciones de campos satisfactorias.
- **Cero** discrepancias referenciales: cada cuenta apunta a un perfil existente, y cada perfil y su reserva de nombre se apuntan mutuamente.
- **Sin** perfiles ni reservas huérfanas entre los documentos inspeccionados.
- Una cuenta por perfil: los 3 UID son distintos y apuntan a 3 QSym ID distintos.
- Solo identidades ficticias.

**Pendiente:** el recuento de usuarios anónimos en *Authentication → Usuarios*. Puede haber más
cuentas que identidades (sesiones de F0 o de diagnóstico); lo que no puede haber es una cuenta con dos
identidades, y eso ya lo descarta la tabla anterior.

## Clasificación por prueba

| # | Prueba | Estado | Base |
| --- | --- | --- | --- |
| 1 | Primer arranque (pantalla de creación, servidor remoto) | ✅ Aprobada | Implícita en la creación de las dos identidades |
| 2 | Crear `@lfaz_prueba_a` | ✅ Aprobada | Confirmada |
| 3 | Nombre duplicado desde el otro iPhone | ✅ Aprobada | Confirmada |
| 4 | Registro con corte de red durante la transacción | ⚠️ **Cerrada por evidencia combinada (4-B), con reserva** | Ver abajo |
| 5 | Búsqueda cruzada por `@usuario` y QSym ID | ✅ Aprobada | Confirmada, también por 4G y Wi-Fi. El caso «nombre inexistente» no se informó |
| 6 | Cerrar desde el selector y reabrir | ✅ Aprobada | Confirmada por LF’AZ, repetida |
| 7 | Reinicio del iPhone | ✅ Aprobada | Confirmada en los dos |
| 8 | Abrir en modo avión: identidad en caché, nunca el formulario | ✅ Aprobada | «Recuperación del perfil tras desconexión y reconexión». La pantalla exacta sin conexión no se documentó con captura |
| 9 | Reconectar y reintentar | ✅ Aprobada | Misma evidencia que la 8 |
| 10 | QR con `qsym://id/<QSYMID>` | ✅ Aprobada **con limitación** | El QR se genera con el contenido esperado. La Cámara de iOS lo detecta, pero informa que no encontró datos utilizables |
| 11 | Icono V2 en inicio, selector y TestFlight | ✅ Aprobada en lo aportado | Correcto en Inicio y TestFlight del dispositivo fotografiado. Sin evidencia del selector ni del otro iPhone |
| 12 | Desinstalar y reinstalar (informativa) | — No realizada | Prohibida en A y B: destruiría la sesión de su identidad |
| 13 | Actualizar a otra build (informativa) | — No aplica | No se ha distribuido una build posterior |

### Limitación de la prueba 10 (QR)

- **Hecho observado:** la Cámara de iOS detecta el código, pero dice que no encontró datos utilizables.
- **No se atribuye una causa definitiva.** Como dato del código, sin concluir nada: la app no registra el esquema `qsym://` ni gestiona la apertura de enlaces. Las pruebas unitarias sí verifican el contenido exacto del QR.
- **Propuesta para una etapa posterior** (fuera de 001-C): un lector de QR integrado en QSym que valide `qsym://id/<QSYMID>` con el analizador existente y abra la búsqueda de ese perfil.

### Prueba 4: evidencia combinada (opción 4-B) y reserva

**Reserva explícita:** no existe validación física concluyente de un corte de red **durante** la
transacción de registro. No se repitió en A ni en B para no comprometer sus identidades, y no se usó
un tercer dispositivo.

**Evidencia que la sustituye:**
- **Emulador** (`IntegrationTests/NetworkInterruptionTests.swift`, en la CI de cada commit):
  - respuesta perdida tras confirmar: el reintento recupera la identidad sin duplicar;
  - registro interrumpido sin confirmar: se reintenta solo tras comprobar que no existe;
  - resultado imposible de confirmar: `outcomeUnknown`, sin registros adicionales.
- **Servidor:** las reglas exigen las tres escrituras juntas; un registro parcial da 403 (P2, comprobación 6).
- **Remoto:** la integridad por consola no muestra duplicados ni documentos huérfanos tras todos los registros reales.
- **Físico parcial:** el registro de `@lfaz_prueba_b` con corte de red dejó una única identidad coherente.

**Cómo levantar la reserva más adelante:** la opción 4-A de
[F1-PENDING-TESTS-PROCEDURE.md](F1-PENDING-TESTS-PROCEDURE.md), en un tercer dispositivo.

## Datos de prueba existentes (ficticios; no se borran)

| Identidad | QSym ID | Origen |
| --- | --- | --- |
| `@lfaz_prueba_a` | `C8SSV0NF4BMY1E8T` | iPhone 15 Pro (P4) |
| `@lfaz_prueba_b` | `PRHHH849VWG575GS` | iPhone 11 (P4) |
| `@smoke_cq8v9opo` | `ZC6XVV9377MTA61B` | pruebas de humo de P2 |

Las capturas originales no se publican: pueden contener datos personales o UID completos. Este
informe solo cita los primeros caracteres de cada UID.
