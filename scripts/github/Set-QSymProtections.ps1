# Aplica las protecciones de GitHub para la distribución interna de QSym.
# Lo ejecuta LF’AZ (cuenta propietaria lffelinx-web) en Windows PowerShell 5.1 o PowerShell 7:
#   powershell -ExecutionPolicy Bypass -File scripts\github\Set-QSymProtections.ps1
# Equivale a docs/GITHUB-PROTECTION-SETUP.md §3–§5 hecho a mano. NO carga secretos.
# Idempotente: si algo ya existe con el mismo nombre, no lo duplica.
[CmdletBinding()]
param(
    [switch]$SkipMainProtection   # aplicar la protección de main más tarde
)
$ErrorActionPreference = 'Stop'
$Repo = 'lffelinx-web/Qsym'
$Owner = 'lffelinx-web'
$gh = (Get-Command gh -ErrorAction Stop).Source

function Invoke-GhJson([string]$Method, [string]$Path, [hashtable]$Body) {
    $tmp = [IO.Path]::GetTempFileName()
    try {
        $Body | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $tmp -Encoding Ascii
        $out = & $gh api --method $Method $Path --input $tmp
        if ($LASTEXITCODE -ne 0) { throw "Falló $Method $Path" }
        return $out
    } finally { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
}

$ownerId = [int64](& $gh api "users/$Owner" --jq .id)

# 1. Entorno «testflight»: revisor obligatorio, sin bypass de administradores, solo etiquetas.
Invoke-GhJson PUT "repos/$Repo/environments/testflight" @{
    wait_timer = 0
    prevent_self_review = $false          # cuenta personal: el propietario es el único revisor posible
    can_admins_bypass = $false
    reviewers = @(@{ type = 'User'; id = $ownerId })
    deployment_branch_policy = @{ protected_branches = $false; custom_branch_policies = $true }
} | Out-Null
$policies = & $gh api "repos/$Repo/environments/testflight/deployment-branch-policies" --jq '.branch_policies[] | .type + ":" + .name'
if (-not ($policies -contains 'tag:identity-preview/v*')) {
    Invoke-GhJson POST "repos/$Repo/environments/testflight/deployment-branch-policies" @{ name = 'identity-preview/v*'; type = 'tag' } | Out-Null
}
foreach ($p in $policies) { if ($p -ne 'tag:identity-preview/v*') { Write-Warning "Política adicional en el entorno: $p (revísala)" } }

# 2. Variables del entorno (no secretas). La subida queda DESACTIVADA.
& $gh variable set APPLE_TEAM_ID --env testflight --repo $Repo --body 'DQ8GKWMTSV' | Out-Null
& $gh variable set APPLE_SIGNING_ENABLED --env testflight --repo $Repo --body 'true' | Out-Null
& $gh variable set APPLE_UPLOAD_ENABLED --env testflight --repo $Repo --body 'false' | Out-Null

# 3. Rulesets de etiquetas.
$existing = (& $gh api "repos/$Repo/rulesets" --jq '.[].name')
if (-not ($existing -contains 'identity-preview tags: inmutables')) {
    Invoke-GhJson POST "repos/$Repo/rulesets" @{
        name = 'identity-preview tags: inmutables'; target = 'tag'; enforcement = 'active'
        conditions = @{ ref_name = @{ include = @('refs/tags/identity-preview/v*'); exclude = @() } }
        rules = @(@{ type = 'update' }, @{ type = 'deletion' }, @{ type = 'non_fast_forward' })
        bypass_actors = @()                # nadie, ni la administración: no se mueven ni se borran
    } | Out-Null
}
if (-not ($existing -contains 'identity-preview tags: creación')) {
    Invoke-GhJson POST "repos/$Repo/rulesets" @{
        name = 'identity-preview tags: creación'; target = 'tag'; enforcement = 'active'
        conditions = @{ ref_name = @{ include = @('refs/tags/identity-preview/v*'); exclude = @() } }
        rules = @(@{ type = 'creation' })
        bypass_actors = @(@{ actor_id = 5; actor_type = 'RepositoryRole'; bypass_mode = 'always' })  # 5 = Admin
    } | Out-Null
}

# 4. Protección de main (BRANCH-PROTECTION-PROPOSAL.md).
if (-not $SkipMainProtection -and -not ($existing -contains 'Protección de main')) {
    Invoke-GhJson POST "repos/$Repo/rulesets" @{
        name = 'Protección de main'; target = 'branch'; enforcement = 'active'
        conditions = @{ ref_name = @{ include = @('refs/heads/main'); exclude = @() } }
        rules = @(
            @{ type = 'deletion' }, @{ type = 'non_fast_forward' },
            @{ type = 'pull_request'; parameters = @{
                required_approving_review_count = 0; dismiss_stale_reviews_on_push = $true
                require_code_owner_review = $false; require_last_push_approval = $false
                required_review_thread_resolution = $true } },
            @{ type = 'required_status_checks'; parameters = @{
                strict_required_status_checks_policy = $true
                required_status_checks = @(@{ context = 'Build & Test (iOS Simulator)' }) } }
        )
        bypass_actors = @()
    } | Out-Null
}
Write-Output 'Protecciones aplicadas. Siguiente paso: bash scripts/github/verify-protections.sh (sin secretos).'
