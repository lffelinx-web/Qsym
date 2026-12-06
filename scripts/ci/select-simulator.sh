#!/usr/bin/env bash
# Imprime el UDID de un iPhone disponible con el runtime iOS 26 más reciente.
set -euo pipefail

udid=$(xcrun simctl list devices available --json | jq -r '
  .devices
  | to_entries
  | map(select(.key | test("SimRuntime\\.iOS-26")))
  | sort_by(.key | capture("iOS-(?<v>[0-9-]+)").v | split("-") | map(tonumber))
  | reverse
  | map(.value[] | select(.name | startswith("iPhone")))
  | first
  | .udid // empty')

if [[ -z "$udid" ]]; then
  echo "::error::No hay simuladores iPhone con iOS 26 disponibles." >&2
  xcrun simctl list devices available >&2
  exit 1
fi

xcrun simctl list devices available | grep "$udid" >&2
echo "$udid"
