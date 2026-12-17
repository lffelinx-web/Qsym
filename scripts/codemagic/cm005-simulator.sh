#!/bin/bash
# CM-005 · Elige el simulador con el script de la CI y guarda su UDID para el paso siguiente. Compatible con Bash 3.2.
# Uso: cm005-simulator.sh compilar|experimento      (el experimento exige iPhone 17 Pro con iOS 26.5)
set -uo pipefail
mode="${1:?modo}"; udid=$(scripts/ci/select-simulator.sh) || exit 1
[[ "$udid" =~ ^[0-9A-F-]{36}$ ]] || { echo "ERROR: UDID no válido"; exit 1; }
found=$(xcrun simctl list devices available --json | jq -r --arg id "$udid" '
  .devices | to_entries[] | .key as $r | .value[] | select(.udid == $id) | "\($r)|\(.name)"')
echo "simulador=${found}"
[[ "$mode" == compilar || "$found" == "com.apple.CoreSimulator.SimRuntime.iOS-26-5|iPhone 17 Pro" ]] || { echo "ERROR: se esperaba iPhone 17 Pro con iOS 26.5"; exit 1; }
echo "CM005_UDID=${udid}" >> "${CM_ENV:?}"
