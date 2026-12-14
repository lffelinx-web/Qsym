# Informe — Sprint 001-B3 · Seguridad, persistencia y resiliencia de QSym Identity

| Campo | Valor |
| --- | --- |
| PR | [lffelinx-web/Qsym#2](https://github.com/lffelinx-web/Qsym/pull/2): borrador, sin fusionar |
| Rama | `sprint/001-b-identity` (001-B2 aprobado en `b782aee`) |
| Último commit de código validado | `d1224a835a0a4a00fe6781f121705d297692b827` |
| CI | [#47623937629](https://github.com/lffelinx-web/Qsym/actions/runs/47623937629) ✅ |
| Toolchain | Xcode 26.6 · Swift 6.3.3. Mínimo declarado del paquete: 6.2. Mínimo efectivo: 6.2.3 (Firebase 13.2.0) |
| Estado | **Validado en el emulador y el simulador. Se solicita aprobación para el despliegue remoto de reglas.** No se ha desplegado nada |

> **Cómo leer este informe.** **[CI]** significa comprobado automáticamente en GitHub Actions (simulador iOS 26.5 y Firebase Emulator Suite). **[Remoto]** significa comprobado en `lfaz-qsym-dev`: en este sprint, **nada**. **[Físico]** significa que requiere los dos iPhone: **pendiente**.

## 1. Resumen de la evidencia [CI]

| Paso | Resultado |
| --- | --- |
| Toolchain, guardrails (huella de reglas `9e58064c…`, denegación final, sin `list` ni `delete`), dependencias y SDK enlazados | ✅ |
| Reglas compiladas en el emulador | ✅ |
| Compilación (QSym sin firma) | ✅ |
| Pruebas | ✅ **142 aprobadas** (190 ejecuciones con parámetros) · **0 fallidas · 0 omitidas** |
| Avisos del compilador en código QSym | ✅ 0 |
| Capturas | ✅ 11 PNG en el artefacto `qsym-ci-47623937629-1/screenshots/` |

| Grupo | Pruebas | Tipo |
| --- | --- | --- |
| Core (incluye `RetryPolicy`) | 10 | Unitaria |
| Identity (dominio, coherencia con reglas, `ResilientIdentityRepository`, política Unicode) | 29 | Unitaria |
| Infrastructure (configuración, esquema, clasificación de errores, repositorio local) | 38 | Unitaria |
| Features (ViewModels, incluida la resiliencia) | 19 | Unitaria |
| MessageDraft y DesignSystem | 9 | Unitaria |
| Integración alojada: B1 (7), identidad (10), reglas (8), **auditoría (6)**, **interrupción de red (5)** | 36 | Emulador |
| **XCUITest con relanzamientos reales** | 1 | Simulador y emulador |
| **Total** | **142** | Sin regresiones respecto a las 105 del 001-B2 (2 aserciones ajustadas, §7) |

## 2. Persistencia de identidad entre procesos [CI]

`QSymUITests.test01_IdentityPersistsAcrossRealRelaunches` **cierra y relanza la app 6 veces** con `XCUIApplication.terminate()` y `launch()`: son procesos distintos. Además verifica el emulador directamente por REST (`Bearer owner`):

```
EVIDENCIA relanzamiento: QSym ID T44H-EWNJ-YKTM-JVZ7 · @ada_demo_faefdb · UID no publicado · asociaciones totales 38 → 38
EVIDENCIA arranque sin conexión: identidad en caché
```

| Comprobación | Resultado |
| --- | --- |
| Tras relanzar, mismo QSym ID y mismo `@usuario` en pantalla | ✅ |
| Mismo Firebase UID asociado al mismo QSym ID (`accounts/{uid}` único) | ✅ |
| El relanzamiento no crea asociaciones (38 → 38) | ✅ |
| **Arranque sin conexión** (puertos de Auth y Firestore cerrados): identidad desde la caché persistente con el aviso «Sin conexión con el servidor». **El formulario de creación no aparece nunca** (se comprueba cada segundo) | ✅ |
| Al volver la conexión: misma identidad, confirmada (sin aviso) y mismo UID | ✅ |
| Sesión existente sin caché ni red: pantalla «No se pudo verificar tu identidad», solo con «Reintentar» | ✅ |
| Ningún error recuperable cierra la sesión ni borra credenciales (`signOut` solo existe en las pruebas) | ✅ (revisión de código y aserción en `restoreDuringOutage`) |

## 3. Resiliencia de red con interrupciones reales [CI]

`TCPToggleProxy` (Network.framework) se intercala entre el SDK y el emulador y corta la comunicación de verdad:

- `refuse`: cierra conexiones y rechaza las nuevas.
- `blackhole`: acepta conexiones, pero no hay respuesta.

No se usan repositorios simulados.

```
EVIDENCIA taxonomía: refuse→temporarilyUnavailable, blackhole→timedOut, sin sesión→permissionDenied
EVIDENCIA restauración: durante el corte=error de conectividad, tras recuperar=identity Q035-YC28-FXFR-XHZT
EVIDENCIA registro cortado a 0 ms:   DHXA-CH2W-QDX7-YN5W · asociaciones=1 perfiles=1 reservas=1
EVIDENCIA registro cortado a 60 ms:  4JAG-NQ0X-4K79-2Y9D · asociaciones=1 perfiles=1 reservas=1
EVIDENCIA registro cortado a 250 ms: 83H2-XSSC-QG57-Q19J · asociaciones=1 perfiles=1 reservas=1
```

| Requisito | Implementación | Prueba |
| --- | --- | --- |
| Reintentos con espera progresiva y cancelación | `RetryPolicy`: 5 intentos de 0,5 → 1 → 2 → 4 s, tope de 8 s, ±20 % de jitter y cancelación de la `Task` | 6 pruebas unitarias, incluida la cancelación |
| Recuperación de la sesión al volver el servicio | `ResilientIdentityRepository.restoreSession` | `restoreDuringOutage` ✅ |
| Registro interrumpido o con resultado incierto | Tras un fallo transitorio se **restaura antes de reintentar**: si la identidad existe se devuelve, si se confirma que no existe se reintenta, y si no se sabe se espera. Al agotar los intentos sin certeza, `outcomeUnknown` bloquea la creación en la interfaz | `interruptedRegistration` (3 momentos de corte) y `lostResponseRecovered` ✅ |
| Sin identidades ni reservas duplicadas | Verificado con lectura administrativa del emulador (1 asociación, 1 perfil y 1 reserva por registro) | ✅ |
| Auth caído antes de tener sesión | No se crea nada. Al volver Auth, el registro funciona | `authOutageBeforeSession` ✅ |
| Diferenciar los errores | `offline` (sin ruta de red, con `NWPathMonitor`), `timedOut`, `temporarilyUnavailable` (servidor caído con red local), `permissionDenied`, `outcomeUnknown` (resultado incierto), `cancelled` y fase de interfaz `.unresolved` (sesión sin resolver) | `errorTaxonomy` ✅ y 4 pruebas unitarias de clasificación |

## 4. Auditoría de reglas [CI]

Detalle completo en [RULES-AUDIT-001-B3.md](RULES-AUDIT-001-B3.md) y [UNICODE-POLICY.md](UNICODE-POLICY.md).

- Revisadas todas las condiciones y la atomicidad con `getAfter()` (máximo 8 llamadas por lote).
- Nuevas pruebas negativas, todas denegadas:
  - Escrituras parciales en cada colección.
  - Tipos manipulados.
  - Reserva que apunta a otro perfil.
  - Listados, ordenaciones y `collectionGroup`.
- Concurrencia: dos registros simultáneos de la **misma sesión** dan 1 identidad y 1 reserva.
- **Discrepancia de 40 grafemas: resuelta.** Las reglas pasan de `size() <= 160` (unidad no documentada) a `toUtf8().size() <= 160`, además de rechazar espacios no permitidos, `\p{Cc}` y controles bidireccionales. El cliente añade el mismo límite en bytes.

  ```
  EVIDENCIA Unicode: 8 vectores válidos aceptados; 18 prohibidos rechazados
  ```

- **Enumeración:** no se puede listar. El sondeo de un `@usuario` concreto sigue siendo posible por diseño; está documentado como riesgo residual bajo.
- **App Check:** evaluado, recomendado para una fase posterior (App Attest en monitorización antes de aplicarlo) y **no activado**.
- La denegación por defecto se mantiene, y la CI lo verifica.

## 5. Validación visual [CI]

Capturas reales del simulador (iPhone 17 Pro, iOS 26.5), solo con datos ficticios, en el artefacto de la ejecución #47623937629:

| Captura | Contenido |
| --- | --- |
| `01-bienvenida` | Bienvenida y creación (no hay pantalla de bienvenida separada: la creación hace de presentación) |
| `02-creacion-identidad` | Formulario con «Ada Prueba» y la vista previa `@ada_demo_…` |
| `03-perfil` · `04-codigo-qr` | Perfil, QSym ID y QR |
| `05-relanzada` | Misma identidad tras relanzar |
| `06-sin-conexion` | Identidad en caché con el aviso «Sin conexión con el servidor» |
| `07-busqueda` · `08-busqueda-sin-resultado` | Búsqueda exacta encontrada y no encontrada |
| `09-error-sin-resolver` | «No se pudo verificar tu identidad» con «Reintentar» |
| `10-error-configuracion` | «Configuración incompleta» (modo remoto sin plist) |
| `11-icono-v2` | Pantalla de inicio con el icono oficial V2 de QSym. La prueba verifica que el icono es visible |

Revisión: los textos, la paleta y el icono se ven correctos, y no hay recortes. La interfaz no se ha rediseñado.

## 6. Despliegue remoto preparado, no ejecutado [Remoto: nada ejecutado]

| Entregable | Archivo |
| --- | --- |
| Procedimiento de despliegue y verificación | [DEPLOYMENT-RULES-PLAN.md](DEPLOYMENT-RULES-PLAN.md) |
| SHA-256 de las reglas propuestas | `9e58064ce0bc3ebc70a9616efcb5932e12efd88ec0ca6649d8e886ac0d4ab85e` (`firebase/firestore.rules`) |
| Reversión a denegación total | `firebase/firestore.rules.deny-all` (SHA-256 `61a677f499ec834831baa83231084490b63a58b64608ed103e24d711e00dbff5`) y procedimiento en la consola o la CLI |
| Pruebas de humo posteriores | `scripts/remote/smoke-test.sh` (`--expect identity` o `--expect deny-all`). **No ejecutado** |
| Plan de validación física en los dos iPhone | [PHYSICAL-VALIDATION-PLAN.md](PHYSICAL-VALIDATION-PLAN.md) (13 pasos) |
| Propuesta de protección de `main` | [BRANCH-PROTECTION-PROPOSAL.md](BRANCH-PROTECTION-PROPOSAL.md) (ruleset con la CI obligatoria). **No aplicada** |

Las reglas remotas siguen con denegación total. La cuenta anónima de prueba (`9l0H3n…`) se conserva. No se ha borrado ningún usuario ni dato.

## 7. Errores encontrados y resolución

| # | Error | Causa | Resolución |
| --- | --- | --- | --- |
| 1 | `'self.satisfied' is borrowed and cannot be consumed` | `Mutex` no es copiable y no puede capturarse en un cierre | `OSAllocatedUnfairLock` |
| 2 | El target de UI «no tiene Info.plist» | IDs del proyecto de 25 caracteres en lugar de 24 | Corregidos. Ahora los 130 IDs tienen 24 caracteres |
| 3 | El script de capturas terminaba en error sin capturas | `grep` sin coincidencias con `pipefail` | `|| true` y `exit 0` |
| 4 | Captura del icono sin QSym | El icono estaba en otra página de la pantalla de inicio | La prueba busca el icono en el springboard y verifica que es visible |
| 5 | `timedOut` en la primera creación de 4 suites | Arranque en frío de varios clientes simultáneos contra el emulador (antes del 001-B3 ya tardaba unos 19 s, sin límite) | Límite de producción de 20 s, configurable. La CI usa 60 s (`QSYM_OPERATION_TIMEOUT_SECONDS`) |
| 6 | Esperaba `timedOut` al cortar una conexión establecida y obtuvo `temporarilyUnavailable` | Firestore detecta al instante la caída de una conexión abierta | Hallazgo real: el tiempo agotado se mide ahora con un cliente nuevo cuya conexión nunca responde |
| 7 | Aserciones del 001-B2 | La taxonomía es ahora más precisa: `deadlineExceeded` pasa a `timedOut` y «sin internet» a `offline` | 2 aserciones actualizadas deliberadamente, no por regresión |

## 8. Limitaciones

- **Sin dispositivos físicos:** el reinicio del iPhone, el modo avión real, la reinstalación, el escaneo del QR con la cámara y el icono en un dispositivo real están en el plan físico, todos **pendientes**.
- **Sin pruebas remotas** en este sprint: dependen de la aprobación del despliegue.
- **Arranque sin conexión en frío:** sin una conexión previa, Firestore puede tardar en declararse sin conexión. La interfaz muestra entonces «El servidor tardó demasiado en responder» (captura 09). Es seguro (no se crea nada), aunque menos preciso que «sin conexión».
- **«Sin conexión» frente a «servidor caído»:** se distinguen con `NWPathMonitor`. En la CI la ruta de red siempre está disponible, así que `offline` solo se prueba de forma unitaria. El caso real queda para los iPhone (modo avión).
- **Reinstalación:** el llavero de iOS puede conservar la sesión anónima tras desinstalar la app. Se documentará en la prueba física 12.
- **Firma en el simulador:** la app QSym se firma en ad hoc con el entitlement de llavero, solo para el simulador (`[sdk=iphonesimulator*]`). La compilación de CI de QSym sigue sin firma, y en dispositivo la firma sigue siendo automática.
- **Datos del emulador:** se comparten durante la ejecución; las pruebas usan nombres aleatorios y clientes aislados.
- El sondeo de existencia de `@usuario` y la ausencia de límites de frecuencia son riesgos residuales bajos, documentados.

## 9. Restricciones respetadas

Sin 001-C · sin mensajería · sin TestFlight · sin plan Blaze · **sin despliegue de reglas remotas** · sin credenciales publicadas (el plist sigue fuera del repositorio) · Isocaus intacto · PR #2 sin fusionar · protección de `main` sin aplicar · cuenta anónima de prueba conservada.

## 10. Aprobación solicitada

1. Aprobar el Sprint 001-B3.
2. **Autorizar el despliegue remoto** de `firebase/firestore.rules` (SHA-256 `9e58064c…ab85e`) en `lfaz-qsym-dev` según [DEPLOYMENT-RULES-PLAN.md](DEPLOYMENT-RULES-PLAN.md), indicando quién lo ejecuta.
3. Autorizar después las pruebas de humo y la validación en los dos iPhone.
4. Decidir sobre la propuesta de protección de `main`.

## 11. Correcciones previas al despliegue (tras la aprobación técnica del 001-B3)

Evidencia: la CI [47675020370](https://github.com/lffelinx-web/Qsym/actions/runs/47675020370) sobre `91c28e043b0e5e346a68ab0cfae46337b5bcea7a`. Pasaron 194 ejecuciones de pruebas, sin fallos ni omitidas, y no hay avisos del compilador en el código de QSym.

| Corrección | Resultado | Verificación |
| --- | --- | --- |
| U+061C en el cliente y en el servidor | Rechazado en `DisplayName` y en `validDisplayName`. La lista explícita coincide con toda la propiedad Unicode `Bidi_Control` | [CI] Prueba unitaria de cobertura (los 0x110000 escalares) y 3 vectores nuevos. Auditoría de reglas: 8 válidos aceptados y **21** prohibidos rechazados (antes 18) |
| Segundo registro remoto | Misma sesión, con QSym ID y usuario **distintos y libres**. Se prueba con precondición (como la app) y sobrescribiendo la asociación. Después se verifica que no quedó perfil ni reserva y que la asociación no cambió | [CI, emulador] 16/16 ✅ |
| Archivos temporales del script de humo | `mktemp -d` único, `umask 077` y borrado garantizado con `trap`. La clave y el token van en cabeceras desde archivo: nunca en la salida ni en la línea de órdenes | [Windows] `--self-test` 10/10. Con `curl` simulado: 0 secretos en la salida y en los argumentos, y 0 restos tras `kill -TERM`. [CI] `--self-test` 10/10 |
| Comprobación de la reversión | Lecturas, listados, escrituras y registro completo, con y sin sesión: todo 403. Opcionalmente, también la identidad de humo ya creada | [CI, emulador] 11/11 ✅ con `firebase.deny-all.json` |
| Firebase Auth con denegación total | Documentado: el alta anónima sigue en 200. La reversión no desactiva el proveedor anónimo | [CI, emulador] comprobado en el modo `deny-all` |
| Ejecución desde Windows o la consola | Consola con PowerShell (`Get-FileHash`, `Set-Clipboard`). CLI con `firebase.deny-all.json`, que sustituye a `jq`, `/tmp` y `<( )`. Script de humo en Git Bash | [Windows] Huellas idénticas (LF garantizado por `.gitattributes`) y script funcional. **La CLI no se probó en Windows: la estación no tiene Node.js**. [CI] La CLI con ambas configuraciones se ensaya en el emulador |
| Huella definitiva | `firebase/firestore.rules`: `e5bd7ff55c3d2a28bc0873118b16a32ac5bdd433bda44dc5f4a1e6d79df7c35d` (sustituye a `9e58064c…ab85e`). La reversión no cambia: `61a677f4…dbff5` | [CI] Guardrails y ensayo |

### Incidencias

- **Bloqueo en la CI:** la primera ejecución de las correcciones (`b19b262`) quedó colgada en el ensayo y se canceló a los 90 minutos. Causa: el runner ignora SIGPIPE, y con eso `tr < /dev/urandom | head` de macOS no termina nunca. Solución: lectura acotada de 4 KiB y límite de 15 minutos para ese paso.
- **Peticiones remotas involuntarias:** al validar el script en Windows con un `curl` simulado, la primera ejecución usó el `curl` real porque la ruta del simulador estaba mal escrita en `PATH`. Llegó a `lfaz-qsym-dev` lo siguiente:
  - 4 peticiones de Firestore **sin sesión**: 2 lecturas, 1 escritura y 1 commit. Todas respondieron 403, porque el proyecto sigue con denegación total.
  - 1 alta anónima con una clave **ficticia**, rechazada con 400.

  No se creó ninguna cuenta ni se escribió ningún dato.

### Estado

Las reglas remotas siguen con denegación total. No se ha desplegado nada, no se ha borrado nada y la cuenta de prueba `9l0H3n…` se conserva. Las 11 capturas están en el artefacto `qsym-capturas-47675020370-1` y en el ZIP de la ejecución 47625457010 entregado a LF’AZ.

## 12. Protecciones del script de humo y preparación de la distribución interna

Resolución de LF’AZ:

- las reglas `e5bd7ff5…c35d` las publica LF’AZ manualmente desde la consola;
- sin CLI, sin credenciales administrativas y sin pruebas remotas hasta la confirmación;
- el PR #2 sigue en borrador.

Evidencia: CI [47688135241](https://github.com/lffelinx-web/Qsym/actions/runs/47688135241) sobre `de18ba99d5489c68391d633ee4a4c33c274e476c`.

- **Pruebas:** 208 de la app y 149 de los paquetes, sin fallos ni omitidas.
- **Registro:** ninguna línea con ❌.

### 12.1 Protecciones contra solicitudes remotas involuntarias

| Protección | Verificación (sin solicitudes remotas) |
| --- | --- |
| Solo `--remote` contacta Google. Un plist sin `--remote` se rechaza | [Windows y CI] Salida 2, 0 peticiones |
| `--remote` solo con un plist de `lfaz-qsym-dev` y `com.lfaz.qsym`, y nunca junto a `QSYM_SMOKE_MOCK` | [Windows y CI] Salida 2, 0 peticiones |
| `--mock` usa un transporte simulado marcado (`QSYM-MOCK-TRANSPORT`) por su ruta, nunca el `curl` del PATH, y destinos `.invalid` | [Windows y CI] Sin transporte, mudo o con el `curl` del sistema: salida 3, 0 peticiones |
| Lista de destinos por modo, comprobada antes de cada petición | [Windows y CI] `--self-test` 13/13, incluido el rechazo de googleapis.com en el modo simulado y de otros proyectos en el remoto |
| `--emulator` solo en el bucle local | [Windows y CI] googleapis.com y 10.0.0.5 rechazados: salida 2 |
| Detención en la primera petición sin respuesta | [Windows y CI] El modo `--remote` interceptado hace 1 intento, hacia lfaz-qsym-dev |
| Ensayos simulados completos | [Windows y CI] identity 16/16 y deny-all 11/11, con 0 peticiones reales y 0 secretos |

**Arnés:** `scripts/remote/testing/test-smoke-guards.sh`, 16 casos.

- Aísla la red con un `curl` trampa en el PATH, comprobado antes de cada caso, y con proxys hacia `127.0.0.1:9`.
- Lo ejecuta la CI en cada push, y el paso exige «0 fallidas» en el registro.
- El ensayo contra el emulador (16/16 y 11/11) sigue igual.

### 12.2 Distribución interna: QSym 0.1.0 — Identity Preview

| Entregable | Estado |
| --- | --- |
| Backend fijado en la compilación (`Config/QSym-Info.plist` y `BuildBackendPolicy`). Release: remoto, sin anulación por entorno y plist obligatoriamente de `lfaz-qsym-dev`/`com.lfaz.qsym` | [CI] 7 pruebas unitarias. Compilación Release real con `QSymBackend=remote`, `QSymBackendOverridable=NO`, `QSymExpectedFirebaseProject=lfaz-qsym-dev`, `0.1.0` y sin plist en la compilación pública |
| `distribute.yml`: solo manual, entorno protegido `testflight`, llavero temporal, archivado verificado, exportación **sin subida**, subida con doble condición, IPA nunca publicado | [CI] `check-distribution.sh` 14/14. **No ejecutado:** faltan los secretos |
| Firma desde Windows con OpenSSL 3 (`.p12` compatible con el llavero de macOS) | [Windows] Generación comprobada (OpenSSL 3.5.7). [CI] Importación de un `.p12` ficticio en macOS |
| Procedimiento | [INTERNAL-DISTRIBUTION-PLAN.md](INTERNAL-DISTRIBUTION-PLAN.md) y plan físico actualizado para el iPhone 15 Pro y el iPhone 11 ([PHYSICAL-VALIDATION-PLAN.md](PHYSICAL-VALIDATION-PLAN.md)) |

### 12.3 Incidencias

1. **Compatibilidad con bash 3.2 de macOS.**
   - Causa: en `"«$var»"`, bash 3.2 lee los bytes de «»» como parte del nombre de la variable. Los 7 casos de rechazo terminaban con «unbound variable».
   - Efecto: los rechazos seguían ocurriendo antes de cualquier petición, pero con un código de salida incorrecto. `signing.sh` tenía el mismo patrón.
   - Ocultación: un `trap EXIT` ocultaba el fallo del arnés, y la CI 47685706374 salió verde con esos casos fallidos.
   - Corrección: las variables van entre llaves, los traps conservan el código de salida y el paso de CI exige el resumen «0 fallidas».
2. **Arranque en frío del emulador (CI 47681881344).** La primera conexión de la suite de integración coincidió con otros paquetes de pruebas: la sonda de 8 s se rindió y la lectura siguiente devolvió `unavailable`. Ahora se sondea hasta 90 s antes de las lecturas del servidor.
3. Un error de compilación en esa corrección (`.unreachable(reason:)`), detectado por la CI 47684368148 y corregido.

### 12.4 Estado

- **Reglas:** el proyecto remoto sigue con denegación total. No se ha desplegado nada y no se ha hecho ninguna petición remota en esta fase.
- **Datos:** no se han borrado cuentas ni datos.
- **App:** no se ha archivado, firmado ni subido ninguna compilación.
