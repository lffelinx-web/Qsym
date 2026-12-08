# Plan de despliegue de reglas de Firestore (lfaz-qsym-dev)

> **Estado: PREPARADO, NO EJECUTADO.** No se modifica el proyecto remoto sin la aprobación explícita de LF’AZ. Hoy `lfaz-qsym-dev` tiene **denegación total**.
>
> **Actualización del 2026-12-07 (cierre de F0), para la autorización de F1:**
> - **Commit de referencia:** `identity-preview/v7` (`daf2413`). `firebase/firestore.rules` sigue siendo `e5bd7ff5…c35d`, idéntico en `HEAD`.
> - **CI:** verde. Ensayo en el emulador: identidad 16/16 y reversión 11/11 (CI de `1c60969`).
> - **Sin red, en la estación Windows:** `smoke-test.sh --self-test` 13/13 y `test-smoke-guards.sh` 16/16.
> - **Comprobado en los dos iPhone:** la app detecta la denegación total actual («Servidor accesible · denegado por reglas»).
> - **Plist para las pruebas de humo:** `GoogleService-Info.plist` de `lfaz-qsym-dev`, solo en local, fuera del repositorio.
> - **Secuencia completa y criterios de parada:** [PLAN-001-F1-IDENTITY-PREVIEW.md](PLAN-001-F1-IDENTITY-PREVIEW.md).

## 0. Destino autorizado (único)

| Campo | Valor |
| --- | --- |
| Project ID | `lfaz-qsym-dev` |
| Database ID | `(default)` |
| Región | `northamerica-south1` |
| Plan | Spark (sin Blaze, sin App Check) |

Cualquier otro proyecto o base de datos queda fuera de este plan. El script de humo se niega a ejecutarse si el `PROJECT_ID` del plist no es `lfaz-qsym-dev`.

## 1. Artefactos

| Archivo | Uso | SHA-256 |
| --- | --- | --- |
| `firebase/firestore.rules` | Reglas de identidad (001-B2, auditadas en el 001-B3, con U+061C) | `e5bd7ff55c3d2a28bc0873118b16a32ac5bdd433bda44dc5f4a1e6d79df7c35d` |
| `firebase/firestore.rules.deny-all` | Reversión: denegación total, idéntica al estado remoto actual | `61a677f499ec834831baa83231084490b63a58b64608ed103e24d711e00dbff5` |
| `firebase.deny-all.json` | Configuración de la CLI para la reversión (apunta al archivo anterior) | — |
| `scripts/remote/smoke-test.sh` | Pruebas de humo posteriores (REST, sin SDK) | — |

La huella anterior (`9e58064c…ab85e`, cierre del 001-B3) queda **sustituida**: no debe desplegarse.

Lo que la CI comprueba en cada ejecución:

- `firestore.rules` coincide con `firestore.rules.sha256` y compila en el emulador.
- **Ensayo completo en el emulador** (`scripts/ci/check-deployment-procedure.sh`):
  - Con `firebase.json` se cargan las reglas de identidad y se ejecuta `smoke-test.sh --emulator --expect identity`.
  - Con `firebase.deny-all.json` se carga la reversión y se ejecuta `smoke-test.sh --emulator --expect deny-all`.
  - Es el mismo script y son los mismos archivos que se usarán en remoto. Solo cambia el destino.

Los finales de línea están fijados en LF (`.gitattributes`: `* text=auto eol=lf`). En la estación Windows de LF’AZ (`core.autocrlf=true`) se comprobó que la copia de trabajo conserva LF, así que la huella calculada en Windows es la misma que en la CI.

## 2. Requisitos previos (todos obligatorios)

1. Aprobación escrita de LF’AZ de este despliegue, con la huella `e5bd7ff5…c35d` y el commit de referencia.
2. CI en verde para ese commit, incluido el paso «Ensayo de despliegue y reversión de reglas (emulador)».
3. Persona responsable con rol de propietario o editor en `lfaz-qsym-dev`, autenticada **en su propia máquina**: en la consola web o con `firebase login`. **Nunca** con tokens en la CI, cuentas de servicio ni credenciales en el repositorio.
4. `GoogleService-Info.plist` disponible solo en local, fuera del repositorio, para las pruebas de humo.
5. Git for Windows instalado (incluye Git Bash con `bash` y `curl` ≥ 7.55). Ya está en la estación de LF’AZ: Git 2.55, bash 5.3 y curl 8.21.

### 2.1 Comprobación de huellas en Windows (PowerShell)

Desde la raíz del repositorio, en el commit aprobado:

```powershell
git rev-parse HEAD
(Get-FileHash firebase\firestore.rules -Algorithm SHA256).Hash.ToLower()
(Get-FileHash firebase\firestore.rules.deny-all -Algorithm SHA256).Hash.ToLower()
```

