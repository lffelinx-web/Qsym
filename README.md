# QSym

**Quantum Symmetry — Connected by Design**

**App de mensajería para iPhone en la que te registras sin correo, sin teléfono y sin contraseña.**

QSym es la plataforma de comunicación de LF’AZ, y su primera pieza es una app de mensajería instantánea para iOS. Cada persona crea una identidad con un nombre de usuario único, recibe un QSym ID y un código QR personal, y puede escribirle a otra persona buscándola por su nombre de usuario.

**Para quién:** personas que quieren chatear sin compartir su número de teléfono ni su correo.

**Qué hace:**

- Crea tu identidad en un paso: nombre visible y nombre de usuario único, sin correo, teléfono ni contraseña.
- Te asigna un QSym ID al azar, que no cambia, y un código QR personal.
- Encuentra a otras personas por su nombre de usuario exacto.
- Conversaciones uno a uno en tiempo real. Los mensajes que escribes sin conexión se guardan y se envían al volver la señal, sin duplicarse.
- Conserva la sesión y el historial en el teléfono, y carga los mensajes anteriores conforme los pides.

**Qué muestra este proyecto:** una app con Firebase pensada para crecer, con reglas de seguridad probadas contra accesos indebidos, pruebas automáticas en cada cambio y una arquitectura modular en la que Firebase se puede sustituir sin tocar las pantallas.

> Estado: **prototipo interno 0.2.0 (5)**. La identidad y la mensajería directa en tiempo real están validadas en el emulador y en dos iPhone físicos. Todavía no tiene cifrado de extremo a extremo y no está lista para distribución pública. Detalle en [ROADMAP.md](ROADMAP.md) y [CHANGELOG.md](CHANGELOG.md).

<!--
## Capturas

Agrega aquí 3 o 4 capturas o un GIF corto: la creación de identidad, el perfil con el código QR, la búsqueda por nombre de usuario y una conversación.
Por ejemplo, guarda las imágenes en docs/capturas/ y quita este comentario:

| Crear identidad | Código QR | Búsqueda | Conversación |
| --- | --- | --- | --- |
| ![Crear identidad](docs/capturas/identidad.png) | ![Código QR](docs/capturas/qr.png) | ![Búsqueda](docs/capturas/busqueda.png) | ![Conversación](docs/capturas/conversacion.png) |
-->

## Tecnologías

- **Swift 6 y SwiftUI**, iOS 26, con arquitectura MVVM modular en un paquete de Swift Package Manager.
- **Firebase Authentication** (sesión anónima) y **Cloud Firestore**, con reglas de seguridad de denegación por defecto.
- **Swift Testing** para las pruebas unitarias y **Firebase Emulator Suite** para las pruebas de integración y de reglas.
- **GitHub Actions** para compilar y probar cada cambio.

## Cómo probarla

