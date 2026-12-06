# Distribución interna: QSym 0.1.0 — Identity Preview

> **Estado: PREPARADO, NO EJECUTADO.** No se ha firmado ni subido ninguna compilación ni cargado ningún secreto. La subida a TestFlight requiere una autorización específica.

**Objetivo inmediato:** la primera compilación firmada de la variante **F0 (diagnóstico)**, para instalarla por TestFlight en el **iPhone 15 Pro** y el **iPhone 11**. La estación de LF’AZ es Windows: todo se compila en GitHub Actions.

## 1. Procedimiento de LF’AZ que se reutiliza

Revisión de solo lectura de las apps de LF’AZ. No se ha modificado nada en ellas.

| App | Firma | Secretos |
| --- | --- | --- |
| Isocaus | fastlane match: certificado `KU44C648PA` cifrado en la rama `certificados` de su repositorio privado | `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8_BASE64` |
| **Nexum** | **Firma en la nube de Apple**: archivo sin firmar y exportación con `-allowProvisioningUpdates` y la clave de API. El certificado Apple Distribution lo gestiona Apple en la nube | Los mismos tres, cargados con `scripts/set-apple-secrets.ps1` por stdin |

**QSym usa el procedimiento de Nexum**, por tres motivos:

- **Reutiliza la identidad de distribución vigente del equipo `DQ8GKWMTSV` por la vía autorizada:** Apple aplica el certificado gestionado en la nube. No hay que exportar, copiar ni revocar ningún certificado, ni tocar el almacén cifrado de Isocaus.
- **Perfil de aprovisionamiento:** con la clave de API, Xcode crea o reutiliza automáticamente el perfil App Store de `com.lfaz.qsym`, sin pasos manuales. El script verifica después que el perfil incrustado es de App Store, sin dispositivos y para `DQ8GKWMTSV.com.lfaz.qsym`.
- **Ningún `.p12` ni perfil** en el runner, en el repositorio ni en los secretos.

**Condición:** la clave de API debe tener un rol que permita la firma en la nube (*Admin*, o el que ya use Nexum con éxito). Si LF’AZ reutiliza la **misma clave** que Nexum, los valores ya están en su poder por la vía habitual. No se pueden recuperar de los secretos de GitHub de Nexum, y no hace falta.

## 2. Los cuatro secretos

| Secreto | Contenido | Origen |
| --- | --- | --- |
| `ASC_KEY_ID` | Identificador de la clave de API (10 caracteres) | App Store Connect → *Users and Access → Integrations* |
| `ASC_ISSUER_ID` | Issuer ID (UUID) | Misma página |
| `ASC_KEY_P8_BASE64` | Clave `.p8` en Base64 | Archivo `.p8` que LF’AZ conserva |
| `QSYM_GOOGLE_SERVICE_INFO_BASE64` | `GoogleService-Info.plist` de `lfaz-qsym-dev` en Base64 | Secreto adicional de Firebase: el único que no existe en Nexum |

Se guardan en el **entorno protegido `testflight`**, no en el repositorio. Así la CI pública y cualquier ejecución que no sea una etiqueta autorizada y aprobada no pueden leerlos. Se cargan con `scripts/github/Set-QSymSecrets.ps1` (§4 de [GITHUB-PROTECTION-SETUP.md](GITHUB-PROTECTION-SETUP.md)).

**Variables del entorno** (no secretas, las crea `Set-QSymProtections.ps1`):

- `APPLE_TEAM_ID=DQ8GKWMTSV`
- `APPLE_SIGNING_ENABLED=true`
- `APPLE_UPLOAD_ENABLED=false`

## 3. Qué hace `distribute.yml`

1. **Activación y entradas:** `APPLE_SIGNING_ENABLED=true`. El número de compilación (`^[1-9][0-9]{0,3}$`, 1–9999) y la variante (`diagnostics` o `identity`) se validan **por variables de entorno**. Ninguna entrada se interpola en órdenes de shell, y la CI lo comprueba.
2. **Referencia:** `verify-ref.sh` comprueba que es una etiqueta `identity-preview/vN` y que el commit tiene una ejecución de `ci.yml` **con éxito**.
3. **Comprobaciones previas:** Xcode 26.6, guardrails y dependencias desde `Package.resolved`.
4. **Firebase:** instala y valida el plist (`lfaz-qsym-dev`, `com.lfaz.qsym`).
5. **Archivo sin firmar** con `QSymDiagnostics` según la variante.
6. **Exportación** con firma en la nube (`destination=export`, **nunca** `upload`).
7. **Verificación del IPA firmado:**
   - versión `0.1.0`, compilación, `MinimumOSVersion 26.0`, backend remoto y variante;
   - plist de `lfaz-qsym-dev`;
   - `application-identifier` y equipo, sin `get-task-allow`, grupo de llavero propio y autoridad *Apple Distribution*;
   - perfil App Store sin dispositivos e icono.
