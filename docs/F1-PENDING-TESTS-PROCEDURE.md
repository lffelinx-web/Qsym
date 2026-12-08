# F1 · Procedimiento seguro para completar las pruebas físicas pendientes

> **Estado: PREPARADO, NO EJECUTADO.** Cubre las pruebas 4, 6, 10 y 11 de P4 y la comprobación de
> integridad (opción A, por consola).
>
> **Condición de LF’AZ:** no eliminar ni comprometer las identidades actuales:
> - `@lfaz_prueba_a` en el iPhone 15 Pro (A);
> - `@lfaz_prueba_b` en el iPhone 11 (B).

## 0. Reglas de seguridad para A y B (obligatorias)

**Prohibido en A y B:**
- desinstalar QSym;
- «Descargar la app» desde Ajustes;
- restablecer ajustes o el llavero;
- cerrar la sesión de iCloud;
- restaurar el iPhone.

**Por qué:**
- La sesión anónima vive en el llavero de iOS, y es la única llave de cada identidad.
- Si se perdiera, la identidad quedaría intacta en Firestore, pero **ya no se podría usar** desde ese iPhone.
- No existe recuperación: la sesión es anónima y no tiene correo ni contraseña.
- La prueba 12 (desinstalar y reinstalar) **queda excluida de A y B**.

**Por qué la prueba 4 no puede hacerse en A ni en B:**
- Una sesión con identidad **no puede registrar otra**: la app y las reglas lo impiden («Esta sesión ya tiene una identidad QSym.»; P2, prueba 9).
- Repetir el registro exigiría una sesión nueva, y eso significa perder la actual.

## 1. Pruebas no destructivas en A y B (5 minutos)

| # | Dispositivo | Pasos | Esperado | Evidencia |
| --- | --- | --- | --- | --- |
| 6 | A y B | Deslizar QSym hacia arriba en el selector de apps y volver a abrirla | La misma identidad, sin formulario | Captura de cada iPhone |
| 10 | B lee A | En A, abrir «Mi identidad» y mostrar el QR. En B, abrir la **Cámara** de iOS y apuntar al QR **sin abrir el enlace**: basta con leer el texto del aviso | El texto es `qsym://id/` seguido del QSym ID de A, sin guiones y nada más | Captura de B con el aviso visible |
| 11 | A y B | Ver el icono en la pantalla de inicio, en el selector de apps y en TestFlight | Icono V2 oficial sin deformaciones | 3 capturas por iPhone |

Ninguna de estas pruebas escribe en Firestore ni toca la sesión.

## 2. Prueba 4 (corte de red durante el registro) sin tocar A ni B

### Opción 4-A · Tercer dispositivo (recomendada si hay uno disponible)

**Requisitos:**
- un iPhone o iPad con **iOS 26** y la app TestFlight, con acceso al grupo interno de QSym;
- que nunca haya tenido QSym instalada, para que no conserve ninguna sesión en el llavero.

Se crea **una** identidad ficticia nueva: `@lfaz_prueba_c`, nombre visible «Prueba C».

**Hay que contar con un solo intento por dispositivo:**
- el llavero de iOS **puede conservar** la sesión aunque se desinstale la app, así que no se puede garantizar una sesión limpia para repetir;
- si el registro termina, esa sesión ya tiene identidad.

Por eso hay que prepararlo bien:

1. Instalar la build 4 desde TestFlight.
2. **Activar la grabación de pantalla** desde el Centro de control. Es la evidencia de qué ocurrió exactamente.
3. **Opcional, para ampliar la ventana del corte:** conectarse a una red lenta, por ejemplo el punto de acceso de otro teléfono con poca cobertura.
4. Abrir QSym y escribir «Prueba C» y `lfaz_prueba_c`.
5. Pulsar «Crear identidad» y, **en menos de un segundo**, bajar el Centro de control y activar el modo avión.
6. Esperar 10 s, desactivar el modo avión y pulsar «Reintentar» o «Volver a comprobar» si aparece.
7. Detener la grabación.