Abre `QSym.xcodeproj` con Xcode 26, elige el esquema **QSym** y un simulador iPhone con iOS 26, y ejecuta con `⌘R`. En el simulador no necesitas cuenta de desarrollador ni credenciales de Firebase: la app usa un backend local. Los pasos completos, incluida la línea de comandos, están en [Compilar](#compilar).

---

[![CI](https://github.com/lffelinx-web/Qsym/actions/workflows/ci.yml/badge.svg)](https://github.com/lffelinx-web/Qsym/actions/workflows/ci.yml)

## Requisitos

| Componente | Versión |
| --- | --- |
| Xcode | 26.x · **probado: 26.6 (17F113)** |
| Swift: versión mínima declarada | **6.2** (`swift-tools-version: 6.2`, modo de lenguaje Swift 6) |
| Swift: mínimo efectivo con las dependencias actuales | **6.2.3** (lo exige Firebase 13.2.0; equivale a Xcode 26.2 o posterior) |
| Swift: versión probada | **6.3.3** (la incluida en Xcode 26.6, en el ejecutor `macos-26` de la CI) |
| iOS (mínimo) | 26.0 |
| Gestor de dependencias | Swift Package Manager |
| Bundle ID (provisional) | `com.lfaz.qsym` |
| Firebase iOS SDK | 13.2.0, exacto (FirebaseCore, FirebaseAuth y FirebaseFirestore) |
| Emulator Suite (opcional) | firebase-tools 15.38.1 · Node.js 20+ · Java 21+ |

> **Tres versiones de Swift, cada una con su papel:**
>
> - **6.2, mínimo declarado:** `swift-tools-version` de `Packages/QSymKit`.
> - **6.2.3, mínimo efectivo:** lo exige Firebase 13.2.0, que no compila con versiones anteriores.
> - **6.3.3, probada:** Xcode 26.6 en la CI; es el toolchain validado oficialmente.
>
> Las versiones entre 6.2.3 y 6.3.3 deberían funcionar, pero la CI no las prueba.

## Estructura

```
QSym.xcodeproj           Proyecto de la app (target QSym, esquema compartido QSym)
QSym/                    Raíz de composición (QSymApp.swift) y recursos
Packages/QSymKit/        Paquete SPM con los módulos
  Sources/QSymCore            Modelos de dominio y errores
  Sources/QSymIdentity        Contratos de identidad
  Sources/QSymMessaging       Contratos de mensajería
  Sources/QSymInfrastructure  Implementaciones sustituibles (local; Firebase en el futuro)
  Sources/QSymDesignSystem    Paleta, tipografía y componentes
  Sources/QSymFeatures        Pantallas y ViewModels (MVVM)
  Tests/…                     Pruebas unitarias (Swift Testing)
scripts/ci/              Scripts usados por GitHub Actions y en local
docs/                    Informes de sprint
```

Detalle en [ARCHITECTURE.md](ARCHITECTURE.md).

## Compilar

### Xcode

1. Abre `QSym.xcodeproj` con Xcode 26.
2. Selecciona el esquema **QSym** y un simulador iPhone con iOS 26.
3. `⌘R` para ejecutar, `⌘U` para lanzar todas las pruebas.

Para el simulador no hace falta equipo de desarrollo, certificados ni credenciales de Firebase.

### Línea de comandos (macOS)

```bash
scripts/ci/verify-toolchain.sh               # comprueba Xcode 26+ y Swift 6.2+
scripts/ci/xcodebuild.sh resolve             # resuelve dependencias
UDID=$(scripts/ci/select-simulator.sh)       # elige un iPhone con iOS 26
scripts/ci/xcodebuild.sh build "$UDID"       # compila para simulador, sin firma
scripts/ci/xcodebuild.sh test  "$UDID"       # pruebas unitarias (las de integración se omiten)
scripts/ci/test-with-emulators.sh "$UDID"    # todas las pruebas, con Firebase Emulator Suite
scripts/ci/summarize-tests.sh                # resume build/ci/Test.xcresult
```

Los registros y los `.xcresult` quedan en `build/ci/`.

## Configuración

- **Backend:** se elige con `QSYM_BACKEND` = `local` (por defecto), `emulator` o `remote`. Detalle en [docs/FIREBASE-SETUP.md](docs/FIREBASE-SETUP.md).
- **Credenciales:** `GoogleService-Info.plist` nunca se versiona. Solo se necesita para `remote`.
- **Errores:** si falta configuración, la app muestra «Configuración incompleta». Nunca simula una conexión.
- **Firma:** `DEVELOPMENT_TEAM` está vacío. Para instalar en un dispositivo, asigna tu equipo localmente sin confirmar ese cambio.

## Validación

Cada push a `main` o a `sprint/**`, y cada pull request, ejecuta el workflow [CI](.github/workflows/ci.yml):

1. Verifica las versiones de Xcode y Swift.
2. Guardrails: comprueba que no hay credenciales versionadas, que Firebase no se usa fuera de Infrastructure y que las reglas no son permisivas.
3. Resuelve las dependencias **solo** desde el `Package.resolved` versionado.
4. Verifica las dependencias autorizadas: productos, targets y versión.
5. Compila para el simulador iOS sin firma.
6. Inspecciona el binario para confirmar que solo están enlazados Core, Auth y Firestore.
7. Ejecuta las pruebas unitarias y de integración con Firebase Emulator Suite. Una prueba omitida hace fallar el job.
8. Publica el resumen en la ejecución y conserva registros y `.xcresult` como artefacto (30 días).

## Documentación

- [ARCHITECTURE.md](ARCHITECTURE.md): módulos, dependencias y contratos
- [ROADMAP.md](ROADMAP.md): fases previstas
- [SECURITY.md](SECURITY.md): política de seguridad y gestión de secretos
- [CHANGELOG.md](CHANGELOG.md): historial de cambios
- [docs/SPRINT-001-A-REPORT.md](docs/SPRINT-001-A-REPORT.md): informe del Sprint 001-A
- [docs/SPRINT-001-B1-REPORT.md](docs/SPRINT-001-B1-REPORT.md): informe del Sprint 001-B1
- [docs/SPRINT-001-B2-REPORT.md](docs/SPRINT-001-B2-REPORT.md): informe del Sprint 001-B2
- [docs/SPRINT-001-B3-REPORT.md](docs/SPRINT-001-B3-REPORT.md): informe del Sprint 001-B3
- [docs/DEPLOYMENT-RULES-PLAN.md](docs/DEPLOYMENT-RULES-PLAN.md): despliegue y reversión de reglas (preparado, no ejecutado)
- [docs/FIREBASE-SETUP.md](docs/FIREBASE-SETUP.md): configuración de Firebase (emulador y proyecto remoto)

© LF’AZ
