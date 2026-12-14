# Hoja de ruta de QSym

Cada fase requiere aprobación explícita antes de comenzar.

| Fase | Alcance | Estado |
| --- | --- | --- |
| **001-A · Fundación** | Proyecto Xcode, paquete modular, contratos, pantalla provisional, pruebas, CI y documentación | **Aprobado y fusionado** (PR #1) |
| **001-B1 · Infraestructura** | Firebase (Core, Auth y Firestore) en Infrastructure, entornos local, emulador y remoto, Emulator Suite, reglas de denegación total y CI con dependencias fijadas | ✅ Aprobado técnicamente (`4dad052`) |
| **001-B2 · Identidad** | Nombre visible, nombre de usuario único y normalizado, QSym ID seguro, asociación privada con el UID, sesión anónima persistente, código QR y búsqueda exacta | ✅ Aprobado técnicamente (`b782aee`) |
| **001-B3 · Seguridad** | Reglas de Firestore con denegación por defecto y la batería de pruebas negativas, de concurrencia y de resiliencia. Incluye la validación formal de las reglas antes de su despliegue remoto | ✅ Validado en el emulador y **desplegado en `lfaz-qsym-dev`** el 2026-12-07 a las 23:08 UTC (F1 · P1) |
| **F0 · Distribución de diagnóstico** | Firma local, TestFlight interno y seis pruebas físicas de sesión y conectividad en el iPhone 15 Pro y el iPhone 11 (0.1.0 (3)) | ✅ Cerrado satisfactoriamente (7-dic-2026) |
| **F1 · Identidades reales** | Despliegue controlado de reglas, pruebas de humo remotas, 0.1.0 (4) `identity` y validación física de 13 pruebas ([plan](docs/PLAN-001-F1-IDENTITY-PREVIEW.md)) | ✅ **Cerrado con 4 reservas** e integrado en `main` (`c0e137e`) ([cierre](docs/F1-CLOSURE-REPORT.md), [integración](docs/INTEGRATION-REPORT-001-B.md)) |
| **001-C · First Connection** | Mensajería individual en tiempo real entre dos identidades (C1–C5) ([especificación](docs/SPEC-001-C-FIRST-CONNECTION.md)) | Especificación rev. 3 (+ §16) · C0 superado ([resultados](docs/C0-RESULTS-001-C.md)) · C1 · Conversaciones completado ([resultados](docs/C1-RESULTS-001-C.md)) · C2 · Tiempo real completado en el emulador ([resultados](docs/C2-RESULTS-001-C.md)) · C3 · Persistencia y recuperación completado en el emulador ([resultados](docs/C3-RESULTS-001-C.md)) · **C4 · Seguridad y aislamiento completado en el emulador** ([resultados](docs/C4-RESULTS-001-C.md)) · C5 aprobado conceptualmente ([procedimiento](docs/PROPOSAL-001-C5-PROCEDURE.md)): Q0 completado ([resultados](docs/Q0-RESULTS-001-C5.md); candidato 0.2.0 (5): `d61b99d`) · Q1 · Índices completado ([resultados](docs/Q1-RESULTS-001-C5.md)) · **Q2 · Reglas 001-C publicadas y verificadas** ([resultados](docs/Q2-RESULTS-001-C5.md)) · Detención inmediata del humo ([resultados](docs/Q3-FAIL-FAST-RESULTS-001-C5.md)) · **Q3 · Humo remoto 36/36** ([resultados](docs/Q3-RESULTS-001-C5.md)) · Bloqueo de CI I-3 ([investigación](docs/I3-INVESTIGATION-001-C5.md)) y recuperación ([plan](docs/C5-RECOVERY-PLAN-001-C5.md), [comparativa](docs/I3-COMPARATIVE-001-C5.md)) · Q3b · Protecciones P1–P5 aplicadas y verificadas ([resultados](docs/Q3B-RESULTS-001-C5.md)) · Q4 · Distribución interna 0.2.0 (5) desde `first-connection/v1` ([resultados](docs/Q4-RESULTS-001-C5.md)) · Q5 · Validación física en dos iPhone ([protocolo y registro](docs/Q5-PROTOCOL-001-C5.md), [resultados](docs/Q5-RESULTS-001-C5.md)) · Q6 · Integridad en el servidor ([procedimiento y resultados](docs/Q6-PROCEDURE-001-C5.md)) · **✅ COMPLETED · INTERNAL PROTOTYPE** (2026-12-13, [informe C5](docs/C5-REPORT-001-C5.md)); I-8 en E4 con tres reservas; I-18 y las incidencias de CI siguen abiertas. No apto para distribución pública ni certificado para producción · Integrado en `main` (`45c9996`, [informe de integración](docs/INTEGRATION-REPORT-001-C.md)) |
| 001-D · First Experience | Experiencia de usuario y sistema de diseño sobre la funcionalidad validada en 001-C | En especificación (FE-07) |
| Posteriores (propuesta) | Contactos y control, cifrado de extremo a extremo con primitivas auditadas, notificaciones push | No iniciadas |

## Decisiones tomadas (resolución del Sprint 001-A)

- Toolchain validado: Xcode 26.6 con Swift 6.3.3. La versión mínima declarada sigue siendo Swift 6.2.
- Isocaus se mantiene intacto.
- Los componentes visuales de Isocaus se **reconstruirán** dentro de `QSymDesignSystem` en un sprint posterior, sin trasladar dependencias criptográficas ni infraestructura.
- El icono provisional se mantiene hasta recibir el recurso gráfico oficial.

## Pendiente de decisión

- Icono oficial definitivo.
- Bundle identifier definitivo y equipo de desarrollo de Apple.
- Estrategia de cifrado: se usarán bibliotecas y protocolos auditados, nunca criptografía propia.
