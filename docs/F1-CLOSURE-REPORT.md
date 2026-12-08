# Informe de cierre de F1: identidades reales (QSym 0.1.0 — Identity Preview)

> **Estado (2026-12-07): F1 propuesto para cierre con reservas documentadas (§8).**
> - Validado en remoto y en los dos iPhone: el registro, la unicidad, la búsqueda y la persistencia.
> - Integridad referencial comprobada por consola: 15/15, cero discrepancias.
> - Reservas: la prueba 4 sin validación física concluyente, la limitación del QR con la Cámara de iOS, la evidencia parcial del icono y el recuento de Firebase Authentication pendiente.
> - Nada se ha fusionado, distribuido ni desplegado después de P3.
>
> Las secciones 2 a 7 recogen el estado anterior a la consolidación; la §8 lo actualiza.

## 1. Resumen de F1

| Paso | Resultado | Evidencia |
| --- | --- | --- |
| P1 · Reglas de identidad publicadas (consola, LF’AZ) | ✅ 2026-12-07 23:08 UTC, `e5bd7ff5…c35d` | [REMOTE-SMOKE-RESULTS-F1.md](REMOTE-SMOKE-RESULTS-F1.md) |
| P2 · Pruebas de humo remotas | ✅ 12/12 (16 aserciones); una sesión → una identidad | ídem |
| P3 · 0.1.0 (4) `identity` en TestFlight interno | ✅ mismo IPA validado y subido (`318d65ed…f960`) | [DISTRIBUTION-RESULTS-F1-P3.md](DISTRIBUTION-RESULTS-F1-P3.md) |
| P4 · Validación física | ✅ 7 de 11 aprobadas · ⚠️ 4 sin evidencia específica | [PHYSICAL-RESULTS-001-B.md](PHYSICAL-RESULTS-001-B.md) |

## 2. Aprobado frente a no concluyente

**Aprobado**, con evidencia de LF’AZ y de la CI o el servidor:
- dos identidades independientes;
- rechazo del nombre duplicado;
- búsqueda bidireccional por `@usuario` y QSym ID, por 4G y por Wi-Fi;
- recuperación tras desconexión y reconexión;
- persistencia tras reiniciar los dos iPhone;
- unicidad en el servidor (P2);
- recuentos 3/3/3 en la consola.

**No concluyente o sin evidencia:**

| Prueba | Motivo | Cómo cerrarla |
| --- | --- | --- |
| **4 · Corte durante la transacción de registro** | No consta que el corte cayera dentro de la transacción. Cubierta en el emulador por `NetworkInterruptionTests` y en el servidor por las reglas (registro parcial → 403) | Repetición controlada con `@lfaz_prueba_c` y capturas (ver PHYSICAL-RESULTS-001-B) y comprobación de integridad |
| 6 · Cierre y reapertura | No informada por separado | 1 minuto: cerrar desde el selector y reabrir en cada iPhone |
| 10 · QR | No informada | Escanear el QR de A con la cámara de B |
| 11 · Icono V2 | No informada en la build 4 | Captura de inicio, selector y TestFlight |
| Integridad de las asociaciones | La consola muestra recuentos, no referencias cruzadas | §3 |

## 3. Comprobación de integridad de solo lectura

**Qué comprueba** `scripts/remote/Test-QSymIdentityIntegrity.ps1`:
- el esquema exacto de los tres tipos de documento;
- cada `accounts/{uid}` apunta a un perfil que existe;
- cada perfil tiene **exactamente una** cuenta: una sesión → una identidad, sin perfiles huérfanos ni compartidos;
- perfil y reserva de nombre se apuntan mutuamente, sin reservas huérfanas;
- los recuentos de las tres colecciones son iguales;
- inventario de identidades, con aviso de cualquier nombre que no siga el patrón ficticio (`lfaz_prueba_*`, `smoke_*`).

**Cómo trabaja:**
- Solo hace **GET** paginados: no escribe, no borra y no toca las reglas.
- De cada UID solo imprime los 6 primeros caracteres.
- **Ensayada:** en la CI, contra el emulador, con datos coherentes (pasa) y corrompidos a propósito (falla y señala cada documento). En local se probó con Windows PowerShell 5.1 contra un servidor simulado.

**Por qué necesita acceso administrativo:** las reglas de identidad prohíben listar colecciones, a propósito. Recorrer todas las asociaciones requiere un acceso que no pasa por las reglas.

