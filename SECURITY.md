# Política de seguridad de QSym

## Reportar una vulnerabilidad

No abras una issue pública. Usa **Security → Report a vulnerability** (GitHub Private Vulnerability Reporting) en este repositorio, o contacta con LF’AZ por un canal privado.

## Estado actual (Sprint 001-B3)

- Reglas auditadas en el emulador ([RULES-AUDIT-001-B3.md](docs/RULES-AUDIT-001-B3.md)), con política Unicode aplicada en el servidor ([UNICODE-POLICY.md](docs/UNICODE-POLICY.md)).
- El despliegue remoto está **preparado, no ejecutado** ([DEPLOYMENT-RULES-PLAN.md](docs/DEPLOYMENT-RULES-PLAN.md)). Incluye la huella de las reglas propuestas, la reversión a denegación total y las pruebas de humo.
- Los errores de red nunca cierran la sesión ni crean identidades. Un registro con resultado incierto bloquea la creación hasta confirmar el estado.
- App Check se ha evaluado, pero no está activado.

### Antecedentes (Sprint 001-B2)

- La identidad es anónima: no hay correo, teléfono ni contraseña. El UID de Firebase solo aparece como ID de `accounts/{uid}`, que únicamente puede leer su propietario. El perfil público y el código QR contienen solo el QSym ID.
- **Las reglas de identidad se han probado solo en el emulador.** No se despliegan en remoto hasta su validación formal en el 001-B3: el proyecto `lfaz-qsym-dev` sigue con denegación total.
- La CI exige que `firebase/firestore.rules` coincida con la huella aprobada (`firestore.rules.sha256`), que se mantenga la denegación por defecto final y que no haya `list` ni `delete`.
- No hay cierre de sesión: sin recuperación de cuentas, sería una pérdida irreversible.

### Antecedentes (Sprint 001-B1)

- Firebase (Core, Auth y Firestore) está integrado en `QSymInfrastructure`. Todavía no hay identidad QSym ni mensajería reales.
- Las reglas de Firestore (`firebase/firestore.rules`) **deniegan todo** por defecto, y hay pruebas negativas contra el emulador. La CI falla si aparece una regla incondicional (`if true`).
- El emulador solo acepta proyectos `demo-*`, que nunca tocan un proyecto real.
- Sin configuración válida, la app muestra el error y no se conecta. No existe ninguna alternativa simulada.
- El UID de Firebase es interno de Infrastructure. No se usará como QSym ID (001-B2).
- No hay criptografía personalizada. Cualquier cifrado futuro usará bibliotecas y protocolos auditados.
- No hay notificaciones push, servicios de pago ni distribución automática.

## Secretos y credenciales

- No se versionan credenciales. `.gitignore` excluye `GoogleService-Info.plist`, cuentas de servicio, `*.p12`, `*.p8`, `*.mobileprovision`, `*.provisionprofile` y `.env`.
- La CI falla si algún archivo de ese tipo llega al repositorio (`scripts/ci/check-guardrails.sh`). También falla si detecta una clave de API de Google (`AIza…`) en el código.
- La compilación para simulador no usa firma (`CODE_SIGNING_ALLOWED=NO`), certificados ni credenciales de Firebase.
- Cuando haya secretos, se guardarán en GitHub Actions Secrets o Environments con revisores, y solo los usarán workflows que no ejecuten código de forks.

## Dependencias

- `firebase-ios-sdk` 13.2.0 fijado de forma exacta. Todas las versiones transitivas están en `Package.resolved` y la CI no las actualiza automáticamente.
- La CI verifica que solo se usan los productos FirebaseCore, FirebaseAuth y FirebaseFirestore, y solo en Infrastructure. También verifica que el binario no enlaza otros SDK de Firebase o Google (Analytics, Messaging…).
- `firebase-tools` se fija a la versión 15.38.1 en la CI.

## GitHub Actions

- Permisos del token: `contents: read`.
- `actions/checkout` con `persist-credentials: false`.
- Las acciones de terceros se fijan por SHA de commit completo.
- Solo se usa el evento `pull_request` (sin `pull_request_target`): el código de forks se ejecuta sin secretos y con un token de solo lectura.
- Ejecutor estándar alojado por GitHub (`macos-26`) con Xcode fijado.
- No hay pasos de firma, archivado ni subida a TestFlight.

## Isocaus

QSym no copia la infraestructura, las credenciales ni el código criptográfico de Isocaus, y no modifica ese repositorio.
