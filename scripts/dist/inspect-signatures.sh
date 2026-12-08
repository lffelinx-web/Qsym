#!/usr/bin/env bash
# Inspecciona INDIVIDUALMENTE cada binario Mach-O de una app (ejecutable principal, frameworks,
# dylibs y extensiones) y, en modo «distribution», también la correspondencia con el perfil.
# Nunca imprime el nombre de la persona titular del certificado (solo tipo, equipo y cadena).
#
# Uso: inspect-signatures.sh <ruta .app> <modo> [TEAMID]
#   distribution  exige, para CADA Mach-O: firma estricta válida, TeamIdentifier = TEAMID,
#                 cadena Apple Distribution → Apple WWDR → Apple Root CA y el requisito
#                 «anchor apple generic» con OID de distribución. Para la app: entitlements
#                 coherentes con el perfil incrustado y certificado de firma incluido en él.
#                 Cualquier fallo → salida 1.
#   adhoc         exige firma ad hoc en cada Mach-O (archivo de la CI pública, sin certificados).
#   report        solo informa (control experimental); nunca falla.
set -uo pipefail
app="${1:?ruta .app}"; mode="${2:?modo}"; team="${3:-}"
[[ -d "$app" ]] || { echo "❌ No existe $app"; exit 1; }
[[ "$mode" =~ ^(distribution|adhoc|report)$ ]] || { echo "❌ Modo no válido"; exit 1; }
[[ "$mode" != distribution || "$team" =~ ^[A-Z0-9]{10}$ ]] || { echo "❌ TEAMID requerido"; exit 1; }
fail=0; n=0
declare -a verdicts=()
HERE_INSPECT="$(cd "$(dirname "$0")" && pwd)"
tmp=$(mktemp -d); trap 'rm -rf -- "$tmp"' EXIT
bad() { echo "   ❌ $1"; fail=1; }

# Requisito de Apple para código de distribución: ancla de Apple, intermedio WWDR, hoja del equipo
# con OID de distribución (1.2.840.113635.100.6.1.4 iPhone Distribution o .6.1.7 Apple Distribution).
REQ="anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.1] exists and certificate leaf[subject.OU] = \"$team\" and (certificate leaf[field.1.2.840.113635.100.6.1.4] exists or certificate leaf[field.1.2.840.113635.100.6.1.7] exists)"

# Objetivo de codesign para un Mach-O: el bundle si es su ejecutable principal; si no, el archivo.
target_for() {
  local f="$1" dir base
  dir=$(dirname "$f"); base=$(basename "$f")
  case "$dir" in
    *.framework|*.appex|*.app)
      local exe; exe=$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$dir/Info.plist" 2>/dev/null || true)
      [[ "$exe" == "$base" ]] && { echo "$dir"; return; } ;;
  esac
  echo "$f"
}

machos=()
while IFS= read -r -d '' f; do
  file -b "$f" | grep -q 'Mach-O' && machos+=("$f")
