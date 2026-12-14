# Q2 · Procedimiento — publicación de las reglas 001-C (C5 de 001-C)

> **Estado:** **ejecutado** el 2026-12-09 desde un iPhone, con el anexo §10 ([resultados](Q2-RESULTS-001-C5.md)). Se conserva como referencia para futuras publicaciones y reversiones.
> **Ejecuta:** LF’AZ, en la consola de Firebase (vía A del [plan de despliegue](DEPLOYMENT-RULES-PLAN.md)). Sin CLI y sin credenciales administrativas.
> **Destino único:** proyecto `lfaz-qsym-dev`, base de datos **(default)**, región `northamerica-south1`.
> **Precede a:** Q3, el humo remoto, que es otra autorización. Q2 termina cuando las reglas están publicadas y verificadas, o tras la reversión.

## 1. Archivos y huellas

| Uso | Archivo | SHA-256 | Líneas · bytes |
| --- | --- | --- | --- |
| **Publicar** (candidata 001-C) | `firebase/drafts/001-c/firestore.rules` | `8a4c51d99d6b88eff129d5619a2ea2a18d5b6b2d5caec7a56b72a4501bbbe31f` | 194 · 9 059 |
| Reversión preferente (identidad, **la desplegada hoy**) | `firebase/firestore.rules` | `e5bd7ff55c3d2a28bc0873118b16a32ac5bdd433bda44dc5f4a1e6d79df7c35d` | 119 · 5 527 |
| Reversión extrema (denegación total) | `firebase/firestore.rules.deny-all` | `61a677f499ec834831baa83231084490b63a58b64608ed103e24d711e00dbff5` | 13 · 415 |

**Qué cambia con la candidata y qué no:**
- Es idéntica byte a byte a la de identidad **fuera** del bloque `>>> 001-C BORRADOR C0` (línea 114) … `<<< 001-C BORRADOR C0` (línea 187). La CI lo comprueba en cada commit.
- Las identidades y la app 0.1.0 (4) instalada en los iPhone siguen funcionando igual.
- Lo único que se añade es la mensajería de SPEC-001-C §4.2, §4.3 y §5.2.

## 2. Condiciones previas, todas obligatorias

1. **Autorización expresa de Q2** por LF’AZ.
2. **Commit:** el repositorio local en `d61b99d` o en un commit posterior de `sprint/001-c-first-connection` cuya CI esté en verde y que no cambie ninguno de los tres archivos de §1.
3. **Índice:** el compuesto de Q1 sigue en **Habilitado**, y la exención de `messages.body` sigue registrada.
4. **Captura de *Firebase → Uso*** inmediatamente antes.
5. **Disponibilidad:** Claude disponible para Q-R, por si hiciera falta revertir.

## 3. Integridad antes de publicar (PowerShell, en la raíz del repositorio)

```powershell
git status --short          # sin cambios en firebase\
git rev-parse --short HEAD  # d61b99d o el commit aprobado
(Get-FileHash firebase\drafts\001-c\firestore.rules -Algorithm SHA256).Hash.ToLower()
(Get-FileHash firebase\firestore.rules -Algorithm SHA256).Hash.ToLower()
(Get-FileHash firebase\firestore.rules.deny-all -Algorithm SHA256).Hash.ToLower()
```

Las tres huellas deben coincidir con §1. **Si alguna no coincide, no se publica.**

Para facilitar el paso 5, se define esta función en la misma ventana de PowerShell. Calcula la huella del texto que haya en el portapapeles. Antes, normaliza los saltos de línea a LF y deja un único salto final. Esta comprobación se ensayó en Windows PowerShell 5.1:
- Ida y vuelta del archivo por el portapapeles con CRLF: da `8a4c51d9…be31f`.
- Un solo carácter alterado: da otra huella.

```powershell
function Get-QSymClipboardRulesHash {
    $t = ((Get-Clipboard -Raw) -replace "`r`n", "`n").TrimEnd() + "`n"
    $sha = [Security.Cryptography.SHA256]::Create()
    (($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($t)) | ForEach-Object { $_.ToString('x2') }) -join '')
}
```

## 4. Publicación (consola)

1. Copiar la candidata al portapapeles:
   ```powershell
   Get-Content firebase\drafts\001-c\firestore.rules -Raw -Encoding UTF8 | Set-Clipboard
   Get-QSymClipboardRulesHash   # debe dar 8a4c51d9…be31f antes de pegar
   ```
