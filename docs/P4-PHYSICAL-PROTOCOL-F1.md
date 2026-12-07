# F1 · P4: protocolo de pruebas físicas · QSym 0.1.0 (4) `identity`

> **Para LF’AZ, en el iPhone 15 Pro (A) y el iPhone 11 (B).** Desarrolla las 13 pruebas de
> [PHYSICAL-VALIDATION-PLAN.md](PHYSICAL-VALIDATION-PLAN.md) con los textos reales de la app.
> Usa **solo** datos ficticios. Requiere la autorización de P4.

## Antes de empezar

1. **Instalar:** en TestFlight, instalar QSym **0.1.0 (4)** en A y en B. Sustituye a la build 3 de diagnóstico.
2. **Anotar en cada iPhone:** modelo, versión de iOS y número de compilación que muestra TestFlight (debe ser **4**).
3. **Red:** Wi-Fi o datos activos y modo avión desactivado.
4. **Consola de Firebase:** tenerla a mano, **solo para leer** (*Firestore Database → (default) → Datos*).
5. **Nombres de usuario:**
   - no usar `smoke_cq8v9opo`, que es el dato de prueba de P2;
   - los únicos nombres de esta sesión son `lfaz_prueba_a` y `lfaz_prueba_b`.

**Criterio de parada:** si en algún momento aparecen dos identidades para una misma persona o
nombre, o se puede leer o modificar algo que no debería:
1. Detener las pruebas.
2. Revertir las reglas a denegación total (DEPLOYMENT-RULES-PLAN §5.A).
3. Avisarme. No se borra nada.

## Pruebas

| # | Disp. | Pasos | Resultado esperado | Evidencia |
| --- | --- | --- | --- | --- |
| 1 | A | Abrir QSym por primera vez | Tras «Comprobando tu identidad…», la pantalla «**Crea tu identidad QSym**». Nunca un modo «Local» ni «Emulador» | Captura |
| 2 | A | Nombre visible `Prueba A`, nombre de usuario `lfaz_prueba_a`, pulsar «**Crear identidad**» | Perfil («Mi identidad») con nombre, `@lfaz_prueba_a`, QSym ID `XXXX-XXXX-XXXX-XXXX` y código QR | Captura; **anotar el QSym ID de A** |
| 3 | B | Abrir QSym; nombre `Prueba B`, usuario `lfaz_prueba_a`, «Crear identidad» | «**Ese nombre de usuario ya está en uso.**» No se crea nada y el formulario sigue disponible | Captura |
| 4 | B | Cambiar el usuario a `lfaz_prueba_b`, pulsar «Crear identidad» y **activar el modo avión de inmediato**. Esperar el mensaje, desactivar el modo avión y pulsar «Reintentar» o «Volver a comprobar» si aparece | Al reconectar, **una sola** identidad `@lfaz_prueba_b`. Mensajes intermedios aceptables: «No hay conexión a internet. Tu identidad no se ha modificado.», «No se pudo confirmar si tu identidad se creó…» o «No se pudo confirmar tu identidad.», seguidos de la restauración. **Nunca dos identidades** | Capturas de cada pantalla; **anotar el QSym ID de B**; comprobación en la consola (abajo) |
| 5 | A↔B | En «Buscar una identidad»: desde A buscar `@lfaz_prueba_b` y el QSym ID de B; desde B, `@lfaz_prueba_a` y el QSym ID de A; después `@lfaz_noexiste` | Resultado exacto en los cuatro casos; con el último, «**No existe ninguna identidad con ese usuario o ID.**» | Capturas |
| 6 | A | Cerrar QSym desde el selector de apps y abrirla | Misma identidad (`@lfaz_prueba_a`, mismo QSym ID), sin formulario | Captura |
| 7 | A | Reiniciar el iPhone, desbloquearlo y abrir QSym | Misma identidad | Captura |
| 8 | A | Activar el modo avión y abrir QSym | Identidad guardada con aviso «Sin conexión» o «No se pudo verificar tu identidad». **Nunca** el formulario de creación | Captura |
| 9 | A | Desactivar el modo avión y pulsar «Reintentar» | Identidad confirmada, sin aviso | Captura |
| 10 | B | Escanear con la cámara de B el QR de A | El texto leído es exactamente `qsym://id/<QSym ID de A, sin guiones>` y nada más | Captura |
| 11 | A y B | Ver el icono en la pantalla de inicio, en el selector de apps y en TestFlight | Icono V2 oficial, sin deformaciones, en los dos iPhone | Capturas |
| 12 *(informativa, hacer al final)* | A | Desinstalar QSym y reinstalar la build 4 desde TestFlight | Anotar qué pasa. El llavero de iOS puede conservar la sesión y restaurar `@lfaz_prueba_a`. Si aparece el formulario, **no crear otra identidad**: anotar y avisar | Captura y nota |
| 13 *(informativa)* | A y B | Si se distribuye otra build más adelante, actualizar | Misma identidad tras la actualización | Captura |

**Aceptación:** pruebas 1 a 11 correctas.

**Regresión de F0:**
- Las pruebas 6 a 9 repiten persistencia, reinicio, desconexión y recuperación, ahora con identidad.
- La sesión anónima de F0 sigue en el llavero de cada iPhone, y a ella se asocia la identidad que se cree.
- La build 4 no muestra la huella de sesión.

## Comprobación en la consola de Firebase (solo lectura, tras la prueba 4)

- `usernames/lfaz_prueba_b` existe y su `qsymId` es el QSym ID de B (sin guiones).
- `profiles/<QSym ID de B>` existe con `username: lfaz_prueba_b`, y no hay otro perfil con ese usuario.
- `usernames/lfaz_prueba_a` apunta al QSym ID de A.
- En *Authentication → Usuarios*, anotar cuántas cuentas anónimas hay:
  - la de P2;
  - la de F0 de cada iPhone;
  - posiblemente alguna más si se reinstaló la app.

  Lo esencial es que no haya ninguna con más de una identidad.

## Qué enviarme

Para cada prueba: ✅ o ❌, su captura y cualquier observación. Además:
- modelo, iOS y build de cada iPhone;
- los QSym ID de A y de B;
- lo observado en la consola.

Con eso redacto `docs/PHYSICAL-RESULTS-001-B.md` y el cierre de F1. Los datos `lfaz_prueba_*`
se conservan; no se borra nada sin autorización.