Deben salir `e5bd7ff55c3d2a28bc0873118b16a32ac5bdd433bda44dc5f4a1e6d79df7c35d` y `61a677f499ec834831baa83231084490b63a58b64608ed103e24d711e00dbff5`. Si no coinciden, **no se despliega**.

### 2.2 Autocomprobación del script de humo (sin red)

En Git Bash, desde la raíz del repositorio:

```bash
bash scripts/remote/smoke-test.sh --self-test
```

Debe terminar con `0 fallidas`. Se ejecutó en la estación Windows de LF’AZ: 13 correctas y ningún resto temporal. Las protecciones completas se comprueban con `bash scripts/remote/testing/test-smoke-guards.sh` (16 casos, sin red).

## 3. Despliegue

**Decisión de LF’AZ: la publicación se hace manualmente desde la consola (vía A).** No se despliega por CLI ni se solicitan credenciales administrativas. La vía B se conserva solo como referencia, y la CI la ensaya contra el emulador.

### 3.A Consola de Firebase

1. Copiar las reglas al portapapeles (PowerShell, raíz del repositorio):
   ```powershell
   Get-Content firebase\firestore.rules -Raw -Encoding UTF8 | Set-Clipboard
   ```
2. Abrir https://console.firebase.google.com → proyecto **lfaz-qsym-dev** → *Firestore Database*.
3. Comprobar que la base de datos seleccionada es **(default)**, en la región `northamerica-south1`.
4. Ir a la pestaña *Reglas*. Seleccionar todo el contenido del editor (Ctrl+A) y pegar (Ctrl+V).
5. Comprobar dos cosas en el editor:
   - Empieza por `rules_version = '2';` y termina con el bloque `match /{document=**} { allow read, write: if false; }`.
   - El editor no marca ningún error.
6. Pulsar **Publicar**. Anotar la hora UTC y la entrada nueva del historial de reglas, en el panel lateral de la pestaña.

### 3.B CLI de Firebase (referencia; no autorizada para este despliegue)

```powershell
npx --yes firebase-tools@15.38.1 login
npx --yes firebase-tools@15.38.1 deploy --only firestore:rules --project lfaz-qsym-dev
```

- La salida debe nombrar `firebase/firestore.rules` y el proyecto `lfaz-qsym-dev`.
- `--only firestore:rules` publica solo las reglas: ni índices ni ninguna otra cosa.
- Los mismos comandos funcionan en Git Bash, macOS y Linux.

### 3.C Verificación del contenido desplegado

Ni la consola ni la CLI muestran la huella del ruleset publicado. La verificación se hace de dos formas:

- Antes de publicar, se comprueba la huella del archivo (§2.1). Con la vía B, el archivo se sube tal cual.
- Después de publicar, se verifica el **comportamiento** con las pruebas de humo (§4).

## 4. Pruebas de humo posteriores (solo con la confirmación de LF’AZ)

Hay que esperar unos 2 minutos para que las reglas se propaguen. Después, en Git Bash:

```bash
bash scripts/remote/smoke-test.sh --remote "/c/ruta/privada/GoogleService-Info.plist" --expect identity
```

**Protecciones contra solicitudes remotas involuntarias:**

- Sin `--remote` el script no contacta Google.
- Con `--remote` solo admite un plist de `lfaz-qsym-dev` y `com.lfaz.qsym`.
- Cada petición se valida contra la lista de destinos del modo.
- Se detiene en la primera petición sin respuesta.
- Los ensayos simulados (`--mock`) usan un transporte simulado obligatorio y destinos `.invalid`, nunca el `curl` del sistema.
- `scripts/remote/testing/test-smoke-guards.sh` lo comprueba sin red, en Windows y en cada ejecución de la CI.

Cómo funciona el script:

- Lee la clave de API del plist y la guarda en un archivo temporal privado, igual que el token de la sesión anónima. Ninguno de los dos se imprime ni aparece en la línea de órdenes de `curl`.
- Los temporales van en un directorio único (`mktemp -d`, `umask 077`) que se borra al terminar, también ante errores, Ctrl+C o `kill`. Se verificó con un `curl` simulado: ningún secreto en la salida ni en los argumentos, y ningún resto tras interrumpir el script.

