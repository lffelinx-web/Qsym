#!/bin/bash
# CM-006 · Ejecuta UNA vez el experimento I-20 (scripts/ci/i20/run-experiment.sh) en Codemagic.
# Uso: cm006-run.sh <UDID>. Compatible con Bash 3.2 (macOS).
#
# No cambia el experimento: ni brazos, ni plazos, ni verificación. Solo sustituye lo que en GitHub hacía el workflow:
#   · límite externo (CM006_BUDGET_SECONDS), menor que max_build_duration, para conservar lo ya medido;
#   · revisión de privacidad independiente. Codemagic publica build/ci/cm006/, donde el contenido de «upload»
#     solo se copia después de superar privacy-scan.sh; si no la supera, no se publica nada del experimento.
# Salida: la de run-experiment.sh (0 completo y válido, 1 incompleto o no válido) ·
#         20 nada publicable o revisión no superada · 30 detenido por el límite · 31 las pruebas no arrancan ·
#         40 ya se había ejecutado
set -uo pipefail
udid="${1:?UDID requerido}"
budget="${CM006_BUDGET_SECONDS:?}"
out=build/ci/cm006; result="$out/resultado.txt"
mkdir -p "$out"
if [[ -e "$result" || -e build/ci/i20 ]]; then echo "ERROR: I-20 ya se ejecutó en esta máquina; no se admiten repeticiones"; exit 40; fi
echo "estado=iniciado" > "$result"

set -m   # grupo de procesos propio, para poder detener el árbol completo
scripts/ci/i20/run-experiment.sh "$udid" < /dev/null &
pid=$!
set +m
SECONDS=0; stopped=0; broken=0
while kill -0 "$pid" 2>/dev/null; do
  if [[ $SECONDS -ge $budget ]]; then
    stopped=1
    echo "DETENIDO: se agotó el límite externo de ${budget} s"
    kill -TERM -- "-$pid" 2>/dev/null
    for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$pid" 2>/dev/null || break; sleep 2; done
    kill -KILL -- "-$pid" 2>/dev/null
    break
  fi
  # Parada temprana: si el proceso de pruebas muere al arrancar ya en la calibración, nada de lo que sigue puede
  # medir (primera ejecución: 22 minutos gastados así). Solo mira registros ya revisados por privacy-scan.
  if grep -qs 'encountered an error (Early unexpected exit' build/ci/i20/*/upload/width-*/xcodebuild.log; then
    broken=1
    echo "DETENIDO: el proceso de pruebas muere antes de ejecutar ninguna prueba"
    kill -TERM -- "-$pid" 2>/dev/null; sleep 5; kill -KILL -- "-$pid" 2>/dev/null
    break
  fi
  sleep 2
done
wait "$pid" 2>/dev/null; rc=$?
elapsed=$SECONDS

published=no
upload=""
for d in build/ci/i20/*/upload; do [[ -d "$d" ]] && upload="$d"; done
if [[ -z "$upload" ]]; then
  echo "ERROR: el experimento no dejó nada publicable"
elif scripts/ci/i20/privacy-scan.sh "$upload"; then
  if cp -R "$upload" "$out/i20"; then published=si; fi
else
  echo "ERROR: revisión de privacidad no superada: no se publica nada del experimento"
fi

final=$rc
if [[ $stopped -eq 1 ]]; then final=30
elif [[ $broken -eq 1 ]]; then final=31
elif [[ $published != si ]]; then final=20; fi
{
  echo "commit=$(git rev-parse HEAD)"
  echo "experimento_rc=${rc}"
  echo "duracion_s=${elapsed}"
  echo "detenido=$([[ $stopped -eq 1 ]] && echo si || echo no)"
  echo "pruebas_arrancan=$([[ $broken -eq 1 ]] && echo no || echo si)"
  echo "publicado=${published}"
  if [[ $final -eq 0 ]]; then echo "estado=COMPLETO Y VALIDO"; else echo "estado=NO VALIDO (codigo ${final})"; fi
} > "$result"
cat "$result"
exit "$final"
