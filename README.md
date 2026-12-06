# QSym

**Quantum Symmetry — Connected by Design**

QSym es la plataforma de comunicación de LF’AZ. Su primera implementación será la mensajería instantánea para iOS.

> Estado: **Sprint 001-A — Fundación del proyecto.** Aún no hay mensajería ni autenticación reales.

[![CI](https://github.com/lffelinx-web/Qsym/actions/workflows/ci.yml/badge.svg)](https://github.com/lffelinx-web/Qsym/actions/workflows/ci.yml)

## Requisitos

| Componente | Versión |
| --- | --- |
| Xcode | 26.x · **probado: 26.6 (17F113)** |
| Swift: versión mínima declarada | **6.2** (`swift-tools-version: 6.2`, modo de lenguaje Swift 6) |
| Swift: versión probada | **6.3.3** (la incluida en Xcode 26.6, en el ejecutor `macos-26` de la CI) |
| iOS (mínimo) | 26.0 |
| Gestor de dependencias | Swift Package Manager |
| Bundle ID (provisional) | `com.lfaz.qsym` |

> **Mínima declarada y probada.** El paquete exige Swift 6.2 como mínimo y la CI lo comprueba. El toolchain validado oficialmente es **Xcode 26.6 con Swift 6.3.3**: con esa combinación pasan la compilación y las pruebas. Las versiones entre 6.2 y 6.3.3 deberían funcionar, pero no se prueban en la CI.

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
scripts/ci/xcodebuild.sh test  "$UDID"       # ejecuta las pruebas unitarias
scripts/ci/summarize-tests.sh                # resume build/ci/Test.xcresult
```

Los registros y los `.xcresult` quedan en `build/ci/`.

## Configuración

- **Backend:** la app arranca con `QSymEnvironment.local()`: implementaciones en memoria, sin red y sin credenciales.
- **Firebase:** no está integrado. Cuando se integre, `GoogleService-Info.plist` se inyectará fuera del repositorio (ver [SECURITY.md](SECURITY.md)).
- **Firma:** `DEVELOPMENT_TEAM` está vacío. Para instalar en un dispositivo, asigna tu equipo localmente sin confirmar ese cambio.

## Validación

Cada push a `main` o a `sprint/**`, y cada pull request, ejecuta el workflow [CI](.github/workflows/ci.yml):

1. Verifica las versiones de Xcode y Swift.
2. Comprueba que no se han versionado credenciales y que Firebase no se importa fuera de Infrastructure.
3. Resuelve las dependencias.
4. Compila para el simulador iOS sin firma.
5. Ejecuta las pruebas unitarias.
6. Publica el resumen en la ejecución y conserva registros y `.xcresult` como artefacto (30 días).

## Documentación

- [ARCHITECTURE.md](ARCHITECTURE.md): módulos, dependencias y contratos
- [ROADMAP.md](ROADMAP.md): fases previstas
- [SECURITY.md](SECURITY.md): política de seguridad y gestión de secretos
- [CHANGELOG.md](CHANGELOG.md): historial de cambios
- [docs/SPRINT-001-A-REPORT.md](docs/SPRINT-001-A-REPORT.md): informe del sprint actual

© LF’AZ