| Opción | Credenciales | Qué hace LF’AZ |
| --- | --- | --- |
| **A · Consola (recomendada para 3 identidades)** | Ninguna nueva | En *Firestore → Datos*, para cada uno de los 3 `accounts/{uid}`, anotar el `qsymId`; abrir `profiles/{qsymId}`, anotar `username`; abrir `usernames/{username}` y comprobar que su `qsymId` es el mismo. 9 lecturas |
| **B · Script** (requiere **autorización**) | **Nuevas:** Google Cloud CLI en la estación Windows y `gcloud auth login` con la cuenta propietaria de `lfaz-qsym-dev`. El token OAuth dura unos 60 minutos, se guarda en un archivo privado y se borra al terminar | `gcloud auth print-access-token > C:\privado\token.txt`, después `powershell -ExecutionPolicy Bypass -File scripts\remote\Test-QSymIdentityIntegrity.ps1 -Remote -TokenFile C:\privado\token.txt -ExpectIdentities 3` y, por último, borrar el archivo |

La opción B no usa cuentas de servicio ni guarda nada en el repositorio o la CI. Cuesta unas 9
lecturas de la cuota de Spark.

## 4. Estado de la CI, las protecciones y el PR #2 (2026-12-08)

- **CI:** verde en el último commit con todos los trabajos (`49f159f`: Build & Test y la herramienta de Windows).
  - En la CI de `49f159f`, el ensayo de reglas pasó 16/16 (identidad) y 11/11 (reversión).
  - La CI de este informe incluye el nuevo ensayo de la comprobación de integridad.
- **Protecciones:** `verify-protections.sh` da 14 correctas y 0 fallidas:
  - entorno `testflight` con revisor y sin bypass;
  - solo etiquetas `identity-preview/v*`;
  - 7 secretos;
  - `APPLE_SIGNING_ENABLED=true` y `APPLE_UPLOAD_ENABLED=false`;
  - etiquetas inmutables;
  - `main` exige PR, conversaciones resueltas y «Build & Test» con la rama actualizada.
- **PR #2** «Sprint 001-B: QSym Identity»: **borrador**, abierto, del autor `lffelinx-web`.
  - Tamaño: 66 commits por delante de `main`, 169 archivos, +13 465 / −111.
  - Comprobaciones del último commit: ✅.
  - **Estado de fusión:** `CONFLICTING`. Hay un único conflicto, de tipo *add/add*, en `.github/workflows/distribute.yml`.
  - Origen del conflicto: `main` recibió en el PR #3 una versión mínima del workflow para poder lanzarlo a mano. La de la rama es la completa y validada (firma local, verificaciones y limpieza).

## 5. Propuesta de integración en `main` (no ejecutada)

1. **Resolver el conflicto en la rama**, no en `main`:
   - fusionar `origin/main` en `sprint/001-b-identity` conservando **la versión de la rama** de `distribute.yml`;
   - comprobar que el archivo resultante es idéntico byte a byte al de `identity-preview/v7`.
2. **CI en verde** sobre ese commit: Build & Test, la herramienta de Windows y los ensayos de reglas y de integridad.
3. **Revisión:**
   - marcar el PR como listo (*Ready for review*);
   - actualizar su descripción con F0 y F1 y los enlaces a los informes;
   - resolver todas las conversaciones.
   - `main` no exige aprobaciones (0), pero sí las conversaciones resueltas y la rama actualizada.
4. **Método de fusión: *merge commit*** (no *squash*):
   - conserva en `main` los commits a los que apuntan las etiquetas `identity-preview/v1…v7`;
   - conserva los SHA citados en los informes de evidencia.
5. **Después de fusionar:**
   - la rama `sprint/001-b-identity` se conserva hasta cerrar las pruebas pendientes de §2;
   - el Sprint 001-C parte de `main` en una rama nueva.

**Riesgos:**
- **Workflow de `main`:** `distribute.yml` en `main` pasará a ser el validado. Se lanza siempre a mano, desde etiquetas y con aprobación. No cambia nada del entorno protegido.
- **Reglas:** no se despliega nada al fusionar. Las reglas remotas solo cambian desde la consola y con autorización.

## 6. Autorizaciones que se solicitan

| # | Acción | Efecto |
| --- | --- | --- |
| 1 | Completar las pruebas 4, 6, 10 y 11 (§2) | Según [F1-PENDING-TESTS-PROCEDURE.md](F1-PENDING-TESTS-PROCEDURE.md): 6, 10 y 11 en A y B sin tocar sus identidades; la 4 en un tercer dispositivo (4-A) o con evidencia combinada (4-B) |
| 2 | Comprobación de integridad: **opción A (consola), elegida por LF’AZ**. La B queda descartada: no se generan credenciales ni tokens | Solo lectura |
| 3 | Pasos 1–3 de §5 | **Hechos los pasos 1 y 2** (§7). El PR sigue en borrador hasta autorizar el cambio a «listo para revisión» |
| 4 | Paso 4 de §5: fusión con *merge commit* | Requiere una autorización aparte, al final |

