# Q0 · Resultados — C5 de 001-C (First Connection)

> **Autorización:** solo Q0, tras aprobarse C4 y conceptualmente el procedimiento C5
> ([propuesta](PROPOSAL-001-C5-PROCEDURE.md)).
> **Decisiones de LF’AZ:**
> - **D1 (opción A):** etiquetas `first-connection/v*`.
> - **D2:** se conserva la variante `identity`.
> - **D3:** Firebase remoto se valida antes de distribuir.
> - **Versión objetivo:** 0.2.0.
>
> **Rama:** `sprint/001-c-first-connection`.
> **Commits de Q0:** `24e6894` (cambios), `2ec6b03` (informe) y el commit que añade la evidencia de CI de `2ec6b03`.
> **Estado:** Q0 completado. Q1 y los pasos siguientes **no se han ejecutado** y esperan autorización expresa.

## 0. Resumen

| # | Tarea de Q0 | Resultado |
| --- | --- | --- |
| 1 | Bash 3.2 en los scripts de distribución | ✅ 14 apariciones en 4 scripts. Un guardrail nuevo impide que vuelvan |
| 2 | Workflows y scripts para `first-connection/v*` | ✅ Solo se acepta `first-connection/vN`. Pruebas positivas y negativas en la CI. La versión pasa a 0.2.0 |
| 3 | Protecciones equivalentes | ✅ Propuestas en un script que por defecto solo muestra el plan. **No se han aplicado** |
| 4 | Huellas SHA-256 completas | ✅ Las tres coinciden por tres vías: `Get-FileHash`, el blob de `HEAD` y el `.sha256` registrado |
| 5 | Autopruebas y guardrails | ✅ Locales: guardrails, autoprueba 13/13, protecciones del humo 16/16, ensayo de identidad 18/18 y de denegación total 11/11. El resto corre en la CI |
| 6 | CI del último commit | ✅ Ver §6 |
| 7 | Build y etiqueta propuestas | **0.2.0 (5)**, variante `identity`, etiqueta `first-connection/v1` |
| 8 | Registro del emulador en el historial | ✅ Sin credenciales ni datos personales. El historial no se reescribe |

No se desplegaron reglas ni índices y no se tocaron las protecciones de GitHub. No hay etiquetas, builds ni fusiones. `APPLE_UPLOAD_ENABLED=false`, Firebase sigue en Spark y las identidades y datos existentes no cambian.

## 1. Bash 3.2 en los scripts de distribución

**Causa:**
- El bash 3.2 de macOS lee el primer byte UTF-8 de `»` como parte del nombre de la variable.
- `«$name»` se convierte así en una variable inexistente.
- Con `set -u`, el script aborta justo al imprimir un mensaje de error, que se pierde.

| Script | Apariciones | Ejemplo corregido |
| --- | --- | --- |
| `scripts/dist/archive.sh` | 3 | `Archivado «${name}» fallido` |
| `scripts/ci/check-device-archive.sh` | 1 | `Archivo «${name}» fallido` |
| `scripts/ci/check-distribution.sh` | 1 | `número de compilación «${n}»` |
| `scripts/github/verify-protections.sh` | 9 | `Revisores inesperados: «${revs}»` |

- **Corrección:** todas las variables seguidas de un carácter no ASCII van ahora entre llaves.
- **Sin cambios necesarios:** los parámetros posicionales (`«$1»`) solo tienen un dígito y no se ven afectados.
- **Prevención:** `check-guardrails.sh` falla si un `.sh` versionado vuelve a tener una variable pegada a un carácter no ASCII.
  - Usa `perl`, porque el `grep` de macOS no admite `-P`.
  - Verificado en local: con el `archive.sh` antiguo falla y con el corregido pasa.

**Otros patrones revisados, sin cambios:**
- **`\"` dentro de `"$( … )"`:** quedan cinco casos en `smoke-test.sh` y en la batería C0. Todos han funcionado en bash 3.2, en la CI de C4 (humo 35/35 y C0 85/85), porque las comillas internas forman la expresión completa.
- **`"$@"` vacío con `set -u`:** las funciones de distribución siempre reciben argumentos. El caso «Sin argumentos» de las protecciones del humo pasa en la CI de macOS.

**Observación, no corregida porque no es bash:**
- `Set-QSymProtections.ps1` pasa a `gh` un filtro `--jq` con comillas dobles.
- PowerShell 5.1 las parte al pasarlas a un programa externo; PowerShell 7 no.
- El script nuevo de §3 lo evita. El antiguo no se toca porque sus protecciones ya están aplicadas.

