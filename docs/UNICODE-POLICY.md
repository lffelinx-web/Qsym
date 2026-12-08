# Política Unicode de QSym Identity

## Nombre de usuario (`Username`)

- **Cliente:** NFKC, recorte de espacios, eliminación de `@` y paso a minúsculas (`en_US_POSIX`). Tras normalizar, solo ASCII.
- **Formato:** `^[a-z][a-z0-9_]{2,19}$`, sin los 20 nombres reservados.
- **Servidor:** el mismo patrón y la misma lista. Una prueba (`RulesConsistencyTests`) compara ambos con el archivo de reglas.
- Al ser solo ASCII, no hay homógrafos posibles (la «а» cirílica se rechaza).

## Nombre visible (`DisplayName`)

| Regla | Cliente | Servidor (`validDisplayName`) |
| --- | --- | --- |
| Normalización | NFC; cualquier secuencia de espacios Unicode (White_Space) → un único U+0020; recorte | — (el servidor no transforma; solo valida) |
| No vacío | ✅ | `size() >= 1` |
| Longitud visual | ≤ 40 grafemas | — (las reglas no pueden medir grafemas) |
| Longitud en bytes | ≤ 160 bytes UTF-8 | `toUtf8().size() <= 160` |
| Espacios | Solo U+0020, nunca al inicio, al final ni repetido | Rechaza el espacio inicial, final o doble, y \t \n \r VT FF NEL NBSP U+1680 U+2000–U+200A U+2028 U+2029 U+202F U+205F U+3000 |
| Controles | Rechaza Cc | Rechaza `\p{Cc}` |
| Controles bidireccionales (propiedad Unicode `Bidi_Control` completa) | Rechaza U+061C, U+200E, U+200F, U+202A–U+202E y U+2066–U+2069 | Igual |
| Emoji y ZWJ | Permitidos | Permitidos |

**Por qué bytes y no `size()`:** la referencia de reglas define `size()` como «número de caracteres» sin precisar la unidad ([rules.String](https://firebase.google.com/docs/reference/rules/rules.String)). `toUtf8().size()` es inequívoco.

**Garantía comprobada:** todo nombre que el cliente acepta, el servidor también lo acepta, y el servidor rechaza todas las clases prohibidas. Lo verifica `IdentityRulesAuditTests.unicodePolicy` en el emulador.

**Asimetría deliberada:** el cliente es más estricto (40 grafemas). Un cliente manipulado podría guardar hasta 160 bytes válidos (por ejemplo, 160 letras «a»). Es aceptable: no hay caracteres peligrosos y el tamaño está acotado. La interfaz debe truncar visualmente los nombres largos.

**Riesgos residuales:** caracteres invisibles que no son controles (U+200B ZWSP, U+2060 WJ, variantes de selector) y mezclas de alfabetos en el nombre visible. Se permiten porque el nombre visible no es un identificador: la identidad única es el `@usuario` (ASCII) y el QSym ID.
