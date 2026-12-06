# Hoja de ruta de QSym

Cada fase requiere aprobación explícita antes de comenzar.

| Fase | Alcance | Estado |
| --- | --- | --- |
| **001-A · Fundación** | Proyecto Xcode, paquete modular, contratos, pantalla provisional, pruebas, CI y documentación | CI aprobada · pendiente de aprobación de LF’AZ |
| 001-B | Por definir por LF’AZ. Propuesta: integración de Firebase en Infrastructure (configuración fuera del repositorio) | Bloqueada hasta aprobar 001-A |
| Posteriores (propuesta) | Autenticación real, lista de conversaciones, envío y recepción en tiempo real, cifrado de extremo a extremo con primitivas auditadas, notificaciones push, distribución por TestFlight | No iniciadas |

## Decisiones tomadas (resolución del Sprint 001-A)

- Toolchain validado: Xcode 26.6 con Swift 6.3.3. La versión mínima declarada sigue siendo Swift 6.2.
- Isocaus se mantiene intacto.
- Los componentes visuales de Isocaus se **reconstruirán** dentro de `QSymDesignSystem` en un sprint posterior, sin trasladar dependencias criptográficas ni infraestructura.
- El icono provisional se mantiene hasta recibir el recurso gráfico oficial.

## Pendiente de decisión

- Icono oficial definitivo.
- Bundle identifier definitivo y equipo de desarrollo de Apple.
- Estrategia de cifrado: se usarán bibliotecas y protocolos auditados, nunca criptografía propia.
