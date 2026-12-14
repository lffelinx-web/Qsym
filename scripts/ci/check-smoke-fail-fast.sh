#!/usr/bin/env bash
# Detención inmediata del humo remoto (docs/PROPOSAL-001-C5-Q3-FAIL-FAST.md), con fallos inyectados:
#   --offline   nivel A: sin red ni emulador (macOS con /bin/bash 3.2, Windows con Git Bash)
#   (sin args)  nivel A + nivel B: barrido de posiciones en el emulador con las reglas de cada modo
# Nunca contacta el proyecto remoto.
set -euo pipefail
FIREBASE_TOOLS_VERSION="${FIREBASE_TOOLS_VERSION:-15.38.1}"
mkdir -p build/ci
# En macOS se fuerza el bash 3.2 del sistema: es el intérprete con el que se ejecutaría Q3 desde un Mac.
B=bash; [[ "$(uname -s)" == Darwin && -x /bin/bash ]] && B=/bin/bash
export QSYM_TEST_BASH="$B"
echo "Intérprete: $("$B" --version | head -1)"

status=0
RESULT_RE='^Resultado: [0-9]+ correctas, [0-9]+ fallidas$'
summary() { # registro → exige un resumen final con 0 fallidas y ningún ❌
  local last
  last=$(grep -E "$RESULT_RE" "$1" | tail -1 || true)
  if [[ "$last" == *" correctas, 0 fallidas" ]] && ! grep -q '^❌' "$1"; then
    echo "✅ $(basename "$1"): ${last#Resultado: } · $(grep -E 'Duración|posiciones:' "$1" | sed 's/^ *//' | tr '\n' ' ')"
  else
    echo "::error::$(basename "$1") tiene casos fallidos o no terminó."; status=1
  fi
}

SECONDS=0
"$B" scripts/remote/testing/test-smoke-fail-fast.sh --offline 2>&1 | tee build/ci/smoke-fail-fast-offline.log || true
summary build/ci/smoke-fail-fast-offline.log
echo "Nivel A: ${SECONDS} s"

if [[ "${1:-}" != --offline ]]; then
  for step in "firebase.c0-draft.json messaging" "firebase.json identity" "firebase.deny-all.json deny-all"; do
    read -r config expect <<<"$step"
    SECONDS=0
    echo "::group::Nivel B · emulador con $config (${expect})"
    npx --yes "firebase-tools@${FIREBASE_TOOLS_VERSION}" emulators:exec --config "$config" \
      --only auth,firestore --project demo-qsym \
      "$B scripts/remote/testing/test-smoke-fail-fast.sh --emulator $expect" >"build/ci/smoke-fail-fast-$expect.log" 2>&1 || true
    grep -E '^(==|✅|❌|   |Intérprete|Script|Resultado)' "build/ci/smoke-fail-fast-$expect.log" || true
    echo "::endgroup::"
    summary "build/ci/smoke-fail-fast-$expect.log"
    echo "Nivel B ${expect}: ${SECONDS} s"
  done
  mv -f firestore-debug.log build/ci/smoke-fail-fast-firestore-debug.log 2>/dev/null || true
fi
[[ $status -eq 0 ]] && echo "Detención inmediata del humo demostrada." || echo "::error::Falló la batería de detención inmediata."
exit $status
