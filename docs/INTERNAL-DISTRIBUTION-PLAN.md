# Distribución interna: QSym 0.1.0 — Identity Preview

> **Estado: PREPARADO, NO EJECUTADO.** No se ha archivado, firmado ni subido ninguna compilación. El workflow de distribución no puede ejecutarse hasta que LF’AZ configure los secretos del §5. La subida a TestFlight requiere, además, una autorización específica (§6.3).

Objetivo: instalar en el **iPhone 15 Pro** y el **iPhone 11** de LF’AZ una compilación interna que valide exclusivamente **QSym Identity** contra `lfaz-qsym-dev`. Se tiene en cuenta que la estación de desarrollo es **Windows**: no hace falta ningún Mac.

## 1. Arquitectura

| | CI pública (`ci.yml`) | Distribución (`distribute.yml`) |
| --- | --- | --- |
| Disparo | push, pull_request, manual | **Solo manual** (`workflow_dispatch`), por personas con permiso de escritura |
| Código de terceros (forks) | Sí, sin secretos | Nunca |
| Secretos | Ninguno (la CI lo comprueba) | Solo los del entorno protegido **`testflight`** |
| Firma | Sin firma o ad hoc (`-`) | Apple Distribution, en un llavero **temporal** que se borra al terminar |
| Firebase | Emulador (`demo-qsym`) | `lfaz-qsym-dev` (plist inyectado y borrado al terminar) |
| Artefactos | Registros, resultados, capturas | **Solo** el informe de verificación. El IPA y el archivo nunca se publican |
| TestFlight | Nunca | Solo con `upload_to_testflight=true` **y** `QSYM_TESTFLIGHT_UPLOAD_AUTHORIZED=true` |

Archivos: `.github/workflows/distribute.yml` y `scripts/dist/`:

- `signing.sh`: llavero temporal y validación del certificado y del perfil.
- `firebase-config.sh`: inyecta y valida el plist.
- `archive.sh`: archiva, verifica y exporta.

La CI pública valida en cada ejecución, sin secretos, lo que puede comprobar de todo esto (`scripts/ci/check-distribution.sh`).

## 2. Selección del entorno remoto sin variables del esquema

Una app instalada desde TestFlight no recibe variables de entorno del esquema de Xcode. Por eso el backend se fija **en la compilación**: `Config/QSym-Info.plist` lleva estos valores al `Info.plist` de la app.

| Clave del Info.plist | Debug (esquema local, CI) | Release (TestFlight) |
| --- | --- | --- |
| `QSymBackend` | `local` | `remote` |
| `QSymBackendOverridable` | `YES` | `NO` |
| `QSymExpectedFirebaseProject` | `lfaz-qsym-dev` | `lfaz-qsym-dev` |

`BuildBackendPolicy` (en `QSymInfrastructure`) aplica estas garantías en Release:

- `QSYM_BACKEND` y las variables del emulador se **ignoran**.
- Un backend que no sea remoto es un **error visible**. Nunca hay un modo local o simulado silencioso.
- `GoogleService-Info.plist` debe ser de `lfaz-qsym-dev` y de `com.lfaz.qsym`. Uno de otro proyecto o de otra app (por ejemplo, Isocaus) se rechaza.

Verificación:

- **[CI, unitarias]** 7 pruebas de `BuildBackendPolicy`: Release remoto sin entorno, entorno ignorado, no remoto rechazado, plist ajeno rechazado, interpretación estricta de `YES`/`NO`, y Debug.
- **[CI, compilación Release]** `scripts/ci/check-release-config.sh` compila Release y lee el `Info.plist` final: `remote`, `NO`, `lfaz-qsym-dev`, `com.lfaz.qsym`, `0.1.0`, sin ajustes sin resolver y sin plist de Firebase en la compilación pública.
- **[Distribución]** `archive.sh` repite la comprobación sobre el archivo firmado real, incluido el `PROJECT_ID` del plist incrustado, antes de exportar.

## 3. Requisitos de Apple (LF’AZ, una sola vez)

1. **Equipo** del Apple Developer Program y su **Team ID** (10 caracteres).
2. **App ID explícito** `com.lfaz.qsym` (*Certificates, Identifiers & Profiles → Identifiers*), sin capacidades adicionales. No hacen falta notificaciones push.
3. **Registro de la app** en App Store Connect:
   - Nombre «QSym» (si no está disponible, uno alternativo, por ejemplo «QSym Connect»), bundle `com.lfaz.qsym`, SKU interno e idioma principal español.
   - No se envía a revisión ni se publica.
