#!/usr/bin/env bash
# Comprobaciones de seguridad SIN secretos de la distribución interna (GITHUB-PROTECTION-SETUP.md §6).
# Solo lectura (usa «gh api --jq»; no necesita jq). Con --dispatch, además lanza distribute.yml
# desde una rama para comprobar que se omite (comprobación 5). Las comprobaciones 6 y 7 son manuales.
# Uso: bash scripts/github/verify-protections.sh [--dispatch]
#      QSYM_EXPECT_SECRETS=7 bash scripts/github/verify-protections.sh   (con los siete secretos de la firma local)
#      QSYM_TAG_PREFIX=first-connection …   (tras aplicar Set-QSymFirstConnectionProtections.ps1, C5)
# Comprobaciones esperadas (sin --dispatch; con --dispatch, una más):
#   identity-preview (F1):   14 (8 del entorno, 3 rulesets, 2 de detalle de main, distribute.yml)
#   first-connection (Q3b):  19 (las 14, más P1 y P2, P4 «ramas sprint», P5 «fijación por SHA» y Q4-1 «sin variables de repositorio»)
set -uo pipefail
R=lffelinx-web/Qsym
pass=0; fail=0
ok()  { echo "✅ $1"; pass=$((pass+1)); }
bad() { echo "❌ $1"; fail=$((fail+1)); }
q() { gh api "$1" --jq "$2" 2>/dev/null; }   # ruta, filtro
TAGP="${QSYM_TAG_PREFIX:-identity-preview}"   # prefijo de etiqueta que el entorno debe admitir en exclusiva
[[ "$TAGP" =~ ^(identity-preview|first-connection)$ ]] || { echo "QSYM_TAG_PREFIX no válido: ${TAGP}"; exit 2; }

if gh api "repos/$R/environments/testflight" >/dev/null 2>&1; then
  rules=$(q "repos/$R/environments/testflight" '[.protection_rules[].type] | join(",")')
  [[ "$rules" == *required_reviewers* ]] && ok "1. testflight exige revisores ($rules)" || bad "1. testflight sin revisores ($rules)"
  revs=$(q "repos/$R/environments/testflight" '[.protection_rules[] | select(.type=="required_reviewers") | .reviewers[] | .type + ":" + .reviewer.login] | join(",")')
  [[ "$revs" == "User:lffelinx-web" ]] && ok "1a. Revisor: lffelinx-web" || bad "1a. Revisores inesperados: «${revs}»"
  [[ "$(q "repos/$R/environments/testflight" '.can_admins_bypass')" == false ]] \
    && ok "1b. Sin bypass de administradores" || bad "1b. Los administradores pueden saltarse la protección"
  [[ "$(q "repos/$R/environments/testflight" '.deployment_branch_policy.custom_branch_policies')" == true ]] \
    && ok "1c. Política de referencias personalizada" || bad "1c. El entorno admite cualquier rama"
  pol=$(q "repos/$R/environments/testflight/deployment-branch-policies" '[.branch_policies[] | .type + ":" + .name] | join(" ")')
  [[ "$pol" == "tag:${TAGP}/v*" ]] && ok "2. Solo la etiqueta ${TAGP}/v*" || bad "2. Políticas del entorno: «${pol}»"
  nsec=$(q "repos/$R/environments/testflight/secrets" '.total_count')
  expect="${QSYM_EXPECT_SECRETS:-0}"
  [[ "$nsec" == "$expect" ]] && ok "3. Secretos en testflight: $nsec (esperado $expect)" || bad "3. Secretos en testflight: «${nsec}» (esperado $expect)"
  if [[ "$expect" == 7 ]]; then   # solo nombres; el contenido de un secreto no se puede leer
    names=$(q "repos/$R/environments/testflight/secrets" '[.secrets[].name] | sort | join(" ")')
    [[ "$names" == "APPLE_DIST_CERT_P12_BASE64 APPLE_DIST_CERT_P12_PASSWORD APPLE_TEAM_ID ASC_ISSUER_ID ASC_KEY_ID ASC_KEY_P8 QSYM_GOOGLE_SERVICE_INFO_BASE64" ]] \
      && ok "3a. Nombres de los siete secretos (incluido el .p12 de distribución)" || bad "3a. Nombres de secretos inesperados: «${names}»"
  fi
  vars=$(q "repos/$R/environments/testflight/variables" '[.variables[] | .name + "=" + .value] | sort | join(" ")')
  [[ "$vars" == "APPLE_SIGNING_ENABLED=true APPLE_UPLOAD_ENABLED=false" ]] \
    && ok "3b. Variables: $vars" || bad "3b. Variables: «${vars}»"
