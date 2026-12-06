# Carga los CUATRO secretos de QSym en el entorno protegido «testflight».
# Ejecutar en Windows PowerShell 5.1 o PowerShell 7, en la estación de LF’AZ, SOLO después de superar
# scripts/github/verify-protections.sh (docs/GITHUB-PROTECTION-SETUP.md §6).
# Como en Nexum, los valores viajan por stdin a «gh secret set»,
# nunca en la línea de órdenes, en el historial ni en pantalla. Nunca pegues la .p8 en un chat.
#
#   powershell -ExecutionPolicy Bypass -File scripts\github\Set-QSymSecrets.ps1 -P8Path C:\privado\AuthKey_XXXXXXXXXX.p8 `
#        -KeyId XXXXXXXXXX -IssuerId xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx `
#        -GoogleServiceInfoPath C:\privado\GoogleService-Info.plist
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$P8Path,
    [Parameter(Mandatory)][ValidatePattern('^[A-Z0-9]{10}$')][string]$KeyId,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-fA-F-]{36}$')][string]$IssuerId,
    [Parameter(Mandatory)][string]$GoogleServiceInfoPath,
    [ValidatePattern('^[A-Z0-9]{10}$')][string]$TeamId = 'DQ8GKWMTSV'
)
$ErrorActionPreference = 'Stop'
$Repo = 'lffelinx-web/Qsym'
$Environment = 'testflight'

$gh = (Get-Command gh -ErrorAction Stop).Source

# El entorno debe existir y estar protegido ANTES de cargar nada.
$envJson = & $gh api "repos/$Repo/environments/$Environment" 2>$null
if ($LASTEXITCODE -ne 0) { throw "No existe el entorno $Environment. Aplica primero las protecciones." }
$envInfo = $envJson | ConvertFrom-Json
if (-not ($envInfo.protection_rules | Where-Object type -eq 'required_reviewers')) { throw 'El entorno no exige revisores. No se carga nada.' }
if (-not $envInfo.deployment_branch_policy.custom_branch_policies) { throw 'El entorno no está restringido a etiquetas. No se carga nada.' }

# Clave .p8 de App Store Connect (la misma que LF’AZ ya usa en sus apps, si su rol lo permite).
$p8 = (Resolve-Path -LiteralPath $P8Path).Path
if ([IO.Path]::GetExtension($p8) -ne '.p8') { throw 'Selecciona el archivo .p8 de App Store Connect.' }
$p8Bytes = [IO.File]::ReadAllBytes($p8)
if ($p8Bytes.Length -lt 100 -or $p8Bytes.Length -gt 8192) { throw 'Tamaño inesperado de la clave; no se cargó.' }
$p8Text = [Text.Encoding]::UTF8.GetString($p8Bytes)
if (-not $p8Text.TrimStart().StartsWith('-----BEGIN PRIVATE KEY-----')) { throw 'El archivo no parece una clave .p8 (PEM). No se cargó.' }
if ($TeamId -ne 'DQ8GKWMTSV') { Write-Warning "Team ID distinto del de LF’AZ (DQ8GKWMTSV): la distribución lo rechazará." }

# GoogleService-Info.plist: debe ser de lfaz-qsym-dev y com.lfaz.qsym.
$plistPath = (Resolve-Path -LiteralPath $GoogleServiceInfoPath).Path
[xml]$plist = Get-Content -LiteralPath $plistPath -Raw -Encoding UTF8
function Get-PlistValue([string]$Key) {
    # Recorre <dict> en orden: cada <key> va seguida de su valor (string, true, false…).
    $nodes = @($plist.plist.dict.ChildNodes | Where-Object NodeType -eq 'Element')
    for ($i = 0; $i -lt $nodes.Count - 1; $i++) {
        if ($nodes[$i].Name -eq 'key' -and $nodes[$i].InnerText -eq $Key) { return $nodes[$i + 1].InnerText }
    }
    return $null
}
if ((Get-PlistValue 'PROJECT_ID') -ne 'lfaz-qsym-dev') { throw 'El plist no es del proyecto lfaz-qsym-dev.' }
if ((Get-PlistValue 'BUNDLE_ID') -ne 'com.lfaz.qsym') { throw 'El plist no es para com.lfaz.qsym.' }
$plistBytes = [IO.File]::ReadAllBytes($plistPath)

function Set-QSymSecret([string]$Name, [string]$Value) {
    $start = [Diagnostics.ProcessStartInfo]::new()
    $start.FileName = $gh
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardInput = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    # Argumentos fijos sin espacios (compatible con Windows PowerShell 5.1); el valor va por stdin.
    $start.Arguments = "secret set $Name --env $Environment --repo $Repo"
    $p = [Diagnostics.Process]::Start($start)
    $p.StandardInput.Write($Value)
    $p.StandardInput.Close()
    $null = $p.StandardOutput.ReadToEndAsync().GetAwaiter().GetResult()
    $null = $p.StandardError.ReadToEndAsync().GetAwaiter().GetResult()
    $p.WaitForExit()
    if ($p.ExitCode -ne 0) { throw "No se pudo configurar $Name. Revisa la autenticación de gh; no se muestran valores." }
    $p.Dispose()
}
try {
    Set-QSymSecret 'ASC_KEY_P8' $p8Text
    Set-QSymSecret 'APPLE_TEAM_ID' $TeamId
    Set-QSymSecret 'ASC_KEY_ID' $KeyId
    Set-QSymSecret 'ASC_ISSUER_ID' $IssuerId
    Set-QSymSecret 'QSYM_GOOGLE_SERVICE_INFO_BASE64' ([Convert]::ToBase64String($plistBytes))
} finally {
    [Array]::Clear($p8Bytes, 0, $p8Bytes.Length); $p8Text = $null
    [Array]::Clear($plistBytes, 0, $plistBytes.Length)
}
Write-Output "Cinco secretos (los cuatro habituales + Firebase) cargados en el entorno $Environment mediante stdin. No se ha lanzado ninguna compilación."
Write-Output "Comprueba los nombres con: gh secret list --env $Environment --repo $Repo  (el contenido no se puede volver a leer)."
