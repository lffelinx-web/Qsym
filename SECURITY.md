# Política de seguridad de QSym

## Reportar una vulnerabilidad

No abras una issue pública. Usa **Security → Report a vulnerability** (GitHub Private Vulnerability Reporting) en este repositorio, o contacta con LF’AZ por un canal privado.

## Estado actual (Sprint 001-A)

- No hay autenticación, mensajería, red ni persistencia reales. Los datos se guardan solo en memoria del proceso.
- No hay criptografía personalizada. Cualquier cifrado futuro usará bibliotecas y protocolos auditados.
- No hay notificaciones push, servicios de pago ni distribución automática.

## Secretos y credenciales

- No se versionan credenciales. `.gitignore` excluye `GoogleService-Info.plist`, `*.p12`, `*.p8`, `*.mobileprovision`, `*.provisionprofile` y `.env`.
- La CI falla si algún archivo de ese tipo llega al repositorio (`scripts/ci/check-guardrails.sh`).
- La compilación para simulador no usa firma (`CODE_SIGNING_ALLOWED=NO`), certificados ni credenciales de Firebase.
- Cuando haya secretos, se guardarán en GitHub Actions Secrets o Environments con revisores, y solo los usarán workflows que no ejecuten código de forks.

## GitHub Actions

- Permisos del token: `contents: read`.
- `actions/checkout` con `persist-credentials: false`.
- Las acciones de terceros se fijan por SHA de commit completo.
- Solo se usa el evento `pull_request` (sin `pull_request_target`): el código de forks se ejecuta sin secretos y con un token de solo lectura.
- Ejecutor estándar alojado por GitHub (`macos-26`) con Xcode fijado.
- No hay pasos de firma, archivado ni subida a TestFlight.

## Isocaus

QSym no copia la infraestructura, las credenciales ni el código criptográfico de Isocaus, y no modifica ese repositorio.
