# Plan de validación física: QSym 0.1.0 — Identity Preview

> **Estado: PREPARADO, NO EJECUTADO.** Requisitos:
> - las reglas publicadas por LF’AZ desde la consola, con huella `e5bd7ff5…c35d`, y las pruebas de humo superadas ([DEPLOYMENT-RULES-PLAN.md](DEPLOYMENT-RULES-PLAN.md));
> - una compilación interna instalada por TestFlight ([INTERNAL-DISTRIBUTION-PLAN.md](INTERNAL-DISTRIBUTION-PLAN.md)).
>   Para F1 es **0.1.0 (4), variante `identity`**, que sustituye a la 0.1.0 (3) de diagnóstico en
>   los dos iPhone ([PLAN-001-F1-IDENTITY-PREVIEW.md](PLAN-001-F1-IDENTITY-PREVIEW.md)).
>
> La sesión anónima de F0 (huellas `d86b·fcea` y `d007·3134`) sigue en el llavero de cada iPhone.
> Al instalar la build 4 la sesión se restaura y, como aún no tiene identidad, la prueba 1 muestra la
> pantalla de creación. La variante `identity` no muestra la huella; la continuidad de la sesión se
> comprueba con las pruebas 6, 7 y 13.
>
> Nada de esto puede verificarse en la CI.

## Entorno real de LF’AZ

| Elemento | Valor |
| --- | --- |
| Estación de desarrollo | Windows (sin Xcode): todo se compila en GitHub Actions (macOS) |
| Instalación | TestFlight, grupo interno «LF’AZ Identity Preview» |
| Dispositivo **A** | iPhone 15 Pro, iOS 26 |
| Dispositivo **B** | iPhone 11, iOS 26 |
| Backend | `lfaz-qsym-dev` (incrustado en la compilación Release; no hay variables de esquema) |
| Datos | Solo ficticios (`lfaz_prueba_*`) |

Antes de empezar, en cada iPhone, hay que anotar el modelo, la versión de iOS y el número de compilación que muestra TestFlight. Ese número debe coincidir con el informe del workflow.

## Pruebas

| # | Prueba | Disp. | Resultado esperado | Evidencia |
| --- | --- | --- | --- | --- |
| 1 | Primer arranque | A | Pantalla de creación y estado «Servidor accesible». **Nunca** «Local» ni «Emulador» | Captura |
| 2 | Crear `@lfaz_prueba_a` · «Prueba A» | A | Perfil con QSym ID y QR | Captura y QSym ID anotado |
| 3 | En B, intentar `@lfaz_prueba_a` | B | «Ese nombre de usuario ya está en uso». No se crea nada | Captura |
| 4 | **Registro de B con corte:** escribir `@lfaz_prueba_b`, pulsar «Crear identidad» y activar el modo avión de inmediato. Desactivarlo y pulsar «Reintentar» si se ofrece | B | Al reconectar hay una sola identidad, o «No se pudo confirmar» y después restauración. **Nunca dos** | Capturas y comprobación en la consola de Firebase (§ Consola) |
| 5 | Búsqueda cruzada por @usuario y por QSym ID | A↔B | Resultado exacto. Un nombre inexistente da «sin resultado» | Capturas |
| 6 | Cerrar la app desde el selector y abrirla | A | Misma identidad, sin formulario | Captura |
| 7 | Reiniciar el iPhone | A | Misma identidad tras el desbloqueo | Captura |
| 8 | Modo avión y abrir la app | A | Identidad en caché con «Sin conexión» o «No se pudo verificar». **Nunca** el formulario | Captura |
| 9 | Desactivar el modo avión y pulsar «Reintentar» | A | Identidad confirmada, sin aviso | Captura |
| 10 | Escanear el QR de A con la cámara de B | B | El texto es `qsym://id/<QSYMID>` y nada más | Captura |
| 11 | Icono V2 en la pantalla de inicio, en el selector de apps y en TestFlight | A y B | Icono oficial sin deformaciones, en las dos densidades de pantalla | Capturas |
| 12 | Desinstalar y reinstalar desde TestFlight | A | El llavero de iOS puede conservar la sesión anónima: anotar si se restaura la misma identidad | Captura y nota |
| 13 | Actualizar a una compilación posterior desde TestFlight (si se distribuye otra) | A | Misma identidad tras la actualización | Captura |

**Criterio de aceptación:** las pruebas 1 a 11 correctas. La 12 y la 13 son informativas.

**Ante cualquier fallo de autorización** o duplicado:

1. Detener las pruebas.
2. LF’AZ revierte las reglas a denegación total desde la consola (DEPLOYMENT-RULES-PLAN.md §5).
3. Registrar lo ocurrido.

No se borran usuarios ni datos.

## Consola de Firebase (solo lectura)

Tras la prueba 4, en *Firestore Database → (default) → Datos*, comprobar:

- `usernames/lfaz_prueba_b` → apunta a **un** `qsymId`.
- `profiles/<ese qsymId>` existe y no hay otro perfil con `username = lfaz_prueba_b`.
- *Authentication → Usuarios*: anotar cuántas cuentas anónimas nuevas hay. Puede haber más de una si se reinstaló la app, pero solo una identidad por cuenta.

## Registro

En `docs/PHYSICAL-RESULTS-001-B.md`:

- fecha, modelo, iOS y número de compilación de cada iPhone;
- el resultado de cada prueba con su captura;
- los QSym ID de prueba creados.
