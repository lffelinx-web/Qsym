#!/bin/bash
# CM-005 · Clasifica el experimento A/B/C a partir de las líneas «CM005|…» del registro. Compatible con Bash 3.2.
# Uso: cm005-classify.sh <registro> <repeticiones>
#
#   A  la primera escucha sigue activa                   control positivo: debe entregar los 3 mensajes
#   B  su retirada se solicita, pero queda retenida      control positivo: debe entregar los 3 mensajes
#   C  su retirada se entregó al SDK (proceso inferido)  control negativo: no debe entregar nada
#
# Entregar = recibir al menos un lote CON mensajes. Un lote vacío no entrega nada y nunca cuenta como entrega.
# Las líneas deben cumplir el esquema completo: mismos campos, una vez cada uno y en el mismo orden.
#
# Salida: 0  COMPATIBLE  A y B entregan siempre los 3 esperados; C, nunca nada
#         10 REFUTADO    A y B los entregan siempre y C también entrega mensajes esperados: hay otra causa
#         20 INCONCLUSO  datos incompletos, inválidos o incoherentes, o algún control no reproduce la entrega
# COMPATIBLE demuestra que el mecanismo existe, no que fuera la causa en CM-004: allí no se midió.
set -uo pipefail
log="${1:?registro}"; reps="${2:?repeticiones}"
reasons=0; alerts=0
why() { echo "MOTIVO  $1"; reasons=$((reasons+1)); }
alert() { echo "ALERTA  $1"; alerts=$((alerts+1)); }
finish() { echo "alertas=${alerts}"; echo "clasificacion=$1"; exit "$2"; }
[[ "$reps" =~ ^[1-9][0-9]?$ ]] || { why "número de repeticiones no válido"; finish INCONCLUSO 20; }
[[ -s "$log" ]] || { why "registro ausente o vacío"; finish INCONCLUSO 20; }

# Solo cuentan las líneas que EMPIEZAN por «CM005|»: el experimento escribe cada una entera y en línea propia.
rows=$(LC_ALL=C grep -aE '^CM005\|' "$log" | tr -d '\r')
inline=$(LC_ALL=C grep -acE '.CM005\|' "$log" || true)
[[ "$inline" == 0 ]] || why "${inline} líneas de datos mezcladas con otra salida"
end=$(grep -c '^CM005|fin|' <<< "$rows" || true)
[[ "$end" == 1 ]] && grep -qx "CM005|fin|repeticiones=${reps}" <<< "$rows" || why "falta el cierre único del experimento con ${reps} repeticiones"
[[ "$(tail -1 <<< "$rows")" == "CM005|fin|repeticiones=${reps}" ]] || why "el cierre no es la última línea de datos"
data=$(grep -v '^CM005|fin|' <<< "$rows" || true)
total=$(grep -c . <<< "$data" || true)
[[ "$total" == $((reps * 3)) ]] || why "${total} resultados, se exigen $((reps * 3))"

