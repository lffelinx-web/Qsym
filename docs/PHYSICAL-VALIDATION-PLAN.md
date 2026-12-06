# Plan de validación física (dos iPhone)

> **Estado: PREPARADO, NO EJECUTADO.** Requiere dispositivos físicos, firma de desarrollo de LF’AZ y las reglas desplegadas (DEPLOYMENT-RULES-PLAN.md). Nada de esto puede verificarse en la CI.

**Material:** iPhone A e iPhone B con iOS 26, instalados desde Xcode (firma de desarrollo del equipo de LF’AZ), `QSYM_BACKEND=remote` en el esquema local y `GoogleService-Info.plist` local. Solo datos ficticios.

| # | Prueba | Dispositivo | Resultado esperado | Evidencia |
| --- | --- | --- | --- | --- |
| 1 | Primer arranque | A | Pantalla de creación, estado «Servidor accesible» | Captura |
| 2 | Crear `@lfaz_prueba_a` · «Prueba A» | A | Perfil con QSym ID y QR | Captura y QSym ID anotado |
| 3 | Crear `@lfaz_prueba_b` | B | Identidad distinta (otro QSym ID) | Captura |
| 4 | B intenta `@lfaz_prueba_a` (antes de crear la suya) | B | «Ese nombre de usuario ya está en uso» | Captura |
| 5 | Búsqueda cruzada por @usuario y por QSym ID | A↔B | Resultado exacto | Capturas |
| 6 | Cerrar la app desde el selector y abrirla | A | Misma identidad, sin formulario | Captura |
| 7 | Reiniciar el iPhone | A | Misma identidad tras el desbloqueo | Captura |
| 8 | Modo avión y abrir la app | A | Identidad en caché con el aviso «Sin conexión» o «No se pudo verificar». **Nunca** el formulario | Captura |
| 9 | Desactivar el modo avión y pulsar «Reintentar» | A | Identidad confirmada, sin aviso | Captura |
| 10 | Corte durante el registro: modo avión justo después de pulsar «Crear identidad» | B (instalación limpia) | Al reconectar: una sola identidad, o «No se pudo confirmar» y luego restauración. Nunca dos | Capturas y consulta en la consola |
| 11 | Escanear el QR de A con la cámara de B | B | El texto es `qsym://id/<QSYMID>` y nada más | Captura |
| 12 | Desinstalar y reinstalar | A | El llavero de iOS puede conservar la sesión: anotar si se restaura la misma identidad | Captura y nota |
| 13 | Icono V2 en la pantalla de inicio y en el selector de apps | A y B | Icono oficial sin deformaciones | Capturas |

**Criterio de aceptación:** las pruebas 1–11 y 13 correctas. La 12 es informativa.

**Registro:** fecha, modelo e iOS de cada iPhone, commit instalado y resultado de cada paso en `docs/PHYSICAL-RESULTS-001-B.md`.
