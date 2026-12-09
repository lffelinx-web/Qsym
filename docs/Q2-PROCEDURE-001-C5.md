# Q2 · Procedimiento — publicación de las reglas 001-C (C5 de 001-C)

> **Estado:** preparado. **No ejecutado.** Requiere la autorización expresa de LF’AZ para Q2.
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