else
  bad "1. El entorno testflight no existe"
fi
# Q4-1 (C5): ninguna variable a nivel de repositorio. La del entorno testflight tiene precedencia,
# pero una APPLE_UPLOAD_ENABLED de repositorio (incidente Q4-1) no debe existir.
if [[ "$TAGP" == first-connection ]]; then
  rvars=$(q "repos/$R/actions/variables" '.total_count')
  [[ "$rvars" == 0 ]] && ok "3c. Variables de repositorio: 0" || bad "3c. Variables de repositorio: «${rvars}» (esperado 0)"
fi

check_ruleset() { # nombre, objetivo/estado/patrón esperado, reglas esperadas, bypass esperado
  local id; id=$(q "repos/$R/rulesets" ".[] | select(.name == \"$1\") | .id")
  [[ -n "$id" ]] || { bad "4. Falta el ruleset «$1»"; return; }
  local got tgt byp
  got=$(q "repos/$R/rulesets/$id" '[.rules[].type] | sort | join(",")')
  tgt=$(q "repos/$R/rulesets/$id" '.target + "/" + .enforcement + "/" + (.conditions.ref_name.include | join(","))')
  byp=$(q "repos/$R/rulesets/$id" '[.bypass_actors[]? | .actor_type + ":" + (.actor_id|tostring)] | join(",")')
  if [[ "$got" == "$3" && "$tgt" == "$2" && "$byp" == "$4" ]]; then ok "4. «$1»: $got · bypass «${byp}»"
  else bad "4. «$1»: $got · $tgt · bypass «${byp}» (esperado $3 · $2 · «$4»)"; fi
}
check_ruleset "identity-preview tags: inmutables" "tag/active/refs/tags/identity-preview/v*" "deletion,non_fast_forward,update" ""
check_ruleset "identity-preview tags: creación" "tag/active/refs/tags/identity-preview/v*" "creation" "RepositoryRole:5"
if [[ "$TAGP" == first-connection ]]; then
  check_ruleset "first-connection tags: inmutables" "tag/active/refs/tags/first-connection/v*" "deletion,non_fast_forward,update" ""
  check_ruleset "first-connection tags: creación" "tag/active/refs/tags/first-connection/v*" "creation" "RepositoryRole:5"
  # P4 (Q3b): las ramas sprint/** no se pueden borrar ni reescribir; sin bypass.
  check_ruleset "ramas sprint: sin borrado ni reescritura" "branch/active/refs/heads/sprint/**" "deletion,non_fast_forward" ""
  # P5 (Q3b): Actions habilitado para todas las acciones, con la fijación por SHA obligatoria.
  pin=$(q "repos/$R/actions/permissions" '"\(.enabled)/\(.allowed_actions)/\(.sha_pinning_required)"')
  [[ "$pin" == "true/all/true" ]] && ok "P5. Actions: fijación de acciones por SHA obligatoria ($pin)" \
    || bad "P5. Permisos de Actions: «${pin}» (esperado true/all/true)"
fi
check_ruleset "Protección de main" "branch/active/refs/heads/main" "deletion,non_fast_forward,pull_request,required_status_checks" ""