## 7. Revisión de LF’AZ y preparación del PR #2 (2026-12-08)

**Decisiones de LF’AZ:**
- Integridad: **opción A (consola)**. No se generan credenciales ni tokens OAuth.
- Pruebas pendientes sin comprometer las identidades de A y B: [F1-PENDING-TESTS-PROCEDURE.md](F1-PENDING-TESTS-PROCEDURE.md).

**Preparación del PR #2** (solo en `sprint/001-b-identity`; nada fusionado):

| Paso | Resultado |
| --- | --- |
| Conflicto de `distribute.yml` | Resuelto en la rama con el merge `32eaeab` (`main` → rama), conservando la versión de la rama |
| Equivalencia con `identity-preview/v7` | **Idéntico**. `distribute.yml` es el mismo blob (`ba8d9b8…`) y también lo son `archive.sh`, `signing.sh`, `asc-profile.py`, `cn-normalization.py`, `inspect-signatures.sh`, `redact.sh`, `upload.sh`, `verify-ref.sh`, `firebase-config.sh` y `Export-QSymDistributionCertificate.ps1`. Desde v7 tampoco cambian la app, las reglas ni los paquetes. Lo único añadido son la comprobación de integridad y su ensayo en la CI |
| CI de `32eaeab` ([47967557026](https://github.com/lffelinx-web/Qsym/actions/runs/47967557026)) | ✅ Build & Test y ✅ herramienta de Windows · paquetes y unitarias: 48 + 30 + 24 + 13 + 6 + 3 pruebas · integración en el emulador: 36 pruebas en 5 suites · ensayo de reglas: 16/16 (identidad) y 11/11 (reversión) · comprobación de integridad ensayada · guardrails OK |
| Estado del PR | `MERGEABLE`, sigue en **borrador** (`BLOCKED` solo por serlo). Descripción actualizada para la revisión |

**Pendiente de autorización:**
- pasar el PR a «listo para revisión»;
- la fusión (*merge commit*);
- las pruebas de [F1-PENDING-TESTS-PROCEDURE.md](F1-PENDING-TESTS-PROCEDURE.md).

## 8. Consolidación de la evidencia física y cierre (2026-12-07)

Detalle completo en [PHYSICAL-RESULTS-001-B.md](PHYSICAL-RESULTS-001-B.md).

**Integridad referencial (opción A, consola, LF’AZ):**
- 3 documentos en `accounts`, 3 en `profiles` y 3 en `usernames`.
- 15 de 15 comprobaciones de campos satisfactorias y cero discrepancias referenciales.
- Sin perfiles ni reservas huérfanas entre los documentos inspeccionados.
- Las 3 identidades son ficticias: `lfaz_prueba_a`, `lfaz_prueba_b` y `smoke_cq8v9opo`. Sus `displayName` (Prueba A, Prueba B y Smoke Test) coinciden.

**Pruebas pendientes de §2:**

| Prueba | Resultado |
| --- | --- |
| 6 · Cierre y reapertura | ✅ Confirmada, repetida |
| 10 · QR | ✅ Contenido correcto, **con limitación**: la Cámara de iOS detecta el código pero no encuentra datos utilizables. Sin causa definitiva atribuida. Propuesta: lector de QR integrado en una etapa posterior |
| 11 · Icono V2 | ✅ En Inicio y TestFlight del dispositivo fotografiado; el resto de la evidencia no se aportó |
| 4 · Corte durante el registro | ⚠️ **Opción 4-B:** evidencia combinada (emulador, reglas, integridad remota y registro físico de B) con **reserva explícita** por falta de validación física concluyente |

**Reservas con las que se cierra F1:**

| # | Reserva | Cómo se levantaría |
| --- | --- | --- |
| R1 | Prueba 4 sin validación física concluyente | Opción 4-A en un tercer dispositivo |
| R2 | El QR no es útil con la Cámara de iOS | Lector de QR integrado (etapa posterior, fuera de 001-C) |
| R3 | Icono V2: falta el selector de apps y el segundo iPhone | Captura cuando convenga; no bloquea |
| R4 | Recuento de usuarios en Firebase Authentication sin comprobar | Lectura en la consola. Puede haber más cuentas que identidades, nunca una cuenta con dos |

**Integración:**
- Se propone cerrar F1 con estas reservas e integrar el PR #2 en `main` con *merge commit*, **sujeto a la autorización expresa de LF’AZ**.
- Antes de solicitar la fusión se verificó de nuevo la CI del último commit (resultado en el mensaje de cierre y en el PR).
- Después de la integración, y solo entonces, se prepara C0 de 001-C desde `main`.
