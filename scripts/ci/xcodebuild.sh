#!/usr/bin/env bash
# Uso: scripts/ci/xcodebuild.sh <resolve|build|test> [UDID]
# Compila o prueba QSym en el simulador sin firma de código.
set -euo pipefail

action="${1:?acción requerida: resolve|build|test}"
udid="${2:-}"
out="build/ci"
mkdir -p "$out"

common=(-project QSym.xcodeproj -scheme QSym)

case "$action" in
  resolve)
    xcodebuild -resolvePackageDependencies "${common[@]}" 2>&1 | tee "$out/resolve.log"
    ;;
  build)
    : "${udid:?UDID requerido}"
    rm -rf "$out/Build.xcresult"
    xcodebuild build "${common[@]}" \
      -configuration Debug \
      -destination "platform=iOS Simulator,id=$udid" \
      -derivedDataPath build/DerivedData \
      -resultBundlePath "$out/Build.xcresult" \
      CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
      2>&1 | tee "$out/build.log"
    ;;
  test)
    : "${udid:?UDID requerido}"
    rm -rf "$out/Test.xcresult"
    xcodebuild test "${common[@]}" \
      -configuration Debug \
      -destination "platform=iOS Simulator,id=$udid" \
      -derivedDataPath build/DerivedData \
      -resultBundlePath "$out/Test.xcresult" \
      CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
      2>&1 | tee "$out/test.log"
    ;;
  *)
    echo "Acción desconocida: $action" >&2
    exit 2
    ;;
esac