2. Abrir el proyecto **lfaz-qsym-dev** → *Firestore Database* y comprobar la base de datos **(default)**, `northamerica-south1`.
3. Pestaña *Reglas*. Anotar la entrada actual del historial: debe ser la del 2026-12-07 a las 23:08 UTC.
4. En el editor: **Ctrl+A** y **Ctrl+V**.
5. Revisar antes de publicar:
   - La línea 1 es `rules_version = '2';`.
   - El editor llega a la línea 194.
   - Se ven los marcadores `>>> 001-C BORRADOR C0` (línea 114) y `<<< 001-C BORRADOR C0` (línea 187).
   - El editor no marca ningún error.
6. Pulsar **Publicar**. Anotar la hora (local y UTC) y la entrada nueva del historial.
   - No usar «Restaurar» del historial: pegar el archivo garantiza el contenido exacto.

## 5. Verificación del contenido publicado

La consola no muestra la huella del ruleset. Se verifica el **texto publicado**:

1. Recargar la pestaña *Reglas* (F5) para ver lo que hay en el servidor, no lo que quedó en el editor.
2. En el editor: **Ctrl+A** y **Ctrl+C**.
3. En PowerShell:
   ```powershell
   Get-QSymClipboardRulesHash   # debe dar 8a4c51d99d6b88eff129d5619a2ea2a18d5b6b2d5caec7a56b72a4501bbbe31f
   ```
4. El historial muestra **una** publicación nueva, la de este paso, y ninguna otra.
5. Captura de *Firebase → Uso*.

**Si la huella no coincide:**
- Puede ser un artefacto de la copia, pero no se da por buena.
- Se aplica **Q-R a la identidad** (§7) y se investiga antes de reintentar.

**Verificación funcional:** que la mensajería funciona y que todo lo demás sigue denegado es el humo remoto, **Q3**. Necesita su propia autorización.

## 6. Exposición entre Q2 y Q3

**Qué permiten las reglas candidatas:** a una identidad con sesión, abrir conversaciones canónicas con otra identidad existente y enviarle mensajes. Todo lo demás sigue denegado, como se ensayó en C4: lectura ajena, suplantación, edición, borrado y consultas de grupo.

**Por qué la exposición es baja:**
- Ninguna app instalada usa la mensajería: los iPhone tienen la 0.1.0 (4).
- Hasta la build 0.2.0 (Q4), las únicas escrituras de mensajería serán las del humo.

**Recomendación:** ejecutar Q3 poco después de Q2, o revertir a la identidad si Q3 se va a retrasar varios días.

## 7. Reversión (Q-R)

**Cuándo:**
- Cualquier huella que no coincida (§3 o §5).
- Un error del editor después de publicar.
- Cualquier ❌ o `000` en Q3.
- Un comportamiento inesperado.
- La decisión de LF’AZ, en cualquier momento.

**Qué se conserva:** no se borra nada. Las conversaciones y los mensajes se quedan guardados e inaccesibles, y las identidades no cambian. Los índices de Q1 se mantienen, porque no conceden acceso. Todo esto se ensayó en C4: candidata → identidad → denegación total → candidata, sin pérdida de datos.

### 7.1 Preferente: volver a las reglas de identidad

1. Ejecutar en PowerShell:
   ```powershell
   Get-Content firebase\firestore.rules -Raw -Encoding UTF8 | Set-Clipboard
   Get-QSymClipboardRulesHash   # e5bd7ff55c3d2a28bc0873118b16a32ac5bdd433bda44dc5f4a1e6d79df7c35d
   ```
2. En *Reglas*: **Ctrl+A**, **Ctrl+V** y **Publicar**. El editor debe llegar a la línea 119, sin los marcadores 001-C. Anotar la hora y la entrada del historial.
3. Recargar, **Ctrl+A** y **Ctrl+C**. `Get-QSymClipboardRulesHash` debe dar `e5bd7ff5…c35d`.
4. Verificación funcional, que hace Claude:
   ```bash
   bash scripts/remote/smoke-test.sh --remote "/c/ruta/privada/GoogleService-Info.plist" --expect identity
   ```
   Comprueba que la identidad funciona y que la mensajería queda **denegada**. Si la reversión ocurre dentro de Q2, esta verificación necesita el visto bueno de LF’AZ en ese momento, porque escribe un residuo de humo de identidad.

