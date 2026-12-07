# Incidente de privacidad 001: nombre del titular en registros públicos de la distribución F0

**Estado: CERRADO (2026-12-07).** Contenido en origen (`0c1f242`). Los tres recursos se borraron con la autorización definitiva de LF’AZ y el borrado está verificado (§5).
**Repositorio:** `lffelinx-web/Qsym` (público). **Dato expuesto:** nombre personal del titular del
certificado Apple Distribution (el mismo que figura en el certificado). Ningún secreto, clave, token ni
correo electrónico se ha expuesto.

## 1. Inventario exacto (barrido del 2026-12-07)

Se descargaron, a una carpeta privada local, **todos** los recursos de las 7 ejecuciones de
`distribute.yml` que existen: los 4 artefactos de informe y los registros de las 5 ejecuciones con
registros. Luego se contaron las apariciones del nombre (forma exacta NFC y NFD, sin tildes y cada
palabra de 4 letras o más) sin imprimirlo. La carpeta se borró después.

| # | Recurso | Ejecución (etiqueta, commit) | Contenido con el nombre | Apariciones |
|---|---|---|---|---|
| 1 | **Artefacto `16029785835`** `qsym-identity-preview-report-47746088822` (522 139 B, caduca 2027-01-06) | [47746088822](https://github.com/lffelinx-web/Qsym/actions/runs/47746088822) (v4, `5395312`) | `distribution-logs-{candidate,control,xcode263}/IDEDistribution.verbose.log`, `IDEDistributionPipeline.log`, `IDEDistributionProvisioning.log` (registros detallados de Xcode: nombre como `teamName` y en identidades) | 7 archivos, 60+ |
| 2 | **Artefacto `16018587250`** `qsym-identity-preview-report-47722991435` (108 952 B, caduca 2027-01-06) | [47722991435](https://github.com/lffelinx-web/Qsym/actions/runs/47722991435) (v1, `7fa68ad`) | `verification.txt` (una línea de autoridad del certificado, anterior a `redact.sh`) | 1 archivo, 1 |
| 3 | **Registros de la ejecución `47722991435`** | la misma (v1) | `0_QSym 0.1.0 — Identity Preview.txt`: la misma línea de `verification.txt`, impresa por `tee` | 1 archivo, 1 |

**Sin el nombre** (comprobado): artefactos `16021521084` (v2) y `16025657449` (v3), y registros de
`47719948093`, `47728192652`, `47739823143` y `47746088822`. El registro de v4 está limpio porque
los registros detallados de Xcode solo se subían como artefacto.

## 2. Causa y corrección

- **v1:** se imprimía la autoridad del certificado antes de que existiera `scripts/dist/redact.sh`.
  Corregido desde v2: todo informe y registro pasa por `redact.sh`.
- **v4:** añadí al informe los registros detallados de Xcode (`.xcdistributionlogs`). Contienen el
  nombre en formas que el filtro por patrón no cubría (p. ej., `teamName`).
- **`0c1f242`:**
  - esos registros no se publican nunca;
  - el nombre se lee del certificado y se guarda en un archivo privado del trabajo (`$QSYM_PRIVATE_NAMES`);
  - se sustituye literalmente, en NFC y NFD, en todo el informe;
  - un archivo que aún lo contenga se elimina.
- **Firma local (v5):** `signing.sh` registra el nombre **antes** de compilar, así que también cubre los registros de exportación.

## 3. Evidencia técnica conservada (sanitizada)

[`docs/evidence/f0/`](evidence/f0/README.md) contiene 21 archivos copiados de los recursos 1–3. El
nombre se sustituyó por «[titular oculto]» (2 sustituciones); los correos y las secuencias
hexadecimales largas, ocultos. Se comprobó que no queda ninguna forma del nombre.

- **Incluido:** verificaciones por binario, comparación NFC/NFD, firmas del archivo, registros de exportación, validaciones de Apple (ITMS-90035), resultados, Xcode instalados y el registro de v1.
- **Excluido:**
  - los registros detallados de Xcode, por los mismos motivos de privacidad que la corrección;
  - los registros de compilación (`archive*.log`, ~2 MB cada uno), sin valor para la firma.

El índice conserva la huella SHA-256 de cada archivo original.

## 4. Borrado autorizado y ejecutado

LF’AZ lo autorizó el 2026-12-07, exclusivamente para estos tres recursos. El borrado es **irreversible**; la evidencia
técnica queda en el §3. Órdenes ejecutadas (PowerShell o Git Bash, con `gh` autenticado como administrador):

```
gh api -X DELETE repos/lffelinx-web/Qsym/actions/artifacts/16029785835
gh api -X DELETE repos/lffelinx-web/Qsym/actions/artifacts/16018587250
gh api -X DELETE repos/lffelinx-web/Qsym/actions/runs/47722991435/logs
```

Comprobación posterior: las dos primeras rutas deben responder 404 con `gh api repos/lffelinx-web/Qsym/actions/artifacts/<id>`,
y `gh api repos/lffelinx-web/Qsym/actions/runs/47722991435/logs` debe fallar (registros eliminados).
La ejecución en sí, su resumen y sus anotaciones se conservan; no contienen el nombre.

**Alternativa no recomendada:** borrar la ejecución completa (`gh api -X DELETE …/actions/runs/47722991435`).
Eliminaría también la traza de auditoría de la aprobación del entorno. No se usó.

## 5. Cierre (2026-12-07)

1. **Antes del borrado:** se comprobó que la evidencia sanitizada (`docs/evidence/f0/`, 22 archivos
   con el índice) está en la rama remota `sprint/001-b-identity` y en la etiqueta `identity-preview/v5`.
2. **Borrado** (hacia las 14:44 UTC, `gh` como administrador): artefactos `16029785835` y
   `16018587250`, y registros de la ejecución `47722991435`. No se tocó ningún otro recurso.
3. **Verificación posterior:**

| Comprobación | Resultado |
|---|---|
| `GET …/actions/artifacts/16029785835` | 404 |
| `GET …/actions/artifacts/16018587250` | 404 |
| `GET …/actions/runs/47722991435/logs` | 404 |
| `GET …/actions/jobs/146314712398/logs` (único trabajo de esa ejecución) | 404 |
| Artefactos restantes de las ejecuciones `47722991435` y `47746088822` | 0 y 0 |

Las ejecuciones `47722991435` y `47746088822` se conservan: resumen, anotaciones y aprobación del
entorno, sin el nombre. Las correcciones de §2 siguen activas para las compilaciones siguientes.
