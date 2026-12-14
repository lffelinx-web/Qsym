# Q3b · Resultados — Sprint 001-C, etapa C5

> **Estado:** **aprobado por LF’AZ** el 2026-12-13 (resultados de Q3b y verificación de P1–P5 con 18/18). Incorporado al repositorio con la consolidación de 001-C (K1), una vez saneado.
> **Versión publicada:** los nombres de usuario de prueba y de humo se sustituyen por marcadores (`<prueba A>`, `<prueba B>`, `<humo F1>`, `<humo Q3-1>`, `<humo Q3-2>`), y se omiten los fragmentos de identificadores y los datos de cuentas. Los recuentos y resultados no cambian.
> **Nota de consolidación (K1, 2026-12-13):** las autorizaciones, restricciones, propuestas y estados de este documento corresponden al momento en que se redactó y se conservan sin cambios como evidencia. Estado vigente: C5 y Q6 cerrados, I-8 en E4 con tres reservas, I-18 abierta y **First Connection — COMPLETED · INTERNAL PROTOTYPE** (ver `C5-REPORT-001-C5.md` §9).
> **Fecha:** 2026-12-12. **First Connection:** `429aeca` (`sprint/001-c-first-connection`).
> **Q4 no está autorizado.** No se ha creado ninguna etiqueta. `APPLE_UPLOAD_ENABLED=false`.

## 1. Decisiones registradas

| Fecha | Decisión de LF’AZ | Evidencia |
|---|---|---|
| 2026-12-12 | **E2 aprobado** para las correcciones integradas, conforme al criterio original | CI 49032818588 (`e6a1102`) y 49037090135 (`429aeca`), ambas `push` y completamente en verde |
| 2026-12-12 | **E2-X superado por E2.** Se conserva como antecedente histórico (`C5-EXPERIMENTAL-ACCEPTANCE-001-C5.md`, sin cambios) | — |
| 2026-12-12 | La aprobación de E2 **no cierra** las incidencias pendientes de validación física. E3 y E4 dependen de Q5 | — |
| 2026-12-12 | **`429aeca`, candidato provisional para Q4**, sujeto a verificación definitiva (§5) | — |
| 2026-12-12 | P1–P5 aplicadas por LF’AZ desde Windows | Verificador 18/18 (§2) |

## 2. Aplicación de P1–P5 (LF’AZ, Windows)

1. Verificación inicial: 14/14 con `identity-preview`.
2. Modo plan con seis pasos y `-Apply` con seis operaciones en verde.
3. Primera verificación final: **17/18**. Único fallo: «Falta el ruleset first-connection tags: creación» (incidencia Q3b-1, §4).
4. Corrección de Q3b-1 renombrando el ruleset, sin repetir `-Apply` ni revertir nada.
5. Verificación final de LF’AZ: **18 correctas, 0 fallidas**.

### 2.1 Verificación independiente (Claude, solo lectura)

`QSYM_TAG_PREFIX=first-connection QSYM_EXPECT_SECRETS=7 scripts/github/verify-protections.sh` sobre `429aeca`: **18 correctas, 0 fallidas**.

| Comprobación | Resultado |
|---|---|
| Entorno `testflight` | Revisor obligatorio `lffelinx-web`. `can_admins_bypass=false`. Política personalizada con **una sola** entrada: `tag first-connection/v*` (id 70713168). Ya no admite `identity-preview/v*` |
| Secretos | 7, con sus nombres esperados |
| Variables | `APPLE_SIGNING_ENABLED=true`, **`APPLE_UPLOAD_ENABLED=false`** |
| Rulesets | Exactamente 6, sin duplicados: los dos de `identity-preview`, los dos nuevos de `first-connection` (inmutables, id 29392873; creación solo para Admin, id 29392874), `ramas sprint` (id 29392884) y `Protección de main`. Bypass: solo Admin en los de creación; ninguno en los demás |
| Protección de main | Sin cambios: PR obligatorio, conversaciones resueltas, check de iOS estricto |
| Actions (P5) | `enabled=true`, `allowed_actions=all`, **`sha_pinning_required=true`**. Permisos por defecto: `read`; las Actions no aprueban PR |
| Etiquetas | Solo `identity-preview/v1`–`v7`. **No existe ninguna `first-connection/*`** |

