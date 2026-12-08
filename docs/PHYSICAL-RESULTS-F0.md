# Validación física F0: QSym 0.1.0 (3) · diagnóstico

> **Resultado: SUPERADA** en los dos dispositivos. Confirmada por LF’AZ el 2026-12-07.

## Compilación

| Campo | Valor |
| --- | --- |
| Versión | 0.1.0 (3), variante `diagnostics` |
| Origen | `identity-preview/v7` (`daf2413`), [ejecución 47918295361](https://github.com/lffelinx-web/Qsym/actions/runs/47918295361) |
| IPA subido | SHA-256 `46525e415fb0700b6bed3d0adba5c94dd9fb70560cb97472f704f07d8a2a66bd` |
| Instalación | TestFlight, distribución interna |
| Backend | `lfaz-qsym-dev`, Firestore con **denegación total** |

## Dispositivos y huellas de sesión de referencia

| Dispositivo | Huella de sesión |
| --- | --- |
| iPhone 15 Pro | `d86b·fcea` |
| iPhone 11 | `d007·3134` |

La huella identifica la sesión anónima de Firebase Auth guardada en el llavero de cada iPhone. Es la
referencia para comprobar la continuidad de la sesión en las compilaciones siguientes.

## Pruebas

| # | Prueba | iPhone 15 Pro | iPhone 11 |
| --- | --- | --- | --- |
| 1 | Persistencia de la sesión | ✅ | ✅ |
| 2 | Reinicio del dispositivo | ✅ | ✅ |
| 3 | Cierre y reapertura de la app | ✅ | ✅ |
| 4 | Detección de desconexión | ✅ | ✅ |
| 5 | Recuperación de la conectividad | ✅ | ✅ |
| 6 | Transición entre redes | ✅ | ✅ |

Estado observado en ambos (capturas de LF’AZ, 15:37–15:38 hora local): versión 0.1.0 (3); servidor
Firebase `lfaz-qsym-dev`; red disponible; sesión anónima «Restaurada del llavero»; Firestore
«Servidor accesible · denegado por reglas», lo esperado con la denegación total.

La compilación de diagnóstico no crea ni modifica datos en Firestore.