4. **Certificado Apple Distribution propio de QSym** (§4). **No se reutiliza ni se exporta el de Isocaus.** Si el equipo ya está al límite de certificados de distribución, hay que decidirlo antes de revocar nada.
5. **Perfil de aprovisionamiento** de tipo *App Store Connect* para `com.lfaz.qsym` con ese certificado, llamado **`QSym App Store`**. Si se usa otro nombre, se indica en la variable `QSYM_DIST_PROFILE_NAME`.
6. **Clave de API de App Store Connect** (*Users and Access → Integrations*):
   - Solo para la subida (§6.3), con el rol mínimo que permita subir compilaciones, por ejemplo *App Manager*. Nunca *Admin*.
   - Solo se puede descargar una vez: guardarla de inmediato en el gestor de contraseñas de LF’AZ.
7. **Grupo interno de TestFlight** «LF’AZ Identity Preview» con las cuentas de App Store Connect de quienes usarán el iPhone 15 Pro y el iPhone 11. Las pruebas internas no pasan por la revisión beta de Apple.

## 4. Certificado de distribución desde Windows (sin Mac)

En Git Bash (OpenSSL 3, incluido con Git for Windows; comprobado con OpenSSL 3.5.7), en una carpeta **fuera del repositorio**:

```bash
# 1. Clave privada y solicitud de certificado (CSR).
openssl genrsa -out qsym-dist.key 2048
MSYS_NO_PATHCONV=1 openssl req -new -key qsym-dist.key -out qsym-dist.csr \
  -subj "/emailAddress=<correo de la cuenta de desarrollador>/CN=LF'AZ QSym Distribution/C=MX"
```

2. En *Certificates → +* elegir **Apple Distribution**, subir `qsym-dist.csr` y descargar `distribution.cer`.
3. Convertirlo a `.p12`. Hay que usar exactamente estos parámetros: el llavero de macOS no lee el cifrado por defecto de OpenSSL 3. La CI ensaya esta importación en cada ejecución.

```bash
openssl x509 -inform DER -in distribution.cer -out distribution.pem
openssl pkcs12 -export -inkey qsym-dist.key -in distribution.pem -out qsym-dist.p12 \
  -name "QSym Apple Distribution" -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1
# Pide una contraseña de exportación: generarla y guardarla en el gestor de contraseñas.
```

4. Guardar `qsym-dist.p12` y su contraseña en el gestor de contraseñas de LF’AZ. **Borrar** `qsym-dist.key`, `qsym-dist.csr` y `distribution.pem` del disco cuando estén cargados en GitHub (§5).

## 5. Entorno protegido `testflight` en GitHub

*Settings → Environments → New environment* → `testflight`:

- **Required reviewers:** la dirección de LF’AZ. Cada ejecución queda en espera hasta que alguien la apruebe.
- **Deployment branches and tags:** solo la etiqueta `identity-preview/v*`, ninguna rama. Procedimiento completo y verificación en [GITHUB-PROTECTION-SETUP.md](GITHUB-PROTECTION-SETUP.md).
- *Prevent self-review* activado si hay más de un revisor.

**Secretos del entorno** (nunca del repositorio). Se cargan desde PowerShell sin que aparezcan en pantalla:

```powershell
function Set-QSymSecret($Name, $Path) {
  [Convert]::ToBase64String([IO.File]::ReadAllBytes($Path)) |
    gh secret set $Name --env testflight --repo lffelinx-web/Qsym
}
Set-QSymSecret QSYM_DIST_CERT_P12_BASE64        "C:\ruta\privada\qsym-dist.p12"
Set-QSymSecret QSYM_DIST_PROFILE_BASE64         "C:\ruta\privada\QSym_App_Store.mobileprovision"
Set-QSymSecret QSYM_GOOGLE_SERVICE_INFO_BASE64  "C:\ruta\privada\GoogleService-Info.plist"
gh secret set QSYM_DIST_CERT_PASSWORD --env testflight --repo lffelinx-web/Qsym   # la pide sin mostrarla
# Solo cuando se autorice la subida (§6.3):
Set-QSymSecret ASC_API_KEY_P8_BASE64            "C:\ruta\privada\AuthKey_XXXXXXXXXX.p8"
gh secret set ASC_API_KEY_ID    --env testflight --repo lffelinx-web/Qsym
gh secret set ASC_API_ISSUER_ID --env testflight --repo lffelinx-web/Qsym
```