### 7.2 Extrema: denegación total

Igual que 7.1, con estos cambios:
- **Archivo:** `firebase/firestore.rules.deny-all`.
- **Huella:** `61a677f499ec834831baa83231084490b63a58b64608ed103e24d711e00dbff5`, 13 líneas.
- **Verificación:** `--expect deny-all`.

Con la denegación total, la app de los iPhone no puede crear ni confirmar identidades: ver el [plan de despliegue](DEPLOYMENT-RULES-PLAN.md) §5.C. Firebase Auth anónimo sigue disponible.

## 8. Evidencia que se pide a LF’AZ

1. *Uso*, antes y después.
2. El estado del índice compuesto (Habilitado) antes de publicar.
3. La salida de los `Get-FileHash` de §3.
4. `Get-QSymClipboardRulesHash`: antes de pegar y después de recargar.
5. Las horas, la local y la UTC, y la entrada nueva del historial de reglas.
6. Cualquier aviso o error del editor.

Igual que en Q1, en el informe `Q2-RESULTS-001-C5.md` constarán solo los valores, sin capturas con datos de la cuenta.

## 9. Fuera de Q2

- Q3, el humo remoto.
- Las protecciones de GitHub (Q3b).
- Etiquetas, builds y TestFlight.
- Cambiar índices, Auth, App Check o el plan de facturación.
- Borrar datos.
- Reinstalar QSym en los iPhone.

## 10. Anexo · Operación desde iPhone

> Añadido tras la autorización de Q2 (LF’AZ opera Firebase desde un iPhone). Sustituye a §3, §4.1, §5.2–5.3 y a los pasos de PowerShell de §7. El resto del procedimiento no cambia.

### 10.1 Principio

En el iPhone no hay PowerShell. La huella se calcula con un **atajo** de la app Atajos. Ni el atajo ni el editor de la consola en Safari se han probado en este escenario, así que **antes de publicar se calibra la cadena completa** con un contenido conocido: las reglas de identidad que ya están desplegadas. Si la calibración no da la huella esperada, **no se publica** (§10.7).

### 10.2 Atajo «QSym SHA-256»

En Atajos → **+** → añadir, en este orden:

1. **Obtener portapapeles**.
2. **Obtener texto de la entrada** (fuerza texto plano aunque Safari copie texto con formato).
3. **Generar hash** → tipo **SHA256**.
4. **Mostrar resultado**.

Se ejecuta desde la hoja de compartir o desde la app Atajos, sin tocar el portapapeles entre la copia y el cálculo. Se comparan **los 8 primeros y los 8 últimos** caracteres con la tabla de §10.3; una captura del resultado del atajo no contiene datos de la cuenta y sirve de evidencia.

### 10.3 Huellas aceptadas

Al copiar, el editor o el portapapeles pueden quitar el último salto de línea. Por eso se acepta la huella del archivo exacto **o** la del archivo sin el salto final, y ninguna otra. Los archivos no tienen tabuladores, espacios finales ni CR, pero sí letras acentuadas en comentarios, que la calibración también cubre.

| Archivo | Exacto | Sin salto final |
| --- | --- | --- |
| Candidata 001-C (194 líneas) | `8a4c51d9…1bbbe31f` | `9e6e4ac5…8284c6d2` |
| Identidad (119 líneas) | `e5bd7ff5…9df7c35d` | `700d4aa1…f20ffb5d` |
| Denegación total (13 líneas) | `61a677f4…e00dbff5` | `8e61ea81…19c32e3a` |

Huellas completas:
- Candidata: `8a4c51d99d6b88eff129d5619a2ea2a18d5b6b2d5caec7a56b72a4501bbbe31f` / `9e6e4ac5faab5bec64d7d408e26a561d2527b79bfec969e8dedaea438284c6d2`
- Identidad: `e5bd7ff55c3d2a28bc0873118b16a32ac5bdd433bda44dc5f4a1e6d79df7c35d` / `700d4aa11ffc4d010bfd270c65b2ef25721bfd698a29d0bca9084091f20ffb5d`
- Denegación total: `61a677f499ec834831baa83231084490b63a58b64608ed103e24d711e00dbff5` / `8e61ea81b0622ae8e8c9088c7c94de76cc8df568fe530d303e2d3c2719c32e3a`

