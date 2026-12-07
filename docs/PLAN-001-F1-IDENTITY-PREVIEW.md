# Plan F1: identidades reales en `lfaz-qsym-dev` (QSym 0.1.0 — Identity Preview)

> **Estado: P1, P2 y P3 COMPLETADOS (2026-12-07: [REMOTE-SMOKE-RESULTS-F1.md](REMOTE-SMOKE-RESULTS-F1.md), [DISTRIBUTION-RESULTS-F1-P3.md](DISTRIBUTION-RESULTS-F1-P3.md)); P4 pendiente ([protocolo](P4-PHYSICAL-PROTOCOL-F1.md)).**
>
> Cada paso requiere una autorización explícita de LF’AZ.
>
> Estado al cerrar P2:
> - reglas de identidad publicadas el 2026-12-07 a las 23:08 UTC;
> - `APPLE_UPLOAD_ENABLED=false`;
> - PR #2 en borrador;
> - QSYK y QSYK Vault solo en fase conceptual.

**Objetivo:** que QSym registre identidades reales en `lfaz-qsym-dev` (nombre visible, `@usuario`
único, QSym ID y QR, con una sesión y una identidad por cuenta) y validarlo en remoto y en el
iPhone 15 Pro y el iPhone 11.

## Punto de partida (verificado el 2026-12-07)

| Elemento | Estado |
| --- | --- |
| F0 | cerrado y satisfactorio ([PHYSICAL-RESULTS-F0.md](PHYSICAL-RESULTS-F0.md)) |
| Código | `identity-preview/v7` (`daf2413`): mismo código de app, reglas y scripts que `HEAD` |
| Reglas | `firebase/firestore.rules`, SHA-256 `e5bd7ff55c3d2a28bc0873118b16a32ac5bdd433bda44dc5f4a1e6d79df7c35d` (auditadas en 001-B3) |
| Reversión | `firebase/firestore.rules.deny-all`, SHA-256 `61a677f499ec834831baa83231084490b63a58b64608ed103e24d711e00dbff5` |
| CI | verde; ensayo de despliegue en el emulador: identidad 16/16 y reversión 11/11 |
| Scripts de humo (sin red, Windows) | `--self-test` 13/13 y protecciones 16/16 |
| Firma y distribución | procedimiento de referencia ([INTERNAL-DISTRIBUTION-PLAN.md](INTERNAL-DISTRIBUTION-PLAN.md) §0) |
| Variante `identity` | existe en `distribute.yml` (`QSymDiagnostics=NO`). **Nunca se ha firmado:** es la única diferencia con la build 3, y cualquier fallo detiene la ejecución antes de subir |

## Secuencia propuesta

```
P1 Publicar reglas (LF’AZ, consola) ──► P2 Humo remoto ──► P3 Build 0.1.0 (4) identity ──► P4 Validación física
        │                                   │ ❌                  │ ❌                              │ ❌
        └───────────── reversión inmediata a denegación total (DEPLOYMENT-RULES-PLAN §5) ◄──────────┘
```

### P1. Despliegue controlado de las reglas (lo hace LF’AZ)

- **Vía:** consola de Firebase, vía A de [DEPLOYMENT-RULES-PLAN.md](DEPLOYMENT-RULES-PLAN.md) §3.A. Sin CLI ni credenciales administrativas.
- **Destino:** proyecto `lfaz-qsym-dev`, base de datos `(default)`, región `northamerica-south1`.
- **Antes de publicar:** comprobar la huella en Windows (§2.1); tiene que dar `e5bd7ff5…c35d`.
- **Al publicar:** anotar la hora UTC y la entrada del historial de reglas.
- **Lo que hago yo:** nada en remoto. Preparo el portapapeles si lo pides, y espero unos 2 minutos a que las reglas se propaguen.

### P2. Validación remota: pruebas de humo (las ejecuto yo desde la estación Windows)

```bash
bash scripts/remote/smoke-test.sh --remote "/c/Users/luisl/Downloads/GoogleService-Info.plist" --expect identity
```

- **Qué comprueba:** las 12 comprobaciones de DEPLOYMENT-RULES-PLAN §4, entre ellas:
  - accesos sin sesión denegados;
  - el registro atómico;
  - la búsqueda exacta;
  - el rechazo de una segunda identidad con la misma sesión;
  - la imposibilidad de sobrescribir la asociación.
- **Salvaguardas:**
  - solo REST contra `lfaz-qsym-dev`;
  - la clave de API y el token van a archivos temporales privados, nunca a la salida ni a los argumentos;
  - se detiene en la primera anomalía.
- **Efecto residual (no se borra):**
  - una cuenta anónima;
  - una identidad `@smoke_…`, cuyo QSym ID y nombre quedan registrados en el informe.
- **Criterio de parada:** cualquier ❌, una petición sin respuesta (`000`) o un comportamiento inesperado. Entonces LF’AZ revierte en el acto (§5.A) y yo verifico la reversión con `--expect deny-all` (§5.C).