**Clasificación del resultado** (revisando la grabación fotograma a fotograma):

| Lo observado | Qué pasó | ¿Cierra la prueba 4? |
| --- | --- | --- |
| «No hay conexión a internet. Tu identidad no se ha modificado.» y, al reintentar, perfil creado | Corte **antes** de llegar al servidor | Parcial: demuestra que no se escribe nada sin red |
| «No se pudo confirmar si tu identidad se creó…» o «No se pudo confirmar tu identidad.» y, al reconectar, perfil **restaurado** | Corte **durante** la transacción o con la confirmación perdida | **Sí, concluyente** |
| El perfil aparece sin ningún aviso | Corte **después** de la confirmación | No ejercita la interrupción |

En los tres casos, a continuación:
- comprobar en la consola (§3) que `@lfaz_prueba_c` existe **una sola vez**;
- comprobar que los recuentos pasan a 4/4/4.

### Opción 4-B · Sin dispositivo adicional: aceptar la evidencia combinada

Si no hay tercer dispositivo, la prueba 4 se cierra con evidencia **no física** y una reserva explícita:

| Evidencia | Qué demuestra |
| --- | --- |
| `IntegrationTests/NetworkInterruptionTests.swift` (CI, emulador) | La respuesta perdida tras confirmar se recupera sin duplicar; un registro sin confirmar solo se reintenta tras comprobar que no existe; `outcomeUnknown` no genera registros adicionales |
| Reglas en remoto (P2, comprobaciones 6 y 9–11) | Un registro parcial es imposible (403) y no puede haber una segunda identidad por sesión |
| Integridad por consola (§3) | No hay asociaciones huérfanas ni duplicadas en los datos reales |

**Reserva que queda escrita en el informe:** el temporizado físico del corte no se observó en un
dispositivo real.

## 3. Comprobación de integridad por consola (opción A, sin credenciales nuevas)

En *Firebase → lfaz-qsym-dev → Firestore Database → (default) → Datos*. Es **solo lectura**: no
editar ni borrar nada. Para cada documento de `accounts`:

1. Anotar **solo los 6 primeros caracteres** del UID (el ID del documento) y su `qsymId`.
2. Abrir `profiles/<qsymId>` y anotar `username`. Comprobar que el campo `qsymId` coincide.
3. Abrir `usernames/<username>` y comprobar que su `qsymId` es el mismo.

| UID (6) | `accounts.qsymId` | `profiles/<id>.username` | `usernames/<username>.qsymId` | ¿Coinciden? |
| --- | --- | --- | --- | --- |
| `jlvpXw` | `ZC6XVV9377MTA61B` | `smoke_cq8v9opo` | | |
| | | `lfaz_prueba_a` | | |
| | | `lfaz_prueba_b` | | |
| *(solo si 4-A)* | | `lfaz_prueba_c` | | |

**Además, comprobar que:**
- no hay ningún documento en `profiles` ni en `usernames` que no esté en la tabla, es decir, sin asociación;
- no hay dos `accounts` con el mismo `qsymId`;
- los recuentos son 3/3/3, o 4/4/4 con 4-A;
- en *Authentication → Usuarios* hay N cuentas anónimas. Puede haber más cuentas que identidades (sesiones de F0 o de diagnóstico), pero nunca una cuenta con dos identidades.

Son unas 9–12 lecturas. Se envía la tabla rellena, sin UID completos.

## 4. Qué enviarme

- Las capturas de las pruebas 6, 10 y 11.
- Para la prueba 4: la opción elegida (4-A o 4-B). Con 4-A, la grabación o sus capturas clave y la clasificación.
- La tabla de integridad.

Con eso actualizo [PHYSICAL-RESULTS-001-B.md](PHYSICAL-RESULTS-001-B.md) y propongo el cierre
definitivo de F1.