## 2. Etiquetas `first-connection/v*` y versión 0.2.0

| Archivo | Cambio |
| --- | --- |
| `.github/workflows/distribute.yml` | Trabajo `first-connection` («QSym 0.2.0 — First Connection»). Se ejecuta solo si `github.ref` empieza por `refs/tags/first-connection/v`. Informe: `qsym-first-connection-report-<id>`. El resto no cambia: barreras, secretos, doble condición de subida y limpieza |
| `scripts/dist/verify-ref.sh` | Acepta solo `^refs/tags/first-connection/v[0-9]+(\.[0-9]+)*$` y sigue exigiendo una CI con éxito en ese commit |
| `scripts/dist/archive.sh` | Espera `CFBundleShortVersionString` 0.2.0. Manifiesto con `"version":"0.2.0"` |
| `scripts/ci/check-distribution.sh` | Ver la lista de comprobaciones nuevas |
| `QSym.xcodeproj/project.pbxproj` | `MARKETING_VERSION = 0.2.0` en las 8 configuraciones |
| `scripts/ci/check-release-config.sh`, `UITests/QSymUITests.swift` | Esperan 0.2.0 |

**Comprobaciones nuevas en `check-distribution.sh`:**
- el workflow no menciona `refs/tags/identity-preview`;
- `verify-ref` rechaza `identity-preview/v8`;
- `verify-ref` acepta `first-connection/v1` con la CI en verde y lo rechaza sin ella, con un `gh` simulado.

**Por qué no se aceptan ya las etiquetas `identity-preview/v*`:**
- Un `workflow_dispatch` lanzado desde una etiqueta ejecuta el workflow de esa misma etiqueta.
- Las `identity-preview/v1…v7` conservan su propio `distribute.yml` y siguen pudiendo rehacer la 0.1.0 tal como era.
- Una `identity-preview/v8` sobre código 0.2.0 solo crearía confusión, y por eso se rechaza.

**Requisito heredado:** GitHub solo permite lanzar a mano un workflow que exista en la rama por defecto.
- `distribute.yml` ya está en `main` (verificado, §3).
- Al lanzarlo con `--ref first-connection/v1`, se ejecuta la versión de la etiqueta, no la de `main`.

**Seguridad por defecto:**
- Hoy el entorno `testflight` solo admite `identity-preview/v*`.
- Mientras no se apliquen las protecciones de §3, cualquier ejecución desde `first-connection/v*` se rechaza en el entorno antes de recibir un solo secreto.

## 3. Protecciones propuestas (sin aplicar)

**Estado actual, leído en solo lectura con `verify-protections.sh`:** 14 correctas y 0 fallidas.
- revisor obligatorio `lffelinx-web`, sin bypass;
- única política de entorno `tag:identity-preview/v*`;
- 7 secretos;
- `APPLE_SIGNING_ENABLED=true` y `APPLE_UPLOAD_ENABLED=false`;
- los rulesets de `identity-preview` y de `main`.

### Propuesta, equivalente a la de `identity-preview/v*`

| # | Protección | Configuración |
| --- | --- | --- |
| P1 | Ruleset «first-connection tags: inmutables» | Etiquetas `refs/tags/first-connection/v*`. Reglas `update`, `deletion` y `non_fast_forward`. **Sin bypass**: nadie las mueve ni las borra |
| P2 | Ruleset «first-connection tags: creación» | Mismo patrón, regla `creation`. Bypass **solo** para el rol Admin (5), es decir, solo LF’AZ crea etiquetas |
| P3 | Entorno `testflight` | Se **añade** `tag:first-connection/v*` y **después** se **retira** `tag:identity-preview/v*`. El entorno nunca queda sin restricción. Revisor, bypass, secretos y variables no cambian |
| — | Rulesets de `identity-preview` | Se conservan: las etiquetas v1…v7 siguen siendo inmutables |

### Herramientas preparadas

**`scripts/github/Set-QSymFirstConnectionProtections.ps1`:**
- Sin `-Apply` solo hace lecturas y muestra el plan.
- Se detiene si `APPLE_UPLOAD_ENABLED` no es `false`.
- No carga secretos.
- Se probó en modo plan:

```
· (plan) Ruleset «first-connection tags: inmutables»
· (plan) Ruleset «first-connection tags: creación»
· (plan) Entorno testflight: añadir tag:first-connection/v*
· (plan) Entorno testflight: retirar tag:identity-preview/v*
Plan mostrado; no se ha cambiado nada.
```