num='(0|[1-9][0-9]{0,5})'
schema="^CM005\|variante=([ABC])\|rep=([1-9][0-9]?)\|infra=ok\|primera=(activa|retenida|procesada_inferida)\|lotes_vacios=${num}\|lotes_con_mensajes=${num}\|mensajes=${num}\|identidad=(todos|parcial|ajenos|ninguno)\|limpieza=(ok|fallo)\$"
failed='^CM005\|variante=([ABC])\|rep=([1-9][0-9]?)\|infra=fallo\|motivo=(preparacion|primera_escucha|cola_no_retenida|retirada_incompleta|corte|liberacion_anticipada|otro)\|limpieza=(ok|fallo)$'
seen=" "; deliver_A=0; deliver_B=0; deliver_C=0
while IFS= read -r row; do
  [[ -n "$row" ]] || continue
  repeated=$(tr '|' '\n' <<< "$row" | sed -nE 's/^([a-z_]+)=.*/\1/p' | sort | uniq -d | tr '\n' ' ')
  if [[ -n "$repeated" ]]; then why "campo repetido en una línea: ${repeated% }"; continue; fi
  if [[ "$row" =~ $failed ]]; then
    why "${BASH_REMATCH[1]}${BASH_REMATCH[2]}: infraestructura · ${BASH_REMATCH[3]}"; seen="${seen}${BASH_REMATCH[1]}${BASH_REMATCH[2]} "
    [[ "${BASH_REMATCH[4]}" == ok ]] || why "${BASH_REMATCH[1]}${BASH_REMATCH[2]}: limpieza incompleta"
    continue
  fi
  if [[ ! "$row" =~ $schema ]]; then why "línea que no cumple el esquema"; continue; fi
  v=${BASH_REMATCH[1]}; r=${BASH_REMATCH[2]}; first=${BASH_REMATCH[3]}; empty=${BASH_REMATCH[4]}; full=${BASH_REMATCH[5]}
  m=${BASH_REMATCH[6]}; who=${BASH_REMATCH[7]}; clean=${BASH_REMATCH[8]}; id="$v$r"
  case "$seen" in *" $id "*) why "${id}: resultado repetido"; continue;; esac
  seen="${seen}${id} "
  echo "DATO    ${id}: lotes con mensajes=${full} · lotes vacíos=${empty} · mensajes=${m} · identidad=${who}"
  [[ $r -le $reps ]] || why "${id}: repetición fuera de rango"
  [[ "$clean" == ok ]] || why "${id}: limpieza incompleta"
  case $v in A) state=activa;; B) state=retenida;; *) state=procesada_inferida;; esac
  [[ "$first" == "$state" ]] || why "${id}: la primera escucha no estaba «${state}»"

  # Coherencia entre lotes, mensajes e identidad.
  if [[ $m -gt 0 && $full -eq 0 ]]; then why "${id}: incoherente, mensajes sin lotes que los contengan"
  elif [[ $m -eq 0 && $full -gt 0 ]]; then why "${id}: incoherente, lotes con mensajes sin ningún mensaje"; fi
  case $who in
    ninguno) [[ $m -eq 0 ]] || why "${id}: incoherente, identidad «ninguno» con ${m} mensajes";;
    todos)   [[ $m -eq 3 ]] || why "${id}: incoherente, identidad «todos» con ${m} mensajes";;
    parcial) [[ $m -eq 1 || $m -eq 2 ]] || why "${id}: incoherente, identidad «parcial» con ${m} mensajes";;
    ajenos)  [[ $m -gt 0 ]] || why "${id}: incoherente, identidad «ajenos» sin mensajes"
             alert "${id}: se recibieron mensajes que no son los esperados"; why "${id}: mensajes ajenos a la conversación preparada";;
  esac
  if [[ $full -gt 0 && $m -gt 0 ]]; then
    case $v in A) deliver_A=$((deliver_A+1));; B) deliver_B=$((deliver_B+1));; *) deliver_C=$((deliver_C+1));; esac
    [[ $v == C || "$who" == todos ]] || why "${id}: el control no entregó exactamente los 3 mensajes esperados"
  fi
  if [[ $v == C && $empty -gt 0 ]]; then why "${id}: ${empty} lotes vacíos del servidor sin red; no entregan mensajes, pero no se esperaban"; fi
done <<< "$data"
for v in A B C; do for ((r = 1; r <= reps; r++)); do
  case "$seen" in *" $v$r "*) ;; *) why "$v$r: sin resultado válido";; esac
done; done

echo "RESUMEN entregas de mensajes: A ${deliver_A}/${reps} · B ${deliver_B}/${reps} · C ${deliver_C}/${reps}"
[[ $deliver_C -eq 0 ]] || alert "C entregó mensajes ${deliver_C} veces: revisar aunque el experimento resulte inconcluso"
[[ $deliver_A -eq $reps ]] || why "el control A no reproduce la entrega en todas las repeticiones"
[[ $deliver_B -eq $reps ]] || why "el control B no reproduce la entrega en todas las repeticiones"
[[ $reasons -eq 0 ]] || finish INCONCLUSO 20
[[ $deliver_C -eq 0 ]] || finish REFUTADO 10
finish COMPATIBLE 0
