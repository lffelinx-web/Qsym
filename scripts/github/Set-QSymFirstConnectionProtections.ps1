# PROPUESTA C5 · Q0: protecciones equivalentes para las etiquetas first-connection/v* (QSym 0.2.0).
# NO se ha ejecutado. Sin -Apply solo lee el estado actual y muestra el plan; no cambia nada.
# Lo ejecuta LF’AZ (cuenta propietaria lffelinx-web), y solo con autorización expresa:
#   powershell -ExecutionPolicy Bypass -File scripts\github\Set-QSymFirstConnectionProtections.ps1          (plan)
#   powershell -ExecutionPolicy Bypass -File scripts\github\Set-QSymFirstConnectionProtections.ps1 -Apply   (aplicar)
#   … -SprintBranches -RequireShaPinning   (Q3b: añade P4 y P5, en plan o con -Apply)
# Después: QSYM_TAG_PREFIX=first-connection QSYM_EXPECT_SECRETS=7 bash scripts/github/verify-protections.sh
#   (esperado: 19 correctas, 0 fallidas; 18 antes de Q4-1)
#
# Equivalencia con Set-QSymProtections.ps1 (identity-preview/v*):
#   1. Ruleset «first-connection tags: inmutables»: update, deletion, non_fast_forward; sin bypass.
#   2. Ruleset «first-connection tags: creación»: creation; bypass solo del rol Admin (5).
#   3. Entorno «testflight»: la única política de referencias pasa a ser tag:first-connection/v*.
#      Se retira tag:identity-preview/v* del entorno (no las etiquetas: v1…v7 siguen inmutables
#      por sus rulesets, que no se tocan). Revisor, bypass, secretos y variables no cambian.
#   4. (-SprintBranches, P4) Ruleset «ramas sprint: sin borrado ni reescritura»: refs/heads/sprint/**;
#      deletion y non_fast_forward; sin bypass.
#   5. (-RequireShaPinning, P5) Actions: sha_pinning_required=true. Se conservan enabled y
#      allowed_actions tal como están; se detiene si Actions no está habilitado.
# NO carga secretos ni toca APPLE_UPLOAD_ENABLED, que sigue en false.
[CmdletBinding()]
param([switch]$Apply, [switch]$SprintBranches, [switch]$RequireShaPinning)
$ErrorActionPreference = 'Stop'
$Repo = 'lffelinx-web/Qsym'
$Prefix = 'first-connection'
$Old = 'identity-preview'
$gh = (Get-Command gh -ErrorAction Stop).Source