**Variables del entorno** (no secretas):

| Variable | Valor |
| --- | --- |
| `QSYM_APPLE_TEAM_ID` | Team ID de LF’AZ |
| `QSYM_DIST_PROFILE_NAME` | `QSym App Store` |
| `QSYM_TESTFLIGHT_UPLOAD_AUTHORIZED` | **No crearla** hasta autorizar la subida |

## 6. Ejecución (cuando LF’AZ lo autorice)

### 6.1 Compilación sin subida

*Actions → Distribución interna (TestFlight) → Run workflow*. Elegir la **etiqueta** `identity-preview/vN` (no una rama), la variante `diagnostics` (F0) o `identity`, dejar el número de compilación vacío y `upload_to_testflight` sin marcar. El revisor aprueba el entorno y el workflow hace lo siguiente:

1. Comprueba Xcode 26.6, los guardrails y que las dependencias salen del `Package.resolved` versionado.
2. Crea un llavero temporal y valida el certificado (*Apple Distribution* del Team ID) y el perfil:
   - nombre, `TEAMID.com.lfaz.qsym`, sin dispositivos (App Store), sin `get-task-allow` y vigente.
3. Inyecta y valida el plist (`lfaz-qsym-dev` y `com.lfaz.qsym`).
4. Archiva en Release y verifica:
   - versión `0.1.0`, número de compilación, backend remoto incrustado y el plist correcto;
   - firma *Apple Distribution*, sin `get-task-allow` y con el catálogo de recursos (icono V2).
5. Exporta el IPA para App Store Connect y calcula su SHA-256. **No lo sube.**
6. Retira siempre el llavero, el perfil, el plist, el IPA y el archivo, también si algo falla. Publica solo el informe `qsym-identity-preview-report-<id>`.

### 6.2 Revisión del informe

`verification.txt` debe mostrar solo ✅. LF’AZ revisa también `ipa.sha256` y los registros.

### 6.3 Subida a TestFlight (requiere autorización específica de LF’AZ)

1. Cargar los secretos `ASC_API_*` (§5).
2. Crear la variable `QSYM_TESTFLIGHT_UPLOAD_AUTHORIZED=true`.
3. *Run workflow* con `upload_to_testflight` marcado.
4. **Borrar la variable** al terminar: así ninguna ejecución posterior puede subir por error.

En App Store Connect:

- Responder a la pregunta de cumplimiento de exportación. QSym solo usa el cifrado estándar del sistema (HTTPS/TLS de Firebase), pero es una declaración legal de LF’AZ y no se fija en el código.
- Añadir la compilación al grupo interno.

## 7. Instalación en el iPhone 15 Pro y el iPhone 11

1. Actualizar ambos a iOS 26 (el iPhone 11 es compatible) e instalar **TestFlight** desde el App Store.
2. Aceptar la invitación del grupo interno con la cuenta de App Store Connect de cada usuario.
3. Instalar **QSym 0.1.0 (n)** y comprobar en *TestFlight → QSym* que el número de compilación es el del informe.
4. Seguir [PHYSICAL-VALIDATION-PLAN.md](PHYSICAL-VALIDATION-PLAN.md).

## 8. Lo que no está verificado

- **El workflow de distribución no se ha ejecutado nunca**: faltan los secretos y la autorización. La CI pública solo comprueba sus disparadores, sus condiciones, la sintaxis de los scripts, la validación del plist y la importación de un `.p12` ficticio.
- **No se ha probado la firma manual con un certificado real**: tampoco su convivencia con los paquetes SPM de Firebase (paquetes de recursos). Se usa un perfil a nivel de target, no global, precisamente para no afectarlos. La primera ejecución de §6.1 lo confirmará.
- **Subida con `altool`:** la orden de §6.3 se confirmará en la primera subida autorizada.
- **Comportamiento real en dispositivos:** pendiente de la validación física.

## 9. Seguridad

- No hay certificados, claves, perfiles ni plist en el repositorio: los guardrails y `.gitignore` lo impiden.
- El certificado de QSym es independiente del de Isocaus. Isocaus no se modifica.
- **Revocación:** si un secreto se filtra, revocar el certificado o la clave de API en el portal de Apple y borrar el secreto en GitHub. Las compilaciones ya instaladas siguen funcionando.
