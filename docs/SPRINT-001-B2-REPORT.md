# Informe — Sprint 001-B2 · QSym Identity

| Campo | Valor |
| --- | --- |
| PR | [lffelinx-web/Qsym#2](https://github.com/lffelinx-web/Qsym/pull/2): borrador, con B1, B2 y B3 en el mismo PR |
| Rama | `sprint/001-b-identity` |
| Último commit de código validado | `d3346ef2bc0cc9c4b347d5816b1226263d610d57` |
| CI | [#47613841434](https://github.com/lffelinx-web/Qsym/actions/runs/47613841434) ✅ · antes [#47612350313](https://github.com/lffelinx-web/Qsym/actions/runs/47612350313) ✅ (`e73d959`) |
| Toolchain | Xcode 26.6 · Swift 6.3.3. Mínimo declarado del paquete: 6.2. **Mínimo efectivo: 6.2.3** (Firebase 13.2.0) |
| Estado | **Entregado para revisión.** 001-B3 no iniciado |

> **Pruebas emuladas, pruebas remotas y funciones pendientes.** Toda la funcionalidad de identidad se ha probado **solo contra el Firebase Emulator Suite** (`demo-qsym`). En el proyecto remoto `lfaz-qsym-dev` solo se ha hecho una **validación preliminar por REST** desde la estación de trabajo (§2), sin la app. Las reglas de identidad **no** están desplegadas en remoto.

## 1. Resolución del 001-B1 aplicada

| # | Decisión | Estado |
| --- | --- | --- |
| 1 | PR en borrador de `sprint/001-b-identity` hacia `main` | ✅ [#2](https://github.com/lffelinx-web/Qsym/pull/2) |
| 2 | B1, B2 y B3 en el mismo PR, con commits e informes independientes | ✅ |
| 3 | No fusionar hasta la validación integral | ✅ Sigue en borrador |
| 4 | Mantener Firebase 13.2.0 y el toolchain | ✅ Sin cambios en `Package.resolved` |
| 5 | Documentar Swift 6.2.3 como mínimo efectivo | ✅ README y ARCHITECTURE |

## 2. Validación preliminar remota (`lfaz-qsym-dev`)

**Configuración.** `GoogleService-Info.plist` se recibió por un medio privado y se verificó:

- `PROJECT_ID` = `lfaz-qsym-dev`.
- `BUNDLE_ID` = `com.lfaz.qsym`.
- `GOOGLE_APP_ID` es de iOS y del mismo remitente (`GCM_SENDER_ID`).

Se copió a `QSym/` **solo en local**: `.gitignore` lo excluye (`git check-ignore` lo confirma) y no aparece en ningún commit. La CI pública no lo usa.

> Una configuración correcta **no** demuestra conectividad. Lo siguiente se comprobó por separado.

**Prueba real por REST** (2026-12-06 04:53 UTC). Se ejecutó desde la estación de trabajo con la clave del plist en cabecera, sin mostrar claves ni tokens:

| Aspecto | Operación | Resultado | Conclusión |
| --- | --- | --- | --- |
| **Disponibilidad** | `GET` de Firestore sin sesión | HTTP 403 `PERMISSION_DENIED` («Missing or insufficient permissions») | El servidor y la base de datos `(default)` responden. Las reglas evalúan la petición |
| **Autenticación** | `accounts:signUp` (anónima) | HTTP 200 con `idToken` y `localId` | Firebase Auth acepta sesiones anónimas |
| **Autorización** | `GET` con el token anónimo | HTTP 403 `PERMISSION_DENIED` | La denegación total remota se aplica a usuarios autenticados |
| **Autorización** | `PATCH` (escritura) con el token | HTTP 403 `PERMISSION_DENIED` | No se pudo escribir. Nada cambió |
| **Autorización** | `PATCH` sin sesión | HTTP 403 `PERMISSION_DENIED` | — |

- **Efecto residual:** queda **una cuenta anónima de prueba** en `lfaz-qsym-dev` (UID que empieza por `9l0H3n`), sin datos. No se ha borrado. LF’AZ puede eliminarla desde la consola si lo desea.
- **No se hizo:** las reglas remotas no se modificaron, no se ejecutó la app contra el proyecto remoto (no hay simulador en la estación de trabajo) y **la creación de una identidad en remoto fallará por permisos**, como está previsto, hasta que se desplieguen las reglas aprobadas tras el 001-B3.

## 3. Evidencia de CI (emulador)

| Paso | Resultado |
| --- | --- |
| Toolchain | ✅ Xcode 26.6 · Swift 6.3.3 |
| Guardrails | ✅ Huella de reglas = aprobada, denegación por defecto final presente, sin `list` ni `delete`, sin credenciales, Firebase confinado y sin proveedores no anónimos |
| Dependencias | ✅ firebase-ios-sdk 13.2.0 = `Package.resolved`. Productos autorizados |
| Compilación (sin firma) | ✅ `** BUILD SUCCEEDED **` |
| SDK enlazados | ✅ 122 clases: Core, Auth y Firestore, sin SDK no autorizados |
| Reglas en el emulador | ✅ Compilan y se aplican (lectura sin sesión → `PERMISSION_DENIED`) |
| Pruebas | ✅ `** TEST SUCCEEDED **`: **105 aprobadas** (135 ejecuciones con parámetros), **0 fallidas, 0 omitidas** |
| Avisos del compilador en código QSym | ✅ 0 |

### Evidencia de dos identidades independientes (ejecución final #47613841434; en #47612350313 se repitió con otros IDs)

```
EVIDENCIA identidad A: Y515-9S00-Z261-PD3T @alice_iamayx25
EVIDENCIA identidad B: S8VR-S9WF-32JM-PZYP @bob_np9qyyzq
```

Las dos tienen UID distintos, QSym ID distintos y distintos de su UID, y búsqueda cruzada por usuario e ID.

### Evidencia de registros concurrentes (mismo nombre, 3 rondas)

```
EVIDENCIA carrera 0: ganador 5KHR-8MFX-PAWS-B89X, perdedor [usernameTaken]
EVIDENCIA carrera 1: ganador J348-N5V4-PQKY-3TKE, perdedor [usernameTaken]
EVIDENCIA carrera 2: ganador MDR1-S9PN-60S1-Y93A, perdedor [usernameTaken]
```

## 4. Componentes implementados

| Requisito | Implementación |
| --- | --- |
| Pantalla de creación | `CreateIdentityView`: nombre visible y usuario con validación en vivo, vista previa `@normalizado` y errores explícitos. Sin correo, teléfono ni contraseña |
| Nombre visible | `DisplayName`: 1–40 grafemas, espacios colapsados, sin caracteres de control ni bidireccionales, con emoji |
| Usuario único y normalizado | `Username`: NFKC, sin `@`, minúsculas, ASCII `^[a-z][a-z0-9_]{2,19}$` y 20 reservados. Unicidad con `usernames/{username}` en transacción y reglas |
| QSym ID seguro y único | `QSymID`: 80 bits de `SecRandomCopyBytes`, Crockford Base32 y hasta 5 candidatos comprobados dentro de la transacción. Independiente del UID |
| Asociación privada | `accounts/{uid}` → `{qsymId, createdAt}`. Solo la lee su propietario. El perfil público no contiene el UID |
| Autenticación anónima | La sesión anónima se crea solo al crear la identidad, si no hay sesión |
| Persistencia de sesión | Firebase Auth en el llavero y `restoreSession()` al arrancar (verificado entre instancias del repositorio en el mismo proceso) |
| Reserva atómica | Una transacción escribe reserva, perfil y asociación. Las reglas verifican la coherencia con `getAfter()` |
| QR personal | `QSymContactCode`: `qsym://id/<QSYMID>`, generado con Core Image. Rechaza cargas con consultas, fragmentos o credenciales |
| Búsqueda exacta | `IdentitySearchView`: por `@usuario` o QSym ID. Sin listados ni búsquedas parciales (reglas sin `list`) |
| Perfil propio | `ProfileView`: nombre, `@usuario`, QSym ID seleccionable, QR, búsqueda y estado del servicio |
| Errores y registros incompletos | Fases `.unresolved` (solo reintentar) e `.incomplete` (sin crear otra). Mensajes de `IdentityError` en español |
| Sin creación sobre una sesión no resuelta | `IdentityViewModel` solo ofrece crear tras `noSession` o `authenticatedWithoutIdentity`. El repositorio también lee `accounts/{uid}` dentro de la transacción |
| Sin pérdida accidental | No existe cierre de sesión. `IdentitySessionProvider.signOut()` lanza un error, y el perfil explica por qué |
| Icono V2 | `AppIcon.appiconset` sustituido por `QSym_AppIcon_1024.png`, idéntico byte a byte al entregado. `QSymMark` lo muestra en la interfaz sin modificarlo |
| Reglas (solo emulador) | `firebase/firestore.rules` con los tres bloques de identidad y la denegación por defecto final |
| Guardrails | Huella SHA-256 aprobada (`firestore.rules.sha256`), denegación final obligatoria, prohibición de `list` y `delete`, y compilación verificada en el emulador antes de las pruebas |

## 5. Pruebas (105)

| Grupo | Nº | Tipo | Dónde |
| --- | --- | --- | --- |
| 001-A (Core, Identity, MessageDraft, Infrastructure, DesignSystem y WelcomeViewModel) | 21 | Unitaria | Simulador: **sin regresiones** |
| 001-B1 (configuración, sonda, entornos y conectividad) | 21 | Unitaria | Simulador |
| 001-B1 integración | 7 | Integración | **Emulador**. Se adaptó una prueba (§7) |
| QSymID, Username, DisplayName, QR y búsqueda | 13 | Unitaria | Simulador |
| Coherencia cliente-reglas (patrones y reservados) | 2 | Unitaria | Simulador (lee `firebase/firestore.rules`) |
| InMemoryIdentityRepository y esquema y errores de Firestore | 11 | Unitaria | Simulador |
| IdentityViewModel e IdentitySearchViewModel | 10 | Unitaria | Simulador |
| QR y contraste del color de error | 2 | Unitaria | Simulador |
| QSym Identity: dos identidades, persistencia, sesión sin identidad, sin segunda identidad, usuario ocupado, **carrera ×3**, **5 registros concurrentes**, colisión de ID, colisiones agotadas y búsqueda sin sesión | 10 | **Integración** | **Emulador** |
| Reglas: sin sesión, asociación privada, perfiles ajenos, sobrescritura de usuario, 8 manipulaciones, segunda identidad directa, actualizaciones propias y sin enumeración | 8 | **Integración negativa** | **Emulador** |

## 6. Pendiente (no hecho en el 001-B2)

- **Pruebas remotas de la app:** no se ha ejecutado la app contra `lfaz-qsym-dev`. Requiere un simulador (la estación es Windows) y reglas desplegadas, que dependen del 001-B3.
- **Persistencia tras reiniciar la app:** está implementada (llavero) pero solo se ha probado entre instancias del repositorio en el mismo proceso. Prevista en el 001-B3 con relanzamiento real.
- **Recuperación ante errores de red:** el estado `.unresolved` y el botón «Reintentar» existen y están probados con un repositorio simulado. No hay prueba de corte de red real contra el emulador (001-B3).
- **Validación formal de las reglas** y su despliegue remoto (001-B3).
- **Escaneo de QR:** solo se genera; leer el código de otra persona queda fuera del alcance.
- **Cambio de nombre de usuario** y **recuperación de cuentas:** no implementados. Por eso no hay cierre de sesión.
- **Revisión visual humana:** nadie ha visto las pantallas en un dispositivo o simulador.

## 7. Errores encontrados y su resolución

| # | Error | Causa | Resolución |
| --- | --- | --- | --- |
| 1 | `incorrect argument label … serverTimestampBehavior:` (compilación) | El nombre Swift de la API es `data(with:)` | Corregido |
| 2 | 26 fallos de integración con `INVALID_ARGUMENT` (código 3) | Las reglas no compilaban: el parser rechaza `\s` en la expresión regular de `validDisplayName` (L56) | Se usa `[^ ]` (el cliente ya colapsa espacios) y se actualizó la huella. **Prevención:** `check-rules-compile.sh` hace fallar la CI con el error de compilación antes de las pruebas |
| 3 | Una prueba del 001-B1 esperaba que leer `profiles/{uid}` estuviera denegado | Cambio de diseño: los perfiles son legibles con sesión | La prueba comprueba ahora la denegación por defecto en otra colección (`private/…`). Cambio deliberado, no regresión |
| 4 | El paso de pruebas falló con código 126 al introducir `check-rules-compile.sh` | El script se subió sin el bit de ejecución (en Windows, `chmod` no se refleja en git) | `git update-index --chmod=+x`. Ninguna prueba llegó a ejecutarse en esa ejecución (#47613497267) |

## 8. Limitaciones

- **`displayName`:** las reglas acotan el tamaño a 160 (unidades que cuenta Firestore), mientras que el cliente limita a 40 grafemas. Un cliente manipulado podría guardar hasta 160 caracteres sin espacios en los extremos. Se revisará en el 001-B3.
- **Búsqueda por QSym ID:** la hace cualquier usuario con sesión, por diseño, sin limitación de frecuencia. El 001-B3 o posteriores pueden valorar App Check o límites de uso.
- **Cuenta anónima residual:** si la transacción de creación falla (usuario ocupado), la cuenta anónima queda sin identidad (`authenticatedWithoutIdentity`). Se reutiliza en el siguiente intento; no se crean cuentas nuevas.
- **Datos del emulador:** se comparten durante una ejecución. Las pruebas usan nombres aleatorios y clientes aislados (apps Firebase con nombre).
- **Firma ad hoc:** solo se usa en la acción de pruebas. La compilación de QSym sigue sin firma.

## 9. Restricciones respetadas

Sin correo, teléfono ni contraseña · sin mensajería real · sin plan Blaze · sin credenciales administrativas · **sin despliegue de reglas remotas** · sin TestFlight · Isocaus sin modificar · plist fuera del repositorio · 001-B3 no iniciado.

## 10. Decisiones solicitadas a LF’AZ

1. Aprobar el Sprint 001-B2.
2. Autorizar el 001-B3: validación formal de las reglas, persistencia tras reinicio, resiliencia de red y, después, el despliegue remoto de reglas.
3. Opcional: indicar si se elimina la cuenta anónima de prueba (`9l0H3n…`) del proyecto remoto.