function Invoke-GhJson([string]$Method, [string]$Path, [hashtable]$Body) {
    $tmp = [IO.Path]::GetTempFileName()
    try {
        # UTF-8 sin BOM (Q3b-1): con -Encoding Ascii, «creación» se enviaba como «creaci?n».
        [IO.File]::WriteAllText($tmp, ($Body | ConvertTo-Json -Depth 10), (New-Object Text.UTF8Encoding($false)))
        $out = & $gh api --method $Method $Path --input $tmp
        if ($LASTEXITCODE -ne 0) { throw "Falló $Method $Path" }
        return $out
    } finally { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
}
function Step([string]$Text, [scriptblock]$Action) {
    if ($Apply) { & $Action; Write-Output "✅ $Text" } else { Write-Output "· (plan) $Text" }
}

$existing = @(& $gh api "repos/$Repo/rulesets" --jq '.[].name')
# Sin comillas dobles dentro de --jq: PowerShell 5.1 las parte al pasarlas a gh.
$policies = @(& $gh api "repos/$Repo/environments/testflight/deployment-branch-policies" --jq '.branch_policies[] | [.id, .type, .name] | @tsv' |
    ForEach-Object { $f = $_ -split "`t"; "$($f[0]) $($f[1]):$($f[2])" })
if ($LASTEXITCODE -ne 0) { throw 'No se pudieron leer las políticas del entorno testflight.' }
$upload = & $gh variable get APPLE_UPLOAD_ENABLED --env testflight --repo $Repo
if ($upload -ne 'false') { throw "APPLE_UPLOAD_ENABLED no es false ($upload): se detiene sin cambiar nada." }

# 1–2. Rulesets nuevos (los de identity-preview no se tocan).
if (-not ($existing -contains "$Prefix tags: inmutables")) {
    Step "Ruleset «$Prefix tags: inmutables»" {
        Invoke-GhJson POST "repos/$Repo/rulesets" @{
            name = "$Prefix tags: inmutables"; target = 'tag'; enforcement = 'active'
            conditions = @{ ref_name = @{ include = @("refs/tags/$Prefix/v*"); exclude = @() } }
            rules = @(@{ type = 'update' }, @{ type = 'deletion' }, @{ type = 'non_fast_forward' })
            bypass_actors = @()
        } | Out-Null }
} else { Write-Output "= Ya existe «$Prefix tags: inmutables»" }
if (-not ($existing -contains "$Prefix tags: creación")) {
    Step "Ruleset «$Prefix tags: creación»" {
        Invoke-GhJson POST "repos/$Repo/rulesets" @{
            name = "$Prefix tags: creación"; target = 'tag'; enforcement = 'active'
            conditions = @{ ref_name = @{ include = @("refs/tags/$Prefix/v*"); exclude = @() } }
            rules = @(@{ type = 'creation' })
            bypass_actors = @(@{ actor_id = 5; actor_type = 'RepositoryRole'; bypass_mode = 'always' })
        } | Out-Null }
} else { Write-Output "= Ya existe «$Prefix tags: creación»" }

# 3. Política del entorno: primero se añade la nueva y después se retira la anterior,
#    de modo que el entorno nunca queda sin restricción de referencias.
if (-not ($policies | Where-Object { $_ -like "* tag:$Prefix/v*" })) {
    Step "Entorno testflight: añadir tag:$Prefix/v*" {
        Invoke-GhJson POST "repos/$Repo/environments/testflight/deployment-branch-policies" @{ name = "$Prefix/v*"; type = 'tag' } | Out-Null }
}
foreach ($p in $policies) {
    $id, $name = $p -split ' ', 2
    if ($name -eq "tag:$Old/v*") {
        Step "Entorno testflight: retirar tag:$Old/v*" {
            & $gh api --method DELETE "repos/$Repo/environments/testflight/deployment-branch-policies/$id" | Out-Null
            if ($LASTEXITCODE -ne 0) { throw "No se pudo retirar la política $name" } }
    } elseif ($name -ne "tag:$Prefix/v*") { Write-Warning "Política adicional en el entorno: $name (revísala)" }
}

# 4. P4: ramas sprint/** sin borrado ni reescritura (sin bypass).
if ($SprintBranches) {
    $sprintName = 'ramas sprint: sin borrado ni reescritura'
    if (-not ($existing -contains $sprintName)) {
        Step "Ruleset «$sprintName»" {
            Invoke-GhJson POST "repos/$Repo/rulesets" @{
                name = $sprintName; target = 'branch'; enforcement = 'active'
                conditions = @{ ref_name = @{ include = @('refs/heads/sprint/**'); exclude = @() } }
                rules = @(@{ type = 'deletion' }, @{ type = 'non_fast_forward' })
                bypass_actors = @()
            } | Out-Null }
    } else { Write-Output "= Ya existe «$sprintName»" }
}

# 5. P5: fijación obligatoria de acciones por SHA. Se conservan enabled y allowed_actions.
if ($RequireShaPinning) {
    $perm = & $gh api "repos/$Repo/actions/permissions" --jq '[.enabled, .allowed_actions, .sha_pinning_required] | @tsv'
    if ($LASTEXITCODE -ne 0) { throw 'No se pudieron leer los permisos de Actions.' }
    $enabled, $allowed, $pinned = $perm -split "`t"
    if ($enabled -ne 'true') { throw "Actions no está habilitado ($perm): se detiene sin cambiar nada." }
    if ($pinned -eq 'true') { Write-Output '= Ya es obligatoria la fijación de acciones por SHA' }
    else {
        Step "Actions: fijación de acciones por SHA obligatoria (allowed_actions=$allowed se conserva)" {
            Invoke-GhJson PUT "repos/$Repo/actions/permissions" @{
                enabled = $true; allowed_actions = $allowed; sha_pinning_required = $true
            } | Out-Null }
    }
}
if ($Apply) { Write-Output 'Aplicado. Verifica con: QSYM_TAG_PREFIX=first-connection QSYM_EXPECT_SECRETS=7 bash scripts/github/verify-protections.sh' }
else { Write-Output 'Plan mostrado; no se ha cambiado nada. Para aplicarlo, con autorización: -Apply' }
