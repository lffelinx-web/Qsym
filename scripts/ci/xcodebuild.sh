#!/usr/bin/env bash
# Uso: scripts/ci/xcodebuild.sh <resolve|build|test> [UDID]
# build: compila QSym para el simulador SIN firma (QSYM_CONFIGURATION=Release: configuración distribuida).
# test: firma ad hoc («-», sin certificado) solo para la app anfitriona de integración,
#       que necesita el llavero del simulador (Firebase Auth). Nunca usa certificados.
#
# Las dependencias se resuelven SOLO desde el Package.resolved versionado.
# Para actualizarlo de forma deliberada: QSYM_ALLOW_PACKAGE_UPDATE=1.
set -euo pipefail

action="${1:?acción requerida: resolve|build|test}"
udid="${2:-}"
out="build/ci"
resolved="QSym.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
mkdir -p "$out"

common=(-project QSym.xcodeproj -scheme QSym -derivedDataPath build/DerivedData)
if [[ "${QSYM_ALLOW_PACKAGE_UPDATE:-0}" == "1" ]]; then
  echo "::warning::Modo actualización: se permite regenerar Package.resolved."
  resolve_flags=()
  build_flags=()
else
  if [[ ! -f "$resolved" ]]; then
    echo "::error::Falta $resolved. Ejecuta el workflow con allow_package_update=true y versiona el resultado."
    exit 1
  fi
  resolve_flags=(-onlyUsePackageVersionsFromResolvedFile)
  build_flags=(-disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile)
fi

case "$action" in
  resolve)
    xcodebuild -resolvePackageDependencies "${common[@]}" ${resolve_flags[@]+"${resolve_flags[@]}"} 2>&1 | tee "$out/resolve.log"
    cp "$resolved" "$out/Package.resolved"
    ;;
  build|test)
    : "${udid:?UDID requerido}"
    config="${QSYM_CONFIGURATION:-Debug}"; suffix=""; [[ "$config" == Debug ]] || suffix="-$config"
    bundle="$out/$( [[ $action == build ]] && echo Build || echo Test )$suffix.xcresult"
    rm -rf "$bundle"
    signing=()
    if [[ $action == build ]]; then
      signing=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO)
    fi
    xcodebuild "$action" "${common[@]}" ${build_flags[@]+"${build_flags[@]}"} \
      -configuration "$config" \
      -destination "platform=iOS Simulator,id=$udid" \
      -resultBundlePath "$bundle" \
      ${signing[@]+"${signing[@]}"} \
      2>&1 | tee "$out/$action$suffix.log"
    ;;
  *)
    echo "Acción desconocida: $action" >&2
    exit 2
    ;;
esac
