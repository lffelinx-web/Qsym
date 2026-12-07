# F1 · P3: distribución interna de QSym 0.1.0 (4) · variante `identity`

> **Resultado: SUBIDA CORRECTA a TestFlight (interno).** Autorizada por LF’AZ; entorno `testflight`
> aprobado manualmente. Sin cambios en el procedimiento de referencia
> ([INTERNAL-DISTRIBUTION-PLAN.md](INTERNAL-DISTRIBUTION-PLAN.md) §0).

| Campo | Valor |
| --- | --- |
| Ejecución | [47942962762](https://github.com/lffelinx-web/Qsym/actions/runs/47942962762), 2026-12-07 de 23:22:46 a 23:40:38 UTC |
| Código | `identity-preview/v7` (`daf2413`) |
| Versión | 0.1.0 (4), variante `identity` (`QSymDiagnostics = NO`) |
| Firma | local, Apple Distribution `KU44C648PA` (SHA-1 `96AA164FC8A54412CF627C61D7820130ED72D0F7`, vence 2027-10-31) |
| Perfil | «QSym App Store CI KU44C648PA 20261207», **reutilizado**, UUID `73c283f3-37a0-44a1-9f08-4d8fe9c58e4b` |
| IPA validado y subido | SHA-256 `318d65ed0d59f06f4c36bb034d25ee68c1879e83b9e73f411793586379d5f960` |
| Subida | `UPLOAD SUCCEEDED with no errors`, Delivery UUID `10f6ee4c-ed4e-438a-b4b1-d562e9732b7a` |
| Aviso de Apple | 90725: SDK de iOS 26.5; desde abril de 2027 se exige el SDK de iOS 27 (Xcode 27) |

## Verificaciones (todas ✅)

| Ámbito | Detalle |
| --- | --- |
| Identidad del `.p12` | Apple Distribution del equipo; emitida por WWDR; extensión de distribución; vigente; la clave privada corresponde al certificado |
| App Store Connect | certificado registrado en el equipo; `com.lfaz.qsym` (`6F94XKAV4C`) |
| Perfil | UUID igual al de App Store Connect; del equipo; `application-identifier` exacto; App Store sin dispositivos; sin `get-task-allow`; vigente; incluye el certificado |
| Llavero temporal | cadena de confianza válida; exactamente una identidad |
| Info.plist | `com.lfaz.qsym`; 0.1.0 (4); iOS 26.0; backend `remote`, no modificable; Firebase `lfaz-qsym-dev`; **`QSymDiagnostics = NO`**; icono V2 |
| Cada binario (6) | firma, cadena, CN del certificado y del requisito designado en NFC (0 de 6 con discrepancia); «6 binarios conformes (distribution)» |
| Entitlements | equipo y `application-identifier` coinciden; grupos de llavero permitidos; todos dentro del perfil |
| Perfil incrustado | el preparado, `73c283f3…` |
| Apple | `altool --validate-app` correcto; se subió el **mismo IPA** (SHA-256 comprobado contra el manifiesto) en la misma ejecución |

## Privacidad, limpieza y estado

- **Sanitización con el nombre real:** el nombre real del certificado se aplicó en el entorno protegido (NFC y NFD) a los 9 archivos del informe y al registro de subida. Ningún archivo tuvo que retirarse, y el registro público no contiene ninguna identidad de firma.
- **Limpieza del runner:** se retiraron el llavero temporal, el perfil instalado, el `.p12`, el nombre privado, el plist y el IPA.
- **`APPLE_UPLOAD_ENABLED`:** se activó justo antes de lanzar la ejecución y volvió a `false` a las 23:41:41 UTC.
- **Sin cambios:** reglas de identidad (23:08 UTC), plan Spark, PR #2 en borrador y datos de prueba de P2.

## Pendiente de comprobar en App Store Connect

- Procesamiento de la build 4.
- Su disponibilidad para el grupo interno.

Cuando TestFlight la ofrezca, LF’AZ la instala en los dos iPhone y sigue el protocolo
[P4-PHYSICAL-PROTOCOL-F1.md](P4-PHYSICAL-PROTOCOL-F1.md).
