# Hoja de ruta de QSym

Cada fase requiere aprobación explícita antes de comenzar.

| Fase | Alcance | Estado |
| --- | --- | --- |
| **001-A · Fundación** | Proyecto Xcode, paquete modular, contratos, pantalla provisional, pruebas, CI y documentación | CI aprobada · pendiente de aprobación de LF’AZ |
| 001-B | Por definir por LF’AZ. Propuesta: integración de Firebase en Infrastructure (configuración fuera del repositorio) | Bloqueada hasta aprobar 001-A |
| Posteriores (propuesta) | Autenticación real, lista de conversaciones, envío y recepción en tiempo real, cifrado de extremo a extremo con primitivas auditadas, notificaciones push, distribución por TestFlight | No iniciadas |

## Pendiente de decisión

- Icono oficial definitivo.
- Revisión y autorización de componentes visuales de Isocaus para reutilizarlos (ver el informe del Sprint 001-A).
- Bundle identifier definitivo y equipo de desarrollo de Apple.
- Estrategia de cifrado: se usarán bibliotecas y protocolos auditados, nunca criptografía propia.