## 3. Compatibilidad estática con P5 (sin CI)

Revisé todos los `uses:` de `.github/` en las **18 referencias** remotas: todas las ramas y las siete etiquetas `identity-preview`.

- 153 referencias a acciones, solo dos distintas, **todas fijadas por SHA completo**:
  - `actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1` (v7.0.1), 71 usos;
  - `actions/upload-artifact@cf430e030ddbb5b0abf93d22962f4752f3646cd9` (v7.0.2), 82 usos.
- Ninguna acción sin fijar, ninguna acción local (`action.yml`), ningún workflow reutilizable y ninguna imagen `docker://`.
- En `429aeca`, `ci.yml`, `b4-prototype.yml` y `distribute.yml` usan solo esas dos.

**Conclusión:** P5 no bloquea ningún workflow existente.

**Sin comprobar:** el comportamiento real en ejecución. La primera ejecución bajo P5 será la próxima que ocurra de forma natural. No se lanza ninguna con ese fin.

## 4. Incidencia Q3b-1 · codificación del nombre del ruleset

| Campo | Contenido |
|---|---|
| Síntoma | Verificador 17/18: «Falta el ruleset first-connection tags: creación» |
| Causa | `Set-QSymFirstConnectionProtections.ps1`, función `Invoke-GhJson` (línea 32): `Set-Content -Encoding Ascii` en PowerShell 5.1 sustituye cada carácter no ASCII por `?`. El ruleset 29392874 se creó como `first-connection tags: creaci?n`. Los otros nombres son ASCII y no se vieron afectados |
| Impacto en la protección | **Ninguno.** El tipo, el patrón `refs/tags/first-connection/v*`, la regla `creation` y el bypass `RepositoryRole:5` (modo `always`) eran correctos desde la aplicación |
| Riesgo latente | La comprobación de idempotencia del script compara nombres. Repetir `-Apply` habría creado un ruleset duplicado |
| Corrección aplicada | LF’AZ renombró el ruleset en su lugar (mismo id 29392874) con el nombre codificado como `ó`. Verificador 18/18 |
| Corrección permanente | **Pendiente.** En el script, escribir el JSON en UTF-8 sin BOM. Por decisión de LF’AZ, no se abre todavía como frente de trabajo. Mientras tanto, **no se debe volver a ejecutar `-Apply`** |

## 5. Verificación definitiva del candidato `429aeca`

| Criterio | Resultado |
|---|---|
| Está en First Connection | Sí, es la cabeza de `sprint/001-c-first-connection` |
| CI con éxito según `verify-ref.sh` (`ci.yml`, `--commit`, `success`) | **1**: 49037090135, evento **`push`**. Mejora el matiz de `b83588b`, cuya única ejecución era de PR (49011092834) |
| Contenido frente a `b83588b` (evaluado en E2-X) | `git diff b83588b 429aeca`: solo `docs/` y `scripts/github/` (6 archivos). **Ninguna diferencia en la app, las pruebas, las reglas ni los workflows** |
| Resultado de 49037090135 | Unitarias 12/30/37/111/6/39, integración 65, interfaz 8/8 sin reinicios, I-14 a 214 ms con 0 violaciones, ensayo de despliegue, R3/R4 0/6 fallos, Windows 160/160 |
| `distribute.yml` en `429aeca` | Igual que en `b83588b`. Solo acciones fijadas por SHA. Trabajo `first-connection` limitado a `refs/tags/first-connection/v*`, entorno `testflight`, permisos `contents: read` y `actions: read` |

**Conclusión:** `429aeca` cumple todos los requisitos para ser la base de `first-connection/v1`. Sustituye a `b83588b`, que queda registrado como candidato anterior equivalente.

