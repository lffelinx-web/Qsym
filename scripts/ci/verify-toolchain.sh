#!/usr/bin/env bash
# Verifica que el toolchain cumple los mínimos de QSym: Xcode 26+ y Swift 6.2+.
set -euo pipefail

MIN_XCODE_MAJOR=26
MIN_SWIFT="6.2"

echo "::group::Toolchain"
xcode-select -p
xcodebuild -version
swift --version
echo "::endgroup::"

xcode_version=$(xcodebuild -version | awk '/^Xcode/ {print $2}')
swift_version=$(swift --version 2>&1 | sed -nE 's/.*Swift version ([0-9]+\.[0-9]+(\.[0-9]+)?).*/\1/p' | head -1)

if [[ -z "$xcode_version" || -z "$swift_version" ]]; then
  echo "::error::No se pudo determinar la versión de Xcode o Swift."
  exit 1
fi

if (( ${xcode_version%%.*} < MIN_XCODE_MAJOR )); then
  echo "::error::Se requiere Xcode ${MIN_XCODE_MAJOR}+; encontrado ${xcode_version}."
  exit 1
fi

lowest=$(printf '%s\n%s\n' "$MIN_SWIFT" "$swift_version" | sort -V | head -1)
if [[ "$lowest" != "$MIN_SWIFT" ]]; then
  echo "::error::Se requiere Swift ${MIN_SWIFT}+; encontrado ${swift_version}."
  exit 1
fi

echo "Xcode ${xcode_version} · Swift ${swift_version} — toolchain compatible."
if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
  {
    echo "### Toolchain"
    echo "| Herramienta | Versión |"
    echo "| --- | --- |"
    echo "| Xcode | ${xcode_version} |"
    echo "| Swift | ${swift_version} |"
  } >> "$GITHUB_STEP_SUMMARY"
fi