### 10.4 Fuente de los archivos (fijada al commit `971e7e7`)

Se abren en Safari (con la sesión de GitHub iniciada) o en la app de GitHub, y se copian con el botón **«Copy raw file»** del encabezado del archivo, no seleccionando texto. Los enlaces apuntan al commit, así que su contenido no puede cambiar durante la operación.

- Candidata: `https://github.com/lffelinx-web/Qsym/blob/971e7e7f51210aa99b9c13f8f40310be3a4f42a2/firebase/drafts/001-c/firestore.rules`
- **Reversión · identidad:** `https://github.com/lffelinx-web/Qsym/blob/971e7e7f51210aa99b9c13f8f40310be3a4f42a2/firebase/firestore.rules`
- **Reversión · denegación total:** `https://github.com/lffelinx-web/Qsym/blob/971e7e7f51210aa99b9c13f8f40310be3a4f42a2/firebase/firestore.rules.deny-all`

**Archivos de reversión disponibles:** las dos pestañas de reversión quedan abiertas en Safari durante toda la operación, y Claude las tiene verificadas en el PC (§3, huellas iguales a §1, sin cambios entre `d61b99d` y `971e7e7`).

### 10.5 Fase A · Calibración (no publica nada)

1. **Fuente → atajo:** copiar el archivo de **identidad** desde GitHub y ejecutar el atajo. Debe dar `e5bd7ff5…` o `700d4aa1…`.
2. **Consola → atajo:** en *Firestore → Reglas*, con las reglas desplegadas (historial 2026-12-07 23:08 UTC), tocar el editor → mantener pulsado → **Seleccionar todo** → **Copiar** (o ⌘A / ⌘C con teclado físico). Ejecutar el atajo. Debe dar la huella de **identidad**.
   - Esto demuestra que, desde el iPhone, la consola permite leer y copiar el texto completo de las reglas. El editor de la consola puede copiar solo la parte visible; si es así, la huella no coincidirá y la operación se detiene aquí.
3. **Fuente → atajo:** copiar la **candidata** desde GitHub y ejecutar el atajo. Debe dar `8a4c51d9…` o `9e6e4ac5…`.

Si cualquiera de los tres pasos falla: **detener. No se publica.** Ir a §10.7.

### 10.6 Fase B · Publicación y verificación

1. Con la candidata en el portapapeles (A.3), en el editor: **Seleccionar todo** → **Pegar**.
2. **Verificación antes de publicar:** en el editor, **Seleccionar todo** → **Copiar** → atajo. Debe dar la huella de la **candidata**. Comprobar además que el editor llega a la línea 194, que se ven los marcadores 114 y 187 y que no hay errores. Si la huella no coincide, **no publicar**: recargar la página (se descarta lo pegado) y detener.
3. **Publicar.** Anotar hora local y UTC y la entrada nueva del historial.
4. **Verificación después de publicar:** recargar la página, **Seleccionar todo** → **Copiar** → atajo. Debe dar la huella de la **candidata**. El historial debe mostrar exactamente una entrada nueva.
5. Si la huella posterior no coincide: aplicar **Q-R a identidad** con el archivo de §10.4 y la misma verificación (pegar → copiar → atajo → publicar → recargar → atajo = identidad).

### 10.7 Si la integridad no puede garantizarse desde el iPhone

No se publica nada. Alternativas seguras, por orden de preferencia:

1. **Q2 desde el PC con Windows**, con el procedimiento original (§3–§5), ya ensayado con PowerShell 5.1.
2. **Publicar desde el iPhone y verificar desde el PC**, solo si A.1 y A.3 funcionaron y lo que falló fue A.2 (la consola del iPhone no deja copiar el texto completo): pegar y publicar en el iPhone; inmediatamente después, en el PC, recargar *Reglas*, Ctrl+A, Ctrl+C y `Get-QSymClipboardRulesHash` = candidata. Si no coincide, Q-R a identidad desde el PC. Requiere el visto bueno de LF’AZ, porque publica sin la verificación previa B.2.

No se usa la CLI de Firebase ni ninguna credencial administrativa en ninguna de las dos.
