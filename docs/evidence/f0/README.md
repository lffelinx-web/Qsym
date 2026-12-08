# Evidencia técnica sanitizada: firma de F0 (v1 y v4)

Copia de los informes de los recursos que se proponen borrar ([PRIVACY-INCIDENT-001](../../PRIVACY-INCIDENT-001.md)).
El nombre del titular se sustituyó por «[titular oculto]»; los correos, por «[correo oculto]», y las
secuencias hexadecimales largas, por «0x[oculto]». La comprobación final no encontró ninguna forma del
nombre (NFC, NFD, sin tildes ni palabras sueltas de 4 letras o más).

| Prefijo | Origen |
|---|---|
| `v1-art-*` | artefacto `16018587250` de la ejecución [47722991435](https://github.com/lffelinx-web/Qsym/actions/runs/47722991435) (build 1, `identity-preview/v1`, `7fa68ad`) |
| `v1-log-run.log` | registro del trabajo de esa ejecución |
| `v4-art-*` | artefacto `16029785835` de la ejecución [47746088822](https://github.com/lffelinx-web/Qsym/actions/runs/47746088822) (diagnóstico NFC/NFD, `identity-preview/v4`, `5395312`) |

Lo esencial para la causa del ITMS-90035 (informe F0 §12):

- `v4-art-verification.txt`, `v4-art-control-signatures.txt` y `v4-art-xcode263-signatures.txt`:
  - comparación por binario del CN del certificado (NFC) con el del requisito designado (NFD);
  - discrepancia en los 6 binarios de cada IPA.
- `v4-art-control-validation.log` y `v4-art-xcode263-validation.log`: rechazo de Apple (ITMS-90035) en las mismas 6 rutas.

| Archivo | Sustituciones | SHA-256 del original |
|---|---|---|
| `v1-art-export.log` | 0 | `fb82e5effa64f5da90d13983e343aa096eeb5b5acfdbef7a3c53b6bb5b8c8b80` |
| `v1-art-manifest.json` | 0 | `cdde28d2d75a9e8eaacef0eabc86f12e873ef49a2e8f6b2bf367a2dd8daa3fff` |
| `v1-art-toolchain.txt` | 0 | `c6f673b1398d74b8462eec6702e36517e6feaf9f898087c93f6f0fd6ac52aae3` |
| `v1-art-verification.txt` | 1 | `99ae28a2cfdf8a4c1e957acb5ef6d08f79d90e094e26bc342db72b20d4fb1644` |
| `v1-log-run.log` | 1 | `ebe2b95335bbac11d3fb988d9d4dd7db6e23f4190423462ba39967722c4ee41e` |
| `v4-art-archive-signatures-candidate.txt` | 0 | `b6f80fee530156d604488612a3a485d184c0e5afd3952664e055d940f16f7e7e` |
| `v4-art-archive-signatures-control.txt` | 0 | `beeeb72a379a7c586163d39359ca6b7d657debcd2aa8ce1f4ce3e7e785c0b1d5` |
| `v4-art-archive-signatures-xcode263.txt` | 0 | `40f8425b09d9e92781ccc62da64b7bab35974db0134eb4c3e1c67c8c844c514e` |
| `v4-art-control-result.txt` | 0 | `1352d0b82dbc8a2092441d4ca686e55f16a8a5eb26c0f438d0beeff43519bed6` |
| `v4-art-control-signatures.txt` | 0 | `e3464338309be4f742549d02b6b730d634ba455ea3eea0259107aec80c8424d3` |
| `v4-art-control-validation.log` | 0 | `8f27289215b751538fad6de82afbe5558d1bbdd1f9c84077920e14ce4a4f3c26` |
| `v4-art-export-candidate.log` | 0 | `6c0d256de3da5e8c332314a867f0be6cedbaf7f65e3af52da27f15309fda49aa` |
| `v4-art-export-control.log` | 0 | `74ad1e7e7c5956d1089c31a976a385abb8201db8bf1efb984e349e7ff13221a9` |
| `v4-art-export-xcode263.log` | 0 | `ba3fc6f0d2a2f5ec05cae88067c2270b5778c499936723c1a476a79aa4923a3e` |
| `v4-art-toolchain-xcode263.txt` | 0 | `bb7fc9a8f5e063e81975b33054b3a526c91bcccff263ad11d5bd8bcdbe8f0973` |
| `v4-art-toolchain.txt` | 0 | `c6f673b1398d74b8462eec6702e36517e6feaf9f898087c93f6f0fd6ac52aae3` |
| `v4-art-verification.txt` | 0 | `9399aada0d3780c261e7423dccdc0710b26934c6b2a7125e2ba0a82f175b0897` |
| `v4-art-xcode-installed.txt` | 0 | `5ce76da02e2305b85157eb12443c725e2fba56af7e2f4d3605c418edc5f97539` |
| `v4-art-xcode263-result.txt` | 0 | `eac4552dfea7f12bf6a81f33c6c7dab6cb52ad3d3641f0849a793fdc5bac874f` |
| `v4-art-xcode263-signatures.txt` | 0 | `c0646b2811b959ed150fb7714512f4dc7c8c40a7cca569f8cafcc5a26ca2090f` |
| `v4-art-xcode263-validation.log` | 0 | `743fea18987163e490537daaf3d21a49dcee785d4c7ce9b3362e099b11a16328` |

No se incluyen los registros detallados de Xcode (`distribution-logs-*`) ni los de compilación (`archive*.log`).