| # | Comprobación | Esperado |
| --- | --- | --- |
| 1 | Sin sesión: lectura de perfil, listado, escritura de reserva, registro completo | 403 |
| 2 | Alta anónima en Firebase Auth | 200 |
| 3 | Con sesión: lectura exacta de perfil inexistente | 404 (permitido, no existe) |
| 4 | Con sesión: listado de perfiles | 403 |
| 5 | Con sesión: lectura de asociación ajena | 403 |
| 6 | Con sesión: escritura parcial (solo reserva) | 403 |
| 7 | Registro atómico completo (3 escrituras) | 200 |
| 8 | Búsqueda exacta del nombre recién creado | 200 |
| 9 | **Segundo registro con la misma sesión, otro QSym ID y otro usuario, ambos libres** (como la app) | Rechazado (400, 403 o 409) |
| 10 | Igual que el 9, pero intentando **sobrescribir** la asociación existente | 403 |
| 11 | No queda perfil ni reserva del segundo registro | 404 y 404 |
| 12 | La asociación sigue apuntando al primer QSym ID | 200 con el ID original |

Las pruebas 9 a 11 usan identificadores nuevos y libres. Así, solo la asociación `accounts/{uid}` existente puede impedir el segundo registro: es exactamente la garantía «una sesión → una identidad».

Efecto residual: una cuenta anónima y una identidad `@smoke_…` de prueba. **No se borran** sin autorización. El script imprime su QSym ID y su nombre de usuario para registrarlos en el informe.

**Criterio de parada:** ante cualquier ❌, código `000` (sin respuesta) o comportamiento inesperado, se detiene el proceso y se **revierte de inmediato** (§5).

## 5. Reversión a denegación total

Se ejecuta ante cualquier fallo en las pruebas de humo, ante un comportamiento inesperado en los dispositivos o por decisión de LF’AZ.

### 5.A Consola

```powershell
Get-Content firebase\firestore.rules.deny-all -Raw -Encoding UTF8 | Set-Clipboard
```

En *Firestore Database* → **(default)** → *Reglas*: seleccionar todo, pegar y pulsar **Publicar**. El contenido debe ser exactamente un `match /{document=**} { allow read, write: if false; }` dentro de `service cloud.firestore`.

No conviene usar «restaurar» desde el historial: pegar el archivo garantiza el contenido exacto.

### 5.B CLI (referencia; no autorizada para este despliegue)

```powershell
npx --yes firebase-tools@15.38.1 deploy --only firestore:rules --project lfaz-qsym-dev --config firebase.deny-all.json
```

`firebase.deny-all.json` sustituye al antiguo procedimiento con `jq` y `/tmp`, que no funcionaba en Windows. La CI ensaya esta misma configuración en el emulador en cada ejecución.

### 5.C Verificación posterior a la reversión

```bash
QSYM_SMOKE_KNOWN_USERNAME=smoke_xxxxxxxx bash scripts/remote/smoke-test.sh --remote "/c/ruta/privada/GoogleService-Info.plist" --expect deny-all
```

`QSYM_SMOKE_KNOWN_USERNAME` es opcional: es el nombre de la identidad de humo creada en §4. Comprueba que los datos existentes también quedan inaccesibles.

| Comprobación | Esperado |
| --- | --- |
| Sin sesión: lectura, listado, escritura y registro completo | 403 |
| Alta anónima en Firebase Auth | **200** (ver la nota siguiente) |
| Con sesión: lectura de perfil y de la propia asociación | 403 |
| Con sesión: listado de perfiles y de reservas | 403 |
| Con sesión: escritura de reserva y registro completo | 403 |
| Con sesión: identidad creada antes de la reversión | 403 |

> **Firebase Auth sigue disponible con la denegación total.** Las reglas de Firestore solo controlan el acceso a la base de datos.
>
> La reversión **no** desactiva el proveedor anónimo de Firebase Auth. Se pueden seguir creando sesiones anónimas, dentro de las cuotas de Spark, pero esas sesiones no pueden leer ni escribir nada en Firestore. Mientras dure la denegación total, la app no puede confirmar ni crear identidades en el servidor. Las operaciones fallan con «El servidor rechazó la operación.» y no se escribe ningún dato. Este comportamiento de la interfaz con reglas remotas no se ha verificado todavía en un dispositivo.
>
> Desactivar el proveedor anónimo sería otra acción, en *Authentication → Método de acceso*. No forma parte de este plan y requiere su propia autorización.

La reversión no borra datos: las identidades creadas quedan inaccesibles, pero intactas.

## 6. Validación física en los dos iPhone

Ver [PHYSICAL-VALIDATION-PLAN.md](PHYSICAL-VALIDATION-PLAN.md). Se hace **después** de las pruebas de humo y **antes** de dar por cerrado el despliegue.

## 7. Lo que este plan no hace

- No activa el plan Blaze, App Check ni la eliminación automática de cuentas anónimas.
- No borra usuarios ni datos.
- No usa credenciales administrativas en el repositorio ni en la CI pública.
- No distribuye la app.
