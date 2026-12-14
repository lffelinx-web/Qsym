#!/usr/bin/env bash
# Diagnóstico de la causa del ITMS-90035 en la CI pública, SIN secretos ni certificados:
#  1. Archivo Release de dispositivo SIN firmar (método de la build 2): firma de cada binario.
#  2. Archivo con firma AD HOC (método candidato): cada binario debe quedar firmado por Xcode
#     (ad hoc), sin conservar firmas de proveedores.
#  3. La verificación de distribución (inspect-signatures.sh distribution) debe FALLAR con
#     binarios que no están firmados para distribución: demuestra que bloquea el workflow.
set -euo pipefail
out=build/ci/device-archive; mkdir -p "$out"
strict=(-disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile)
dd=build/DeviceArchiveDerivedData
arch() { # nombre, ajustes…
  local name="$1"; shift
  xcodebuild archive -project QSym.xcodeproj -scheme QSym -configuration Release \
    -destination "generic/platform=iOS" -archivePath "$out/$name.xcarchive" -derivedDataPath "$dd" \
    "${strict[@]}" "$@" >"$out/archive-$name.log" 2>&1 || { tail -40 "$out/archive-$name.log"; echo "::error::Archivo «${name}» fallido"; exit 1; }
}
arch unsigned CODE_SIGN_STYLE=Automatic CODE_SIGNING_ALLOWED=NO
arch adhoc CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- AD_HOC_CODE_SIGNING_ALLOWED=YES \
  CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=YES PROVISIONING_PROFILE_SPECIFIER=

U="$out/unsigned.xcarchive/Products/Applications/QSym.app"
A="$out/adhoc.xcarchive/Products/Applications/QSym.app"
echo "== 1. Archivo sin firmar (método de la build 2)"
scripts/dist/inspect-signatures.sh "$U" report | scripts/dist/redact.sh | tee "$out/unsigned-signatures.txt"
echo "== Firma de los XCFrameworks del proveedor (origen de los frameworks embebidos; solo informativo)"
set +e   # codesign devuelve error con código sin firmar: esta sección nunca debe abortar
for x in $(find "$dd/SourcePackages/artifacts" -maxdepth 4 -name '*.xcframework' 2>/dev/null | sort); do
  slice=$(find "$x" -maxdepth 2 -type d -name 'ios-arm64' | head -1)
  fw=$(find "${slice:-$x}" -maxdepth 1 -name '*.framework' | head -1)
  [[ -n "$fw" ]] || continue
  team=$(codesign -dv "$fw" 2>&1 | sed -n 's/^TeamIdentifier=//p')
  xsig=$(codesign -dv "$x" 2>&1 | sed -n 's/^TeamIdentifier=//p')
  echo "   $(basename "$x"): XCFramework firmado por equipo ${xsig:-ninguno} · slice ios-arm64 firmado por ${team:-ninguno}"
done | tee "$out/vendor-signatures.txt"
set -e

echo "== 2. Archivo con firma ad hoc (método candidato): exigido"
set +e
scripts/dist/inspect-signatures.sh "$A" adhoc | scripts/dist/redact.sh | tee "$out/adhoc-signatures.txt"
adhoc_rc=${PIPESTATUS[0]}
set -e
[[ $adhoc_rc -eq 0 ]] || { echo "::error::El archivo ad hoc no tiene todos los binarios firmados ad hoc"; exit 1; }

echo "== 3. La verificación de distribución bloquea binarios no firmados para distribución"
for app in "$U" "$A"; do
  if scripts/dist/inspect-signatures.sh "$app" distribution DQ8GKWMTSV >"$out/negative-$(basename "$(dirname "$(dirname "$(dirname "$app")")")").txt" 2>&1; then
    echo "::error::inspect-signatures.sh aceptó binarios no firmados para distribución ($app)"; exit 1
  fi
done
echo "✅ inspect-signatures.sh (distribution) rechaza el archivo sin firmar y el ad hoc: un fallo detiene el workflow"