## 6. Propuesta definitiva de Q4 (pendiente de autorización)

Sigue la ruta mínima del plan (§10, pasos 4 y 5) con `429aeca` en lugar de `b83588b`. **La ejecuta LF’AZ.** Claude no crea etiquetas, no cambia variables y no lanza la distribución.

### 6.1 Antes de nada (paso 4)

- **Firebase → Uso:** guardar una captura de referencia (no se publica).
- **TestFlight:**
  - anotar la build vigente (0.1.0 (4)) y su fecha de caducidad;
  - confirmar que el número **5** no se ha usado en App Store Connect. Desde aquí no puedo comprobarlo.
- **Reversión del plan (§8):** retirar una build no restaura la anterior. Bajar de la 0.2.0 a la 0.1.0 **no está comprobado**; la vía preferente es Q-R más una 0.2.x corregida. Tras P3, la 0.1.0 ya no se puede redistribuir desde la CI.
- **Verificador:** 18/18 justo antes de empezar.

### 6.2 Etiqueta (paso 4)

P1 hace la etiqueta **inmutable**: si se crea mal, no se corrige y se pasa a `v2`.

```powershell
git fetch origin
git tag -a first-connection/v1 429aeca69e80c59001c3f30b060e14607d7c572d -m "QSym 0.2.0 (5) - First Connection"
git push origin refs/tags/first-connection/v1
git ls-remote --tags origin first-connection/v1
```

La etiqueta debe apuntar a `429aeca`. Si es anotada, a su objeto, que se resuelve en `429aeca` con `^{}`.

### 6.3 Build y subida (paso 5), una sola ejecución

```powershell
gh variable set APPLE_UPLOAD_ENABLED --env testflight --body true -R lffelinx-web/Qsym
gh workflow run distribute.yml -R lffelinx-web/Qsym --ref first-connection/v1 -f variant=identity -f build_number=5 -f signing_mode=local -f authorization=UPLOAD_INTERNAL_TESTFLIGHT
```

1. Aprobar la ejecución en el entorno `testflight` (revisor obligatorio).
2. El workflow:
   - verifica la etiqueta y la CI con `verify-ref.sh` (debe decir `CI con éxito: 1`);
   - aplica los guardrails;
   - archiva y firma en local;
   - valida con Apple;
   - sube el IPA validado;
   - retira el material de firma;
   - publica solo el informe, con el SHA-256 del IPA.
3. **Al terminar, con éxito o con fallo:**

```powershell
gh variable set APPLE_UPLOAD_ENABLED --env testflight --body false -R lffelinx-web/Qsym
```

4. Verificador 18/18, que comprueba de nuevo `APPLE_UPLOAD_ENABLED=false`.

### 6.4 Detención

- Si la ejecución falla, **no se relanza**:
  - se pone `APPLE_UPLOAD_ENABLED=false`;
  - se conserva el informe;
  - se presenta el diagnóstico.
- Si hay que reintentar, se usa un número de compilación nuevo y, si cambia el contenido, la etiqueta `v2`. Ambas cosas requieren una autorización nueva.
- Se aplican las condiciones de detención del plan (§8): pérdida, duplicado efectivo, acceso entre identidades, bloqueo o `FAILED_PRECONDITION`.

### 6.5 Después (Q5)

Instalar la 0.2.0 (5) **como actualización** en los dos iPhone, sin desinstalar, y seguir el protocolo físico del plan (§7) con F-1 a F-3. Claude prepara la hoja de resultados.

## 7. Pendientes

- Corrección permanente del script (Q3b-1, §4), no iniciada.
- La primera ejecución real bajo P5.
- Incorporar este informe al repositorio en la próxima PR prevista (no se crea una solo para registrarlo). **→ En curso: consolidación de 001-C (K1).**
- Incidencias abiertas hasta la validación física: I-6, I-10, I-14, I-15 e I-16, conforme a sus registros.