8. **Manifiesto** con el SHA-256 del IPA. El IPA **no** se publica: el repositorio es público.
9. **Subida:** solo si `APPLE_UPLOAD_ENABLED=true` **y** la entrada `authorization` es `UPLOAD_INTERNAL_TESTFLIGHT`. Usa `altool` con la clave de API, como Nexum, y comprueba que el IPA es el del manifiesto.
10. **Limpieza:** retira siempre el plist, la clave y el IPA.

**Diferencia con Nexum:** Nexum sube en un workflow aparte un IPA ya revisado y publicado como artefacto, porque su repositorio es **privado**. En QSym (público) el IPA nunca sale del trabajo. La subida queda en el mismo trabajo, tras la verificación, con la doble autorización y la aprobación del revisor del entorno.

## 4. Ejecución de la primera compilación firmada (F0)

Requisitos previos, en orden:

1. Las protecciones aplicadas y verificadas.
2. `distribute.yml` en `main`.
3. Los secretos cargados.

En PowerShell, desde el repositorio:

```powershell
git fetch origin
git tag -a identity-preview/v1 <SHA aprobado> -m "QSym 0.1.0 — Identity Preview F0"
git push origin identity-preview/v1
gh workflow run distribute.yml --repo lffelinx-web/Qsym --ref identity-preview/v1 -f variant=diagnostics -f build_number=1
```

- **Número de compilación:** debe ser uno **no usado antes** para QSym en App Store Connect. Para la primera, 1. Una compilación que no se sube no consume el número.
- **Aprobación:** el revisor aprueba el entorno en *Actions*.
- **Resultado esperado:** informe `qsym-identity-preview-report-<id>` con `verification.txt` todo en ✅ y `manifest.json` con el SHA-256 del IPA. **Sin subida.**

## 5. Subida a TestFlight (requiere autorización específica de LF’AZ)

```powershell
gh variable set APPLE_UPLOAD_ENABLED --env testflight --repo lffelinx-web/Qsym --body true
gh workflow run distribute.yml --repo lffelinx-web/Qsym --ref identity-preview/v1 -f variant=diagnostics -f build_number=1 -f authorization=UPLOAD_INTERNAL_TESTFLIGHT
gh variable set APPLE_UPLOAD_ENABLED --env testflight --repo lffelinx-web/Qsym --body false
```

En App Store Connect:

- Responder a la pregunta de cumplimiento de exportación. Es una declaración de LF’AZ: QSym solo usa el cifrado estándar del sistema.
- Añadir la compilación al grupo interno «LF’AZ Identity Preview».

En cada iPhone:

- TestFlight → QSym → instalar.
- Comprobar en la pantalla de diagnóstico que «Versión» coincide con el número subido.

## 6. Qué verá F0 en los iPhone con la denegación total

| Fila | Esperado |
| --- | --- |
| Servidor | Firebase (lfaz-qsym-dev) |
| Red del dispositivo | Disponible (o «Sin conexión» en modo avión) |
| Sesión anónima | «Sin sesión» en el primer arranque. Tras pulsar el botón, «Creada en este arranque». Después, «Restaurada del llavero» con la misma huella |
| Acceso a Firestore | **Servidor accesible · denegado por reglas** |

Pulsar «Iniciar sesión anónima» crea una cuenta anónima en Firebase Authentication de `lfaz-qsym-dev`: una por iPhone. No escribe nada en Firestore.

## 7. No verificado todavía

- **Firma en la nube para QSym:** no se ha ejecutado aún. Depende del rol de la clave y de que el App ID y el registro en App Store Connect estén completos (LF’AZ los confirma).
- **Primera subida:** no se ha hecho ninguna, ni la asignación al grupo interno.
- **Dispositivos:** no se ha instalado nada en los iPhone.
