# Plan de despliegue de reglas de Firestore (lfaz-qsym-dev)

> **Estado: PREPARADO, NO EJECUTADO.** No se modifica el proyecto remoto sin la aprobación explícita de LF’AZ. Hoy `lfaz-qsym-dev` tiene **denegación total**.

## 1. Artefactos

| Archivo | Uso | SHA-256 |
| --- | --- | --- |
| `firebase/firestore.rules` | Reglas de identidad propuestas (001-B2, auditadas en el 001-B3) | `9e58064ce0bc3ebc70a9616efcb5932e12efd88ec0ca6649d8e886ac0d4ab85e` |
| `firebase/firestore.rules.deny-all` | Reversión: denegación total, idéntica al estado remoto actual | `61a677f499ec834831baa83231084490b63a58b64608ed103e24d711e00dbff5` |
| `scripts/remote/smoke-test.sh` | Pruebas de humo posteriores (lectura y escritura por REST) | — |

La CI garantiza que `firestore.rules` coincide con `firestore.rules.sha256` y que compila en el emulador.

## 2. Requisitos previos (todos obligatorios)

1. Aprobación escrita de LF’AZ del Sprint 001-B3 y de este despliegue.
2. Commit de referencia aprobado y CI en verde para ese commit.
3. Huella local comprobada:
   ```bash
   git rev-parse HEAD
   shasum -a 256 firebase/firestore.rules        # debe ser la huella aprobada
   shasum -a 256 firebase/firestore.rules.deny-all
   ```
4. Persona responsable con acceso de propietario o editor a `lfaz-qsym-dev`, autenticada con `firebase login` en su propia máquina. **Nunca** con tokens en la CI ni con cuentas de servicio.
5. Ventana acordada: el despliegue tarda menos de un minuto; las reglas se propagan en unos minutos.
6. `GoogleService-Info.plist` disponible solo en local para las pruebas de humo.

## 3. Despliegue (lo ejecuta LF’AZ o alguien autorizado expresamente)

```bash
# Desde la raíz del repositorio, en el commit aprobado.
npx --yes firebase-tools@15.38.1 deploy --only firestore:rules --project lfaz-qsym-dev
```

- `firebase.json` apunta a `firebase/firestore.rules`. Hay que confirmar en la salida que se publica ese archivo y que el proyecto es `lfaz-qsym-dev`.
- Hay que anotar la hora UTC y el identificador del ruleset que muestra la consola (*Firestore → Reglas → Historial*).
- **Verificación del contenido desplegado:** en la consola, comparar el texto publicado con el archivo, o descargarlo y calcular su SHA-256. Debe coincidir con la huella aprobada.

## 4. Pruebas de humo posteriores

```bash
scripts/remote/smoke-test.sh /ruta/privada/GoogleService-Info.plist --expect identity
```

Resultado esperado: todas las comprobaciones en ✅.

| Comprobación | Esperado |
| --- | --- |
| Lectura o listado sin sesión | 403 |
| Alta anónima | 200 |
| Lectura exacta de perfil inexistente con sesión | 404 (permitido, no existe) |
| Listado de perfiles con sesión | 403 |
| Lectura de asociación ajena | 403 |
| Escritura parcial (solo reserva) | 403 |
| Registro atómico completo (3 escrituras) | 200 |
| Búsqueda exacta del nombre recién creado | 200 |
| Segundo registro con la misma sesión | Rechazado (403, 400 o 409) |

Efecto residual: una cuenta anónima y una identidad `@smoke_…` de prueba. No se borran sin autorización.

## 5. Reversión a denegación total

Se ejecuta ante cualquier ❌ en las pruebas de humo, comportamiento inesperado en los dispositivos, o por decisión de LF’AZ:

```bash
cp firebase/firestore.rules.deny-all /tmp/qsym-deny-all.rules
shasum -a 256 /tmp/qsym-deny-all.rules   # debe ser la huella de reversión
npx --yes firebase-tools@15.38.1 deploy --only firestore:rules --project lfaz-qsym-dev \
  --config <(jq '.firestore.rules = "/tmp/qsym-deny-all.rules"' firebase.json)
```

Alternativa sin herramientas: en la consola, *Firestore → Reglas → Historial*, restaurar el ruleset anterior (denegación total).

Verificación posterior a la reversión:

```bash
scripts/remote/smoke-test.sh /ruta/privada/GoogleService-Info.plist --expect deny-all
```

Todo debe dar 403. La reversión no borra datos. Las identidades creadas quedan inaccesibles, pero intactas.

## 6. Validación física en los dos iPhone

Ver [PHYSICAL-VALIDATION-PLAN.md](PHYSICAL-VALIDATION-PLAN.md). Se hace **después** de las pruebas de humo y **antes** de dar por cerrado el despliegue.

## 7. Lo que este plan no hace

- No activa el plan Blaze, App Check ni la eliminación automática de cuentas anónimas.
- No borra usuarios ni datos.
- No distribuye la app (sin TestFlight). Los iPhone se instalan desde Xcode con firma de desarrollo.
