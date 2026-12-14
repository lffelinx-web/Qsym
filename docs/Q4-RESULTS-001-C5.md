# Q4 · Resultados y cierre — Sprint 001-C, etapa C5

> **Estado:** **Q4 cerrado; cierre aprobado por LF’AZ** el 2026-12-13. Incorporado al repositorio con la consolidación de 001-C (K1), una vez saneado.
> **Versión publicada:** los nombres de usuario de prueba y de humo se sustituyen por marcadores (`<prueba A>`, `<prueba B>`, `<humo F1>`, `<humo Q3-1>`, `<humo Q3-2>`), y se omiten los fragmentos de identificadores y los datos de cuentas. Los recuentos y resultados no cambian.
> **Nota de consolidación (K1, 2026-12-13):** las autorizaciones, restricciones, propuestas y estados de este documento corresponden al momento en que se redactó y se conservan sin cambios como evidencia. Estado vigente: C5 y Q6 cerrados, I-8 en E4 con tres reservas, I-18 abierta y **First Connection — COMPLETED · INTERNAL PROTOTYPE** (ver `C5-REPORT-001-C5.md` §9).
> **Fecha:** 2026-12-13 (UTC). **Q5 no está autorizado.**

## 1. Autorización y alcance

- LF’AZ autorizó Q4 de forma condicionada sobre `429aeca`, solo para la distribución experimental de **QSym 0.2.0 (5)** por TestFlight en los dos dispositivos de prueba.
- Las operaciones las ejecutó LF’AZ, paso a paso.
- Hubo una sola ejecución del workflow, sin relanzamientos.

## 2. Fases y evidencia

| Fase | Resultado | Evidencia |
|---|---|---|
| 1 · Comprobaciones previas | ✅ | Firebase: 0 lecturas, 0 escrituras y 0 eliminaciones. Build 5 libre (solo visibles la 0.1.0 (3) y la (4)). Los dos iPhone con iOS 27.2.1 y la 0.1.0 (4); esta caduca el 7 de marzo de 2027. Reversión de §8 aceptada. Verificador 18/18 |
| 2 · Etiqueta | ✅ | `first-connection/v1`: objeto `07785558c7a0…`, de tipo `tag`, que apunta a `429aeca69e80c59001c3f30b060e14607d7c572d`. Mensaje «QSym 0.2.0 (5) - First Connection». No se lanzó ninguna CI. Verificador 18/18 |
| 3 · Distribución | ✅ | Ejecución **49063464277**, `workflow_dispatch` desde `first-connection/v1`, intento 1, de 03:49 a 04:03 UTC. Despliegue 8506671376 en `testflight`, con la referencia y el commit esperados |
| Restablecimiento | ✅ | `APPLE_UPLOAD_ENABLED=false` en el entorno desde las 04:07:25 UTC, 4 minutos después de terminar. No hay variables a nivel de repositorio |
| Verificación final | ✅ | 18 correctas, 0 fallidas (LF’AZ, y Claude de forma independiente) |
| App Store Connect | ✅ | 0.2.0 (5) en «Ready to Test». No se han asignado testers ni hecho ninguna instalación |

### 2.1 Revisión independiente del registro de 49063464277 (Claude, solo lectura)

Los 14 pasos terminaron en verde. «Subida omitida» aparece como `skipped`, que es lo correcto.

- **Guardián:** `Referencia autorizada: first-connection/v1 → 429aeca69e80 (CI con éxito: 1 ejecución/es)`.
- **Entradas:** variante `identity`, compilación 5, firma local. **Guardrails OK.**
- **Archivo:** `QSym 0.2.0 — First Connection · variante identity · compilación 5 · firma local · commit 429aeca…`. Se comprobó que `CFBundleVersion = 5` y que todos los binarios están firmados.
- **Firma:** llavero temporal con exactamente una identidad. El perfil incluye el certificado del `.p12`. Llavero, identidad, perfil y material de firma se eliminaron del runner; `GoogleService-Info.plist` también se retiró.
- **IPA:** SHA-256 `801819c980492e63fcae801d482bfc8830a789f25cec1656e3ba9bb470201cf2`. Apple lo validó antes de subirlo.
- **Subida:** el IPA subido es el mismo que se validó (`upload.sh` compara el SHA-256). Resultado: `UPLOAD SUCCEEDED with no errors, 1 warning`, con el *Delivery UUID* registrado en el log.
- **Informe:** el artefacto `qsym-first-connection-report-49063464277` (116 574 B) caduca el 12 de enero de 2027. El IPA nunca se publicó.
- **Datos sensibles:** el ID del equipo aparece enmascarado (`***`). No hay rutas personales, cuentas, claves ni certificados en el registro.

## 3. Incidencias y observaciones

| Id | Descripción | Estado |
|---|---|---|
| Q4-1 | Al restablecer la subida se creó por error una variable `APPLE_UPLOAD_ENABLED` **a nivel de repositorio**. LF’AZ la detectó y la eliminó. GitHub da prioridad a la variable del entorno sobre la del repositorio, así que no podía activar la subida. Hoy hay 0 variables de repositorio. El verificador no comprueba las variables de repositorio | Corregida. Posible mejora del verificador: **aplazada** |
| Q4-2 | «Missing Compliance» en App Store Connect: LF’AZ declaró algoritmos de cifrado estándar además de los del sistema (Firebase y gRPC) y **no** distribuir en Francia (alcance interno en México). Válido para TestFlight interno. **Antes de cualquier distribución pública**, hay que revisar la clasificación de exportación (incluido si basta la exención de HTTPS) y fijar `ITSAppUsesNonExemptEncryption` en `Info.plist` para no repetir la declaración en cada build | Resuelta para Q4. Pendiente para la distribución pública (§9 del plan) |
| Q4-3 | Aviso 90725 de Apple: build hecha con el SDK de iOS 26.5. Desde **abril de 2027** se exigirá el SDK de iOS 27 (Xcode 27). No afecta a esta build, que caduca antes (alrededor del 13 de marzo de 2027) | Observación para builds futuras |
| Q4-4 | Git Credential Manager tiene guardada otra cuenta de GitHub para github.com y provocó un 403 al subir la etiqueta. El único reintento autorizado se hizo con GitHub CLI como gestor, solo para esa orden. La configuración global no cambió | Observación |
| Q3b-1 | Codificación ASCII en `Set-QSymFirstConnectionProtections.ps1` | Corrección permanente **aplazada**. No se debe repetir `-Apply` |

## 4. Estado al cerrar Q4

- **Etiqueta inmutable** `first-connection/v1` → `429aeca`.
- **Builds en TestFlight:**
  - 0.2.0 (5), «Ready to Test», caduca alrededor del 13 de marzo de 2027;
  - 0.1.0 (4), caduca el 7 de marzo de 2027.
- **Los dos iPhone** siguen con la 0.1.0 (4).
- **Firebase sin cambios:** reglas 001-C y uso 0 al empezar.
- **Protecciones:** 18/18. `APPLE_UPLOAD_ENABLED=false`.
- **Incidencias:** siguen abiertas las pendientes de validación física. E3 y E4 dependen de Q5.

**Propuesta:** dar Q4 por **cerrado** con estos resultados.