done < <(find "$app" -type f -print0)
[[ ${#machos[@]} -gt 0 ]] || { echo "❌ No se encontró ningún Mach-O"; exit 1; }

echo "Binarios Mach-O en $(basename "$app"): ${#machos[@]} · modo $mode"
for f in "${machos[@]}"; do
  n=$((n+1)); rel="${f#"$app"/}"; t=$(target_for "$f")
  info=$(codesign -dvvv "$t" 2>&1 || true)
  teamid=$(sed -n 's/^TeamIdentifier=//p' <<<"$info")
  auth=(); while IFS= read -r a; do auth+=("$a"); done < <(sed -n 's/^Authority=//p' <<<"$info")
  if grep -q '^Signature=adhoc' <<<"$info"; then kind="ad hoc"
  elif grep -q 'code object is not signed' <<<"$info"; then kind="sin firma"
  elif [[ ${#auth[@]} -gt 0 ]]; then kind="certificado"
  else kind="desconocida"; fi
  grep -q 'linker-signed' <<<"$info" && kind="$kind (linker-signed)"
  leaf="—"
  if [[ ${#auth[@]} -gt 0 ]]; then
    case "${auth[0]}" in
      "Apple Distribution: "*) leaf="Apple Distribution";;
      "iPhone Distribution: "*) leaf="iPhone Distribution";;
      "Apple Development: "*|"iPhone Developer: "*) leaf="Development";;
      *) leaf="otra";;
    esac
  fi
  chain="$leaf"; [[ ${#auth[@]} -ge 2 ]] && chain="$chain → ${auth[1]}"; [[ ${#auth[@]} -ge 3 ]] && chain="$chain → ${auth[2]}"
  vout=$(codesign --verify --strict --verbose=4 "$t" 2>&1); vrc=$?
  strict=$([[ $vrc -eq 0 ]] && echo "válida" || echo "NO válida")
  # Requisito designado (DR) y datos del directorio de código: diagnóstico del ITMS-90035.
  dr=$(codesign -d -r- "$t" 2>&1 | sed -n 's/^designated => //p' | head -1)
  cdinfo=$(grep -E '^(CodeDirectory|Hash type|Timestamp|Signed Time|Runtime Version)' <<<"$info" | tr '\n' ';' | sed 's/;$//')
  echo " $n. $rel"
  echo "    firma: $kind · equipo: ${teamid:-ninguno} · cadena: $chain · verificación estricta: $strict"
  echo "    requisito designado (DR): ${dr:-ninguno}"
  echo "    directorio de código: ${cdinfo:-—}"
  if [[ $vrc -ne 0 ]]; then
    echo "    motivo de la verificación estricta: $(grep -vE '^$' <<<"$vout" | tail -3 | tr '\n' ' ')"
  fi
  # Normalización Unicode del CN: certificado frente al requisito designado (sin publicar el nombre).
  if [[ "$kind" == certificado* ]]; then
    mkdir -p "$tmp/c$n"
    ( cd "$tmp/c$n" && codesign -d --extract-certificates="$tmp/c$n/cert" "$t" >/dev/null 2>&1 ) || true
    codesign -d -r- "$t" >"$tmp/c$n/dr.txt" 2>&1 || true
    if [[ -f "$tmp/c$n/cert0" ]]; then
      cmp_out=$(python3 "$HERE_INSPECT/cn-normalization.py" "$tmp/c$n/cert0" "$tmp/c$n/dr.txt" 2>&1)
      grep -v '^VEREDICTO=' <<<"$cmp_out"
      v=$(sed -n 's/^VEREDICTO=//p' <<<"$cmp_out"); verdicts+=("${v:-error}")
      [[ "$mode" == distribution && "$v" != coinciden && "$v" != dr-sin-cn ]] && bad "el CN del requisito designado no coincide con el del certificado ($v)"
    fi
  fi
  case "$mode" in
    distribution)
      [[ "$strict" == "válida" ]] || bad "verificación estricta fallida"
      [[ "$teamid" == "$team" ]] || bad "TeamIdentifier «${teamid:-ninguno}» ≠ $team"
      [[ "$leaf" == "Apple Distribution" || "$leaf" == "iPhone Distribution" ]] || bad "la hoja no es un certificado de distribución"
      [[ ${#auth[@]} -ge 3 && "${auth[1]}" == "Apple Worldwide Developer Relations Certification Authority" && "${auth[2]}" == "Apple Root CA" ]] \
        || bad "cadena de confianza inesperada"
      if [[ ${#auth[@]} -gt 0 && "${auth[0]}" != *"($team)" ]]; then bad "la identidad no es del equipo $team"; fi
      codesign --verify -R="$REQ" "$t" >/dev/null 2>&1 && echo "    requisito de distribución de Apple: cumple" \
        || bad "no cumple el requisito de distribución de Apple"
      ;;
    adhoc)
      [[ "$kind" == "ad hoc"* ]] || bad "se esperaba firma ad hoc"
      [[ -z "$teamid" || "$teamid" == "not set" ]] || bad "conserva la firma de otro equipo ($teamid)"
      ;;
  esac
done

if [[ ${#verdicts[@]} -gt 0 ]]; then
  nfd=0; for v in "${verdicts[@]}"; do [[ "$v" == nfc-cert-nfd-dr ]] && nfd=$((nfd+1)); done
  echo "Normalización CN/DR: $nfd de ${#verdicts[@]} binarios con CN del certificado en NFC y DR en NFD · veredictos: $(printf '%s\n' "${verdicts[@]}" | sort | uniq -c | awk '{printf "%s×%s ", $1, $2}')"
  [[ $nfd -gt 0 && $nfd -eq ${#verdicts[@]} ]] && echo "⇒ Discrepancia NFC/NFD presente en TODOS los binarios firmados (hipótesis del foro 855975 / FB24633162)."
fi

if [[ "$mode" == distribution ]]; then
  echo "Correspondencia con el perfil de aprovisionamiento:"
  prof="$app/embedded.mobileprovision"
  if [[ ! -f "$prof" ]]; then bad "no hay embedded.mobileprovision"
  else
    security cms -D -i "$prof" >"$tmp/profile.plist" 2>/dev/null || bad "perfil ilegible"
    codesign -d --entitlements - --xml "$app" >"$tmp/ent.plist" 2>/dev/null || codesign -d --entitlements :- "$app" >"$tmp/ent.plist" 2>/dev/null
    ( cd "$tmp" && codesign -d --extract-certificates="$tmp/cert" "$app" >/dev/null 2>&1 ) || true
    TEAM="$team" TMPD="$tmp" python3 - <<'PY' || fail=1
import datetime, os, plistlib, sys
t, d = os.environ["TEAM"], os.environ["TMPD"]
prof = plistlib.load(open(f"{d}/profile.plist", "rb"))
try:
    ent = plistlib.load(open(f"{d}/ent.plist", "rb"))
except Exception:
    ent = {}
pent = prof.get("Entitlements", {}); ok = True
def check(cond, good, badmsg):
    global ok
    print(f"   {'✅ ' + good if cond else '❌ ' + badmsg}"); ok = ok and bool(cond)
check(t in prof.get("TeamIdentifier", []), f"perfil del equipo {t}", "el perfil es de otro equipo")
check(not prof.get("ProvisionedDevices") and not prof.get("ProvisionsAllDevices"), "perfil de App Store (sin dispositivos)", "el perfil no es de App Store")
exp = prof.get("ExpirationDate")
now = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)
check(isinstance(exp, datetime.datetime) and exp.replace(tzinfo=None) > now, "perfil vigente", "perfil caducado o sin fecha")
appid = ent.get("application-identifier")
check(appid == pent.get("application-identifier") == f"{t}.com.lfaz.qsym", "application-identifier coincide con el perfil", f"application-identifier {appid} ≠ perfil")
check(ent.get("com.apple.developer.team-identifier") == pent.get("com.apple.developer.team-identifier") == t, "team-identifier coincide", "team-identifier no coincide")
check(ent.get("get-task-allow", False) is False and pent.get("get-task-allow", False) is False, "sin get-task-allow (app y perfil)", "get-task-allow activo")
allowed = pent.get("keychain-access-groups", [])
groups = ent.get("keychain-access-groups", [appid])
def covered(g): return any(g == a or (a.endswith("*") and g.startswith(a[:-1])) for a in allowed)
check(all(covered(g) for g in groups), "grupos de llavero permitidos por el perfil", "grupo de llavero no permitido por el perfil")
extra = [k for k in ent if k not in pent]
check(not extra, "todos los entitlements están en el perfil", f"entitlements fuera del perfil: {extra}")
leaf = f"{d}/cert0"
if os.path.exists(leaf):
    check(open(leaf, "rb").read() in prof.get("DeveloperCertificates", []), "el certificado de firma está incluido en el perfil", "el certificado de firma NO está en el perfil")
else:
    check(False, "", "no se pudo extraer el certificado de firma")
sys.exit(0 if ok else 1)
PY
  fi
fi

if [[ "$mode" == report ]]; then echo "Resultado: $n binarios inspeccionados (solo informe, sin exigencias)"
elif [[ $fail -eq 0 ]]; then echo "Resultado: $n binarios conformes ($mode)"; else echo "Resultado: FALLOS en la verificación ($mode)"; fi
[[ "$mode" == report ]] && exit 0
exit $fail