### P3. Compilación interna 0.1.0 (4), variante `identity`

Se sigue el procedimiento de referencia sin cambios: `identity-preview/v7`, firma `local`, mismo
certificado y mismo perfil.

```powershell
gh variable set APPLE_UPLOAD_ENABLED --env testflight --repo lffelinx-web/Qsym --body true
gh workflow run distribute.yml --repo lffelinx-web/Qsym --ref identity-preview/v7 -f variant=identity -f build_number=4 -f signing_mode=local -f authorization=UPLOAD_INTERNAL_TESTFLIGHT
# LF’AZ aprueba el entorno «testflight»
# Al terminar, con cualquier resultado:
gh variable set APPLE_UPLOAD_ENABLED --env testflight --repo lffelinx-web/Qsym --body false
```

- **Build 4:** la siguiente libre (la 3 es la última subida). Si estuviera ocupada, la validación de Apple lo detecta antes de subir.
- **Comprobaciones dentro de la ejecución**, todas antes de subir:
  - `QSymDiagnostics=NO`;
  - los 6 binarios en NFC;
  - el perfil incrustado es `73c283f3…`;
  - Apple valida el IPA;
  - se sube ese mismo IPA, con su SHA-256 comprobado.
- **Después:** sanitización con el nombre real del certificado en el entorno protegido, limpieza completa del runner y `APPLE_UPLOAD_ENABLED=false` comprobado.
- **Por qué después de P2:**
  - con denegación total, la build 4 solo mostraría «El servidor rechazó la operación.» al crear una identidad;
  - subirla después evita que alguien la pruebe contra unas reglas que aún no estén validadas.
- **Paralelo posible:** si quieres adelantar tiempo, se puede lanzar en paralelo a P1 y P2 sin subir (`authorization` vacío). Supondría una ejecución y una aprobación más.

### P4. Validación física en los dos iPhone (la hace LF’AZ)

- **Pruebas:** las 13 de [PHYSICAL-VALIDATION-PLAN.md](PHYSICAL-VALIDATION-PLAN.md), con datos ficticios `lfaz_prueba_*`:
  - primer arranque;
  - alta de `@lfaz_prueba_a`;
  - nombre ya en uso desde el otro iPhone;
  - **registro de B con corte de red** (nunca dos identidades);
  - búsqueda cruzada por `@usuario` y por QSym ID;
  - cierre y reapertura, reinicio, modo avión y reintento;
  - QR (`qsym://id/<QSYMID>`);
  - icono;
  - reinstalación y actualización (estas dos, informativas).
- **Regresión de F0:** las pruebas 6 a 9 repiten persistencia, reinicio, desconexión y recuperación, ahora con identidad.
- **Consola de Firebase (solo lectura):** tras la prueba 4, `usernames/lfaz_prueba_b` apunta a un solo `qsymId`.
- **Criterio de aceptación:** pruebas 1 a 11 correctas.
- **Ante un fallo de autorización o un duplicado:** se detiene la validación y se revierte a denegación total.
- **Registro:** `docs/PHYSICAL-RESULTS-001-B.md`, con modelo, iOS, build, capturas y los QSym ID de prueba.

## Reversión (en cualquier momento)

- LF’AZ pega `firebase/firestore.rules.deny-all` en la consola y publica (§5.A).
- Yo verifico la reversión con `smoke-test.sh --expect deny-all` (§5.C).
- No se borra ningún dato: las identidades creadas quedan intactas pero inaccesibles.
- Firebase Auth anónimo sigue activo.
- La build 4 seguirá instalada y mostrará el rechazo del servidor sin escribir nada.

## Fuera de este plan

- **Producto:** fusionar el PR #2 e implementar QSYK o QSYK Vault.
- **Firebase:** activar Blaze o App Check, desactivar el proveedor anónimo, y borrar usuarios o datos de prueba.
- **Distribución:** distribución externa en TestFlight o envío a revisión.
- **Firma y código:** cambiar el procedimiento de firma, o modificar Galería, Horizonte u otras apps.

## Autorizaciones solicitadas

| Paso | Qué se autoriza | Quién lo ejecuta |
| --- | --- | --- |
| **P1** | Publicar `firestore.rules` (`e5bd7ff5…c35d`, `identity-preview/v7`) en `lfaz-qsym-dev` desde la consola | LF’AZ |
| **P2** | Pruebas de humo remotas `--expect identity`, con su residuo (1 cuenta anónima y 1 identidad `@smoke_…`), y la verificación `--expect deny-all` si hubiera reversión | Claude, desde la estación Windows |
| **P3** | Build 0.1.0 (4) `identity` desde `identity-preview/v7`, firma local, validación y subida del mismo IPA a TestFlight interno, con `APPLE_UPLOAD_ENABLED` activado solo durante esa ejecución | Claude lanza; LF’AZ aprueba el entorno |
| **P4** | Validación física de 13 pruebas con identidades ficticias `lfaz_prueba_*`, y su informe | LF’AZ prueba; Claude documenta |