# Detalle de la protección de main: PR sin aprobaciones obligatorias (mantenedor único), hilos resueltos,
# aprobaciones obsoletas descartadas, y el check de la CI exigido, estricto y emitido por GitHub Actions.
main_id=$(q "repos/$R/rulesets" '.[] | select(.name == "Protección de main") | .id')
if [[ -n "$main_id" ]]; then
  prp=$(q "repos/$R/rulesets/$main_id" '.rules[] | select(.type=="pull_request") | .parameters | "\(.required_approving_review_count)/\(.required_review_thread_resolution)/\(.dismiss_stale_reviews_on_push)"')
  [[ "$prp" == "0/true/true" ]] && ok "4a. main: PR obligatorio, conversaciones resueltas, aprobaciones obsoletas descartadas" \
    || bad "4a. Parámetros del PR inesperados: $prp"
  sc=$(q "repos/$R/rulesets/$main_id" '.rules[] | select(.type=="required_status_checks") | .parameters | "\(.strict_required_status_checks_policy)/" + ([.required_status_checks[] | .context + "@" + ((.integration_id // 0)|tostring)] | join(","))')
  [[ "$sc" == "true/Build & Test (iOS Simulator)@15368" ]] \
    && ok "4b. main: exige «Build & Test (iOS Simulator)» de GitHub Actions, rama actualizada" || bad "4b. Checks exigidos inesperados: $sc"
fi
for n in "identity-preview tags: inmutables" "identity-preview tags: creación" "first-connection tags: inmutables" "first-connection tags: creación" "ramas sprint: sin borrado ni reescritura" "Protección de main"; do
  id=$(q "repos/$R/rulesets" ".[] | select(.name == \"$n\") | .id")
  [[ -n "$id" ]] || continue
  [[ "$(q "repos/$R/rulesets/$id" '.conditions.ref_name.exclude | length')" == 0 ]] || bad "4c. «${n}» tiene exclusiones"
done

gh api "repos/$R/contents/.github/workflows/distribute.yml?ref=main" >/dev/null 2>&1 \
  && ok "distribute.yml existe en main (se puede lanzar a mano)" || bad "distribute.yml no está en main (falta fusionar el PR mínimo)"

if [[ "${1:-}" == "--dispatch" ]]; then
  # 5. Desde una rama, el trabajo debe quedar omitido sin pedir aprobación ni tocar secretos.
  before=$(gh run list --repo "$R" --workflow distribute.yml --limit 1 --json databaseId --jq '.[0].databaseId // 0')
  if gh workflow run distribute.yml --repo "$R" --ref sprint/001-b-identity -f variant=diagnostics -f build_number=1; then
    run=""
    for _ in $(seq 1 30); do
      run=$(gh run list --repo "$R" --workflow distribute.yml --branch sprint/001-b-identity --limit 1 --json databaseId --jq '.[0].databaseId // 0')
      [[ "$run" != 0 && "$run" != "$before" ]] && break; sleep 5
    done
    for _ in $(seq 1 60); do
      [[ "$(gh run view "$run" --repo "$R" --json status --jq .status)" == completed ]] && break; sleep 5
    done
    # La lista de trabajos puede tardar unos segundos en publicarse tras completarse la ejecución.
    job=""
    for _ in $(seq 1 12); do
      job=$(gh api "repos/$R/actions/runs/$run/jobs" --jq '[.jobs[] | .conclusion] | join(",")')
      [[ -n "$job" ]] && break; sleep 5
    done
    conclusion=$(gh run view "$run" --repo "$R" --json conclusion --jq .conclusion)
    pending=$(gh api "repos/$R/actions/runs/$run/pending_deployments" --jq 'length' 2>/dev/null || echo "?")
    [[ "$job" == skipped && "$conclusion" == skipped && "$pending" == 0 ]] \
      && ok "5. Desde una rama: trabajo omitido (run $run), sin aprobación pendiente ni acceso a secretos" \
      || bad "5. Desde una rama: trabajos «${job}», aprobaciones pendientes «${pending}» (run $run)"
  else
    bad "5. No se pudo lanzar distribute.yml (¿está en main?)"
  fi
fi
expected=14; [[ "$TAGP" == first-connection ]] && expected=19
[[ "${1:-}" == "--dispatch" ]] && expected=$((expected+1))
echo "Resultado: $pass correctas, $fail fallidas (esperadas $expected correctas con ${TAGP})"
[[ $fail -eq 0 && $pass -eq $expected ]]
