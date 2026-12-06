# Changelog

Formato basado en [Keep a Changelog](https://keepachangelog.com/es-ES/1.1.0/). Versionado [SemVer](https://semver.org/lang/es/).

## [Unreleased]

### Añadido — Sprint 001-A (Fundación)
- Proyecto Xcode `QSym.xcodeproj` (iOS 26, Swift 6, bundle ID `com.lfaz.qsym`, versión 0.1.0).
- Paquete SPM `QSymKit` con los módulos Core, Identity, Messaging, Infrastructure, DesignSystem y Features.
- Contratos `IdentityProviding`, `ConversationRepository` y `MessageRepository`, más implementaciones locales en memoria.
- Pantalla inicial provisional con la paleta QSym y un icono provisional.
- Pruebas unitarias con Swift Testing en los seis módulos.
- Workflow de GitHub Actions: verificación del toolchain, guardrails, resolución de dependencias, compilación en simulador, pruebas y artefactos.
- Documentación: README, ARCHITECTURE, ROADMAP, SECURITY, CHANGELOG e informe del sprint.

### Corregido
- Erratas en la descripción del repositorio y en el README inicial.
- La descripción del repositorio pasa a ser «Quantum Symmetry — Connected by Design».

### Documentado
- Se separa la versión mínima declarada de Swift (6.2) de la versión probada en la CI (6.3.3 con Xcode 26.6).