**`verify-protections.sh`:**
- Admite `QSYM_TAG_PREFIX=first-connection`.
- Exige entonces la política `tag:first-connection/v*` y los rulesets P1 y P2, sin exclusiones.
- Sin la variable, comprueba lo de siempre.

**Cuándo aplicarlas:**
- En un paso propio, previo a Q4 (lo propongo como **Q3b**, después del humo remoto).
- Las aplica LF’AZ con `-Apply` y se verifican con `QSYM_TAG_PREFIX=first-connection QSYM_EXPECT_SECRETS=7`.
- Después se repite la prueba manual 7: borrar o mover una etiqueta `first-connection/v*` debe ser rechazado.

## 4. Huellas SHA-256 completas

Calculadas con `Get-FileHash` de PowerShell sobre la copia de trabajo y sobre el blob de `HEAD` (`git show`), y comparadas con el `.sha256` versionado. Los tres archivos de reglas están en `eol=lf`: la copia de Windows es idéntica byte a byte al blob de git.

| Archivo | SHA-256 | Bytes | Registro |
| --- | --- | --- | --- |
| Reglas **candidatas** 001-C `firebase/drafts/001-c/firestore.rules` | `8a4c51d99d6b88eff129d5619a2ea2a18d5b6b2d5caec7a56b72a4501bbbe31f` | 9 059 | ✅ coincide |
| Reglas de **identidad** `firebase/firestore.rules` (las desplegadas) | `e5bd7ff55c3d2a28bc0873118b16a32ac5bdd433bda44dc5f4a1e6d79df7c35d` | 5 527 | ✅ coincide |
| **Denegación total** `firebase/firestore.rules.deny-all` | `61a677f499ec834831baa83231084490b63a58b64608ed103e24d711e00dbff5` | 415 | ✅ coincide |
| Índices 001-C `firebase/drafts/001-c/firestore.indexes.json` | `f21de03ee6a8b8bb3587ac80298c2ad6a1946a2bf6a3bb30b3be155a4e902654` | 383 | Informativa: Q1 se crea a mano en la consola |

En C4 ya se comprobó que la candidata es idéntica byte a byte a la de identidad fuera del bloque 001-C, y la CI de este commit lo vuelve a verificar (§6). Si en Q2 la huella del archivo que se pegue en la consola no coincide, **no se publica**.

## 5. Registro del emulador en el historial

- **Archivo:** `firestore-debug.log`.
- **Historial:** entró por error en `037ea11` y se retiró en `9f4aa14`; ningún otro commit contiene registros del emulador.
- **Tamaño:** 2 774 líneas, 263 728 bytes.
- **Búsquedas, todas con 0 resultados:**
  - tokens JWT (`eyJ…`), `Bearer` y `Authorization`;
  - claves de API de Google (`AIza…`), claves privadas, `secret` y `password`;
  - correos electrónicos;
  - rutas de usuario (`C:\Users\…`, `/Users/…`, `/home/…`) y nombres de equipo;
  - los UID y nombres de las tres identidades protegidas, y el proyecto real `lfaz-qsym-dev`;
  - el nombre de LF’AZ.
- **Lo que sí contiene:**
  - arranque y trazas Java del emulador;
  - solo `127.0.0.1`;
  - solo el proyecto de demostración `demo-qsym`;
  - documentos de identidades ficticias de humo (`usernames/smoke_…`) y conversaciones de la batería local.
- **Conclusión:** no hay credenciales ni información personal. Como se indicó, **el historial no se reescribe**. `.gitignore` ya excluye estos registros.

## 6. Autopruebas, guardrails y CI

### Ejecución local (Windows, herramientas portátiles de C4)

| Prueba | Resultado |
| --- | --- |
| `check-guardrails.sh` (con el guardrail nuevo) | ✅ OK |
| `smoke-test.sh --self-test` | ✅ 13/13 |
| `test-smoke-guards.sh` | ✅ 16/16 |
| Ensayo de humo, reglas de identidad (emulador) | ✅ 18/18 |
| Ensayo de humo, denegación total (emulador) | ✅ 11/11 |
| `check-distribution.sh` | ✅ 49 correctas, incluidas las 4 de etiquetas. Las 3 que usan Python no se ejecutan en Windows (no hay Python); en la CI sí |
| Ensayo de integridad | Requiere `pwsh`, que no está en Windows: se ejecuta en la CI |
| `Set-QSymFirstConnectionProtections.ps1` | Sintaxis ✅ y modo plan ✅ (§3) |

