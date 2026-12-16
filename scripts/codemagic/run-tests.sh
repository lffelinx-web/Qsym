#!/bin/bash
# CM-004 · Ejecuta UNA vez scripts/ci/test-with-emulators.sh y verifica el resultado. Compatible con Bash 3.2.
# Uso: run-tests.sh <UDID>
# El presupuesto (CM004_TEST_BUDGET_SECONDS) es externo a las pruebas: no cambia sus tiempos de espera, solo
# detiene una ejecución atascada a tiempo de conservar la evidencia. Detenerla nunca es un resultado favorable.
# El resultado original (Test.xcresult) se empaqueta, se extrae y se compara ANTES de emitir el veredicto.
# Salida: 0 conforme · 10 no conforme · 20 sin evidencia o sin conservar · 30 detenida por presupuesto · 40 incoherencia
set -uo pipefail
udid="${1:?UDID requerido}"
budget="${CM004_TEST_BUDGET_SECONDS:?}"
here=$(cd "$(dirname "$0")" && pwd)
out=build/ci; result="$out/cm004-resultado.txt"
resolved=QSym.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
mkdir -p "$out"
if [[ -e "$result" || -e "$out/Test.xcresult" ]]; then echo "ERROR: ya hubo una ejecución; no se admiten repeticiones"; exit 40; fi
echo "estado=iniciada" > "$result"

set -m   # grupo de procesos propio, para poder detener el árbol completo
scripts/ci/test-with-emulators.sh "$udid" < /dev/null &
pid=$!
set +m
SECONDS=0; stopped=0
while kill -0 "$pid" 2>/dev/null; do
  if [[ $SECONDS -ge $budget ]]; then
    stopped=1
    echo "DETENIDA: se agotó el presupuesto de ${budget} s"
    kill -TERM -- "-$pid" 2>/dev/null
    for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$pid" 2>/dev/null || break; sleep 2; done
    kill -KILL -- "-$pid" 2>/dev/null
    break
  fi
  sleep 2
done
wait "$pid" 2>/dev/null; tests_rc=$?
elapsed=$SECONDS

QSYM_REQUIRE_NO_SKIPS=1 scripts/ci/summarize-tests.sh; summary_rc=$?
lock=0; git diff --exit-code HEAD -- "$resolved" >/dev/null || lock=1

# Conservación verificable: el paquete debe existir, poder extraerse y ser idéntico al original.
kept=no; kept_sha=ausente; archive="$out/Test.xcresult.tar.gz"
if [[ -d "$out/Test.xcresult" && -n "$(find "$out/Test.xcresult" -type f 2>/dev/null | head -1)" ]]; then
  check_dir=$(mktemp -d "${TMPDIR:-/tmp}/cm004-xcresult.XXXXXX")
  if COPYFILE_DISABLE=1 tar -czf "$archive" -C "$out" Test.xcresult && [[ -s "$archive" ]] \
     && tar -xzf "$archive" -C "$check_dir" && diff -r "$out/Test.xcresult" "$check_dir/Test.xcresult" >/dev/null; then
    kept=si; kept_sha=$(shasum -a 256 "$archive" | cut -d" " -f1)
    [[ "$kept_sha" =~ ^[0-9a-f]{64}$ ]] || { kept=no; kept_sha=ausente; }
  fi
  rm -rf "$check_dir"
fi
[[ $kept == si ]] || echo "ERROR: Test.xcresult no se ha conservado de forma verificable"

"$here/verify-308.sh" "$out" > "$out/cm004-verificacion.txt" 2>&1; verify_rc=$?
cat "$out/cm004-verificacion.txt"

final=$verify_rc
if [[ $stopped -eq 1 ]]; then final=30
elif [[ $verify_rc -eq 0 && ( $tests_rc -ne 0 || $summary_rc -ne 0 || $lock -ne 0 ) ]]; then final=40   # conforme, pero algo falló
elif [[ $verify_rc -eq 0 && $kept != si ]]; then final=20
fi
{
  echo "pruebas_rc=${tests_rc}"
  echo "resumen_rc=${summary_rc}"
  echo "verificacion_rc=${verify_rc}"
  echo "package_resolved_intacto=$([[ $lock -eq 0 ]] && echo si || echo no)"
  echo "xcresult_conservado=${kept}"
  echo "xcresult_sha256=${kept_sha}"
  echo "duracion_s=${elapsed}"
  echo "detenida=$([[ $stopped -eq 1 ]] && echo si || echo no)"
  if [[ $final -eq 0 ]]; then echo "estado=CONFORME 308/308"; else echo "estado=NO FAVORABLE (codigo ${final})"; fi
} > "$result"
cat "$result"
exit $final