### CI del commit `24e6894`

**Ejecución [48321019029](https://github.com/lffelinx-web/Qsym/actions/runs/48321019029), commit `24e6894`: ✅ éxito en el intento 2.**

**Intento 1 (2026-12-09 14:12 UTC):**
- La herramienta de Windows pasó en 26 s.
- *Build & Test (iOS Simulator)* se canceló a los 15 min **sin ejecutar ningún paso**. GitHub no le asignó un runner macOS: «The job was not acquired by Runner of type hosted even after multiple attempts», con el aviso de capacidad de los runners macOS arm64.
- No es un fallo del código. Es el mismo caso de la vigilancia de C4 §9, «Asignación de runners macOS».

**Intento 2:** se relanzó solo el trabajo cancelado, sin cambiar el commit.

| Trabajo | Resultado | Duración |
| --- | --- | --- |
| Herramienta de Windows del certificado de distribución (sin secretos) | ✅ | 26 s (intento 1, conservado) |
| Build & Test (iOS Simulator), Xcode 26.6 · Swift 6.3.3 | ✅ los 19 pasos | 15:08 → 15:45 UTC (37 min) |

| Paso de la CI | Resultado |
| --- | --- |
| Guardrails, con el guardrail nuevo de bash 3.2 (§1) | ✅ OK |
| Dependencias autorizadas, compilación y SDK enlazados | ✅ |
| Distribución interna (`check-distribution.sh`) | ✅ 65 correctas, 0 fallidas y 0 avisos. Incluye las 3 que usan Python y no corren en Windows, y las de etiquetas: solo `first-connection/v*`; `verify-ref` rechaza `identity-preview/v*`, ramas y etiquetas malformadas; acepta `first-connection/v1` con la CI en verde y lo rechaza sin ella |
| Archivo de dispositivo y configuración distribuida (0.2.0) | ✅ |
| Pruebas unitarias e integración (emulador) | ✅ 276 pruebas en 55 suites, 0 fallos y 0 omitidas (`QSYM_REQUIRE_NO_SKIPS=1`) |
| UITests | ✅ 8/8. **0** apariciones de `EVIDENCIA XCUITest`: no hizo falta la tolerancia de C4 |
| Ensayo de despliegue y reversión de reglas (emulador) | ✅ protecciones del humo 16/16, identidad 18/18, denegación total 11/11, mensajería 35/35 y ensayo de integridad (con `pwsh`) |
| C0–C4: reglas candidatas, batería negativa y reversión (emulador, sin despliegue) | ✅ C0 85/85, C4 81/81 y ensayo de reversión 35 + 19 + 12 + 35 |
| Capturas y registros | ✅ artefacto `qsym-ci-48321019029-2`, SHA-256 `4a76c68cc06796f6edc8d148d7d9f9fb37979620875f635056cca6a5e71d2efe` |

Todos los scripts se ejecutaron con el `/bin/bash` de macOS (3.2), que es donde se manifestaban los errores de §1.

### CI del commit del informe `2ec6b03`

`2ec6b03` solo cambia documentos (`ROADMAP.md`, la propuesta C5 y este informe). Su código es idéntico al de `24e6894`.

**Ejecución [48340860970](https://github.com/lffelinx-web/Qsym/actions/runs/48340860970): ✅ éxito en el intento 2.**

**Intento 1 (15:53 → 16:24 UTC): ❌**
- Falló **una** prueba de 58 en *Pruebas unitarias e integración*: «Otra identidad en la misma instancia del SDK…» (C4, `SecurityIsolationIntegrationTests`).
- Error `Caught error: .outcomeUnknown` a los 20,8 s, justo el tiempo límite de 20 s por envío (especificación §6.1). Un envío de la preparación no obtuvo confirmación del emulador a tiempo.
- Las otras 275 pruebas pasaron. Los dos ensayos de reglas posteriores no se ejecutaron por ese fallo.
- Ver §10.

**Intento 2 (16:25 → 16:49 UTC): ✅**
- Se relanzó solo el trabajo fallido, sin cambiar el commit.
- Pruebas unitarias e integración 276/276, con esa prueba en 11,7 s.
- UITests 8/8.
- Humo 16/16, 18/18, 11/11 y 35/35.
- C0 85/85, C4 81/81 y reversión 35 + 19 + 12 + 35.
- La herramienta de Windows ✅.

Según §7, la etiqueta solo podrá crearse sobre un commit con la CI en verde.

## 7. Build y etiqueta propuestas

| Elemento | Propuesta |
| --- | --- |
| Versión | **0.2.0** (`MARKETING_VERSION`, ya en el proyecto) |
| Número de build | **5**. La última en App Store Connect fue la 0.1.0 (4); se mantiene la numeración creciente sin reutilizar números |
| Variante | `identity` (D2) |
| Etiqueta | **`first-connection/v1`**, anotada, sobre el commit de este informe cuando su CI esté en verde (o el commit que LF’AZ apruebe) |
| Creación de la etiqueta | Solo en Q4, con autorización y después de aplicar las protecciones de §3 |
| Orden (D3) | Q1 índices → Q2 reglas → Q3 humo remoto → Q3b protecciones → Q4 build |

Orden previsto para Q4, que **no se ejecuta ahora**:

```
git tag -a first-connection/v1 <SHA aprobado> -m "QSym 0.2.0 — First Connection"
git push origin first-connection/v1
gh workflow run distribute.yml --repo lffelinx-web/Qsym --ref first-connection/v1 -f variant=identity -f build_number=5 -f signing_mode=local
```

## 8. Precisiones para C5 incorporadas al procedimiento

### 8.1 Reinstalación

- No se reinstala QSym en los dos iPhone existentes.
- La reinstalación (historial completo desde el servidor) se prueba con una **identidad desechable** nueva, `smoke_…` o `c5_…`.
- Esa identidad se crea en el iPhone 11 después de borrar la app **solo** si LF’AZ lo autoriza en Q5. Si no, se usa un tercer dispositivo o el simulador contra Firebase remoto.

### 8.2 Volumen y paginación

- **Más de 50 mensajes:** al menos **120** en la conversación A–B, más de dos páginas de 50.
- **Identidad desechable:** al menos **60** mensajes, para que la reinstalación cargue dos páginas.
- **Criterios:**
  - al desplazarse hacia arriba aparece la página siguiente, sin duplicados ni huecos;
  - el orden coincide con el de envío;
  - el recuento en *Firestore → Datos* (solo lectura) coincide.
- **Textos:** ficticios y numerados (`C5-A-001…`), para detectar huecos a simple vista.

### 8.3 Metodología de medición física

Los relojes de dos iPhone no están sincronizados al milisegundo, y la variante `identity` no muestra marcas de tiempo internas. Por eso las medidas se toman **desde fuera**, con una sola referencia temporal:

- **Referencia:** un tercer dispositivo graba en **cámara lenta a 240 fps** los dos iPhone en el mismo plano; cada fotograma son 4,2 ms. Si no hay un tercer dispositivo, se graba la pantalla del emisor y del receptor con la grabación de pantalla de iOS y se toma la peor de las dos, indicándolo.
- **Fotogramas medidos:**

| Medida | Fotograma inicial → final | Repeticiones | Resultado |
| --- | --- | --- | --- |
| **Latencia de entrega** | Toque en «Enviar» en el emisor → burbuja visible en el receptor | 20 por sentido (A→B, B→A), app en primer plano, wifi. 10 más con datos móviles si es posible | Mediana y p90 |
| **Confirmación** | Toque en «Enviar» → estado «Enviado» en el emisor | Las mismas 40 | Mediana y p90 |
| **Arranque en frío** | Toque en el icono tras cerrar la app desde el selector → lista de conversaciones interactiva | 5 por iPhone, más 1 tras reiniciar el dispositivo | Mediana y máximo |
| **Respuesta de la interfaz** | Desplazamiento continuo por los 120 mensajes y escritura rápida de 30 caracteres | 3 | Tirones visibles (fotogramas congelados más de 100 ms) y caracteres perdidos |
| **Recuperación tras desconexión** | Desactivar el modo avión con 3 mensajes pendientes → los 3 en «Enviado» en el emisor y visibles en el receptor | 3 | Tiempo hasta el último. Sin duplicados ni pérdidas |
| **Recuperación tras segundo plano** | Volver a primer plano tras 5 min con mensajes recibidos mientras tanto → todos visibles | 3 | Tiempo hasta el último |

- **Condiciones a anotar:** red, nivel de batería, modo de bajo consumo y versión de iOS.
- **Valores de referencia:** son una observación, no un criterio de bloqueo. Por ejemplo, una latencia mediana por debajo de 1 s con wifi.
- **Fallos que sí detienen la validación:** duplicados, pérdidas, desorden o acceso indebido, como ya estaba previsto.
- **Vídeos:** no se publican, porque pueden mostrar notificaciones o datos personales. Al informe solo van los tiempos.

### 8.4 Consumo: medido frente a estimado, y reconciliación del 4 % y el 6 %

**Medido en C4 (emulador, contadores del cliente):** para 25 mensajes hubo 84 peticiones, 81–82 documentos leídos y 26 escrituras. Es decir, **≈ 3,3 lecturas de documento por mensaje, medidas**.

**Estimado:** las lecturas que hacen las reglas (`get`/`exists`) no se ven desde el cliente. Se estiman en 2 por petición, ≈ 168, lo que da **≈ 10 lecturas por mensaje, estimadas**.

**La diferencia entre el 4 % y el 6 % es de alcance, no una contradicción:**

| Concepto (Spark: 50 000 lecturas al día) | Lecturas | % |
| --- | --- | --- |
| Mensajería: ≈ 200 mensajes × 10 (la cifra del 4 % de C4) | ≈ 2 000 | 4,0 % |
| Paginación: 2 iPhone × 3 páginas de 50, más la reinstalación desechable (60) | ≈ 400 | 0,8 % |
| Humo remoto Q3 (identidad, mensajería y una posible reversión) | ≈ 300 | 0,6 % |
| Arranques en frío y vueltas a primer plano medidos (≈ 25 × 8) | ≈ 200 | 0,4 % |
| Consola de Firebase en Q6 (el visor de datos también consume lecturas) | ≈ 300 | 0,6 % |
| **Validación completa de C5 (la cifra del 6 % de la propuesta)** | **≈ 3 200** | **≈ 6,4 %** |

- **Única medida real en remoto:** *Firebase → Uso*, con captura antes de Q1 y después de Q6, más una intermedia tras Q3.
- **En el informe de C5 se separarán:**
  - lo medido en *Uso*;
  - lo medido por el cliente (no hay contadores visibles en la variante `identity`, así que solo en el emulador);
  - lo estimado.
- **Umbral de detención:** si *Uso* supera **10 000 lecturas (20 %)** en el día, la validación se pausa y se revisa antes de seguir.

## 9. Requisitos para continuar con Q1

1. **Autorización expresa de Q1** (crear el índice compuesto en la consola). Sin ella no se hace nada en Firebase.
2. **CI en verde** del commit de este informe (§6). Las huellas de §4 coinciden.
3. **Captura de *Firebase → Uso*** del día, **antes** de Q1, hecha por LF’AZ. Es el punto de partida de §8.4. No se publica si contiene datos de la cuenta.
4. **Definición del índice** para la consola. Coincide con `firebase/drafts/001-c/firestore.indexes.json` (`f21de03e…2654`):
   - colección `conversations`;
   - `members` *Arrays* (CONTAINS);
   - `createdAt` *Descendente*;
   - ámbito *Colección*.
   - Además, la exención de índice de `messages.body`: *Exenciones → campo `body` de la colección `messages`*, sin índices.
5. **Verificación tras Q1:** el índice en estado *Habilitado*. Las reglas desplegadas siguen siendo las de identidad (`e5bd7ff5…c35d`), sin cambios hasta Q2.
6. **Decisiones pendientes para pasos posteriores**, que no bloquean Q1:
   - aplicar las protecciones de §3 como **Q3b**;
   - autorizar o no borrar la app del iPhone 11 para la identidad desechable (§8.1).

## 10. Riesgos y observaciones

| Riesgo | Estado |
| --- | --- |
| XCUITest intermitente al arrancar | En vigilancia: solo se tolera el error concreto y queda registrado (C4) |
| Error 400 aislado | En vigilancia: no se reproduce desde C3 |
| `outcomeUnknown` intermitente en la integración C4 «Otra identidad en la misma instancia del SDK» | **Nuevo, en vigilancia.** Una vez (48340860970, intento 1): un envío de preparación agotó los 20 s contra el emulador; pasó en el intento 2 con el mismo código. No se había visto en C4. Si se repite, se investigarán los tiempos del emulador en el runner antes de Q4 |
| Lecturas de reglas estimadas, no medidas | Se reconcilian con *Uso* en C5 (§8.4) |
| Ejecución desde `first-connection/v*` antes de aplicar §3 | Bloqueada por el entorno `testflight` (seguro por defecto) |
| `Set-QSymProtections.ps1` con PowerShell 5.1 | Observación (§1). No se usa en C5 |
| Ensayo de integridad no ejecutable en Windows | Cubierto por la CI de macOS |
