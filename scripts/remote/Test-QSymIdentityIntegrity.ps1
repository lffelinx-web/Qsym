# Comprobación de SOLO LECTURA de la integridad de las identidades en Firestore:
#   accounts/{uid} → profiles/{qsymId} → usernames/{username} → profiles/{qsymId}
#
# Las reglas de identidad prohíben listar colecciones (a propósito), así que esta comprobación
# necesita acceso administrativo de lectura:
#   -Emulator                 Firebase Emulator Suite (proyecto demo-qsym, «Bearer owner»). Lo usa la CI.
#   -Remote -TokenFile <ruta> lfaz-qsym-dev con un token OAuth de la cuenta de Google de LF’AZ
#                             (por ejemplo, `gcloud auth print-access-token > token.txt`). Requiere
#                             autorización expresa. El token se lee del archivo y nunca se imprime.
#
# Solo hace peticiones GET (listados paginados). No escribe, no borra y no modifica reglas.
# Solo imprime los 6 primeros caracteres de cada UID. Los nombres de usuario y los QSym ID son
# datos públicos de prueba.
# Compatible con Windows PowerShell 5.1 y PowerShell 7 (macOS en la CI).
[CmdletBinding(DefaultParameterSetName = 'Emulator')]
param(
    [Parameter(ParameterSetName = 'Emulator', Mandatory)][switch]$Emulator,
    [Parameter(ParameterSetName = 'Remote', Mandatory)][switch]$Remote,
    [Parameter(ParameterSetName = 'Remote', Mandatory)][string]$TokenFile,
    [int]$ExpectIdentities = -1
)
$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
Set-StrictMode -Version 2

if ($Emulator) {
    $hostPort = if ($env:FIRESTORE_EMULATOR_HOST) { $env:FIRESTORE_EMULATOR_HOST } else { '127.0.0.1:8080' }
    if ($hostPort -notmatch '^(127\.0\.0\.1|localhost|\[::1\]):[0-9]+$') { throw 'El emulador debe ser local.' }
    $base = "http://$hostPort/v1/projects/demo-qsym/databases/(default)/documents"
    $headers = @{ Authorization = 'Bearer owner' }
    $target = "emulador ($hostPort, demo-qsym)"
} else {
    if (-not (Test-Path -LiteralPath $TokenFile -PathType Leaf)) { throw 'No existe el archivo del token.' }
    $token = (Get-Content -LiteralPath $TokenFile -Raw).Trim()
    if ($token -notmatch '^[A-Za-z0-9._\-~+/=]{20,4096}$') { throw 'El archivo no contiene un token OAuth con formato válido (no se muestra).' }
    $base = 'https://firestore.googleapis.com/v1/projects/lfaz-qsym-dev/databases/(default)/documents'
    $headers = @{ Authorization = "Bearer $token" }
    $token = $null
    $target = 'lfaz-qsym-dev · (default)'
}

# Única operación de red: GET. No existe ninguna otra en este script.
function Get-QSymCollection([string]$Collection) {
    $docs = New-Object System.Collections.Generic.List[object]
    $pageToken = $null
    do {
        $uri = "$base/$Collection" + '?pageSize=300' + $(if ($pageToken) { '&pageToken=' + [Uri]::EscapeDataString($pageToken) } else { '' })
        try {
            $r = Invoke-RestMethod -Method Get -Uri $uri -Headers $headers -TimeoutSec 60
        } catch {
            $code = $null
            try { $code = [int]$_.Exception.Response.StatusCode } catch { }
            throw "GET $Collection falló (HTTP $code). Comprueba el acceso de lectura; no se ha modificado nada."
        }
        if ($r.PSObject.Properties['documents']) { foreach ($d in $r.documents) { $docs.Add($d) } }
        $pageToken = if ($r.PSObject.Properties['nextPageToken']) { $r.nextPageToken } else { $null }
    } while ($pageToken)
    return ,$docs
}

function Get-DocId($doc) { ($doc.name -split '/')[-1] }
function Get-FieldNames($doc) { if ($doc.PSObject.Properties['fields'] -and $doc.fields) { @($doc.fields.PSObject.Properties.Name | Sort-Object) } else { @() } }
function Get-StringField($doc, [string]$name) {
    if (-not ($doc.PSObject.Properties['fields'] -and $doc.fields -and $doc.fields.PSObject.Properties[$name])) { return $null }
    $v = $doc.fields.$name
    if ($v.PSObject.Properties['stringValue']) { return [string]$v.stringValue }
    return $null
}
function Show-Uid([string]$uid) { if ($uid.Length -gt 6) { $uid.Substring(0, 6) + '…' } else { $uid } }

$fail = 0
$problems = New-Object System.Collections.Generic.List[string]
function Test-Check([string]$label, [string[]]$issues) {
    if ($issues.Count -eq 0) { Write-Output "✅ $label" }
    else {
        Write-Output "❌ $label ($($issues.Count))"
        foreach ($i in $issues) { Write-Output "     · $i" }
        $script:fail = 1
    }
}

Write-Output "Integridad de identidades (solo lectura) · destino: $target"
$accounts = Get-QSymCollection 'accounts'
$profiles = Get-QSymCollection 'profiles'
$usernames = Get-QSymCollection 'usernames'
Write-Output "Documentos: accounts=$($accounts.Count) · profiles=$($profiles.Count) · usernames=$($usernames.Count)"

$idPattern = '^[0-9A-HJKMNP-TV-Z]{16}$'
$userPattern = '^[a-z][a-z0-9_]{2,19}$'
$profileById = @{}; foreach ($p in $profiles) { $profileById[(Get-DocId $p)] = $p }
$reservation = @{}; foreach ($u in $usernames) { $reservation[(Get-DocId $u)] = $u }

# 1. Esquema exacto de cada documento (el mismo que exigen las reglas).
$issues = @()
foreach ($a in $accounts) { if (((Get-FieldNames $a) -join ',') -ne 'createdAt,qsymId' -or (Get-StringField $a 'qsymId') -notmatch $idPattern) { $issues += "accounts/$(Show-Uid (Get-DocId $a)): campos o qsymId no válidos" } }
foreach ($p in $profiles) {
    $id = Get-DocId $p
    if (((Get-FieldNames $p) -join ',') -ne 'createdAt,displayName,qsymId,username' -or $id -notmatch $idPattern -or (Get-StringField $p 'qsymId') -cne $id -or (Get-StringField $p 'username') -notmatch $userPattern) { $issues += "profiles/${id}: campos, ID o nombre de usuario no válidos" }
}
foreach ($u in $usernames) { if (((Get-FieldNames $u) -join ',') -ne 'qsymId' -or (Get-DocId $u) -notmatch $userPattern) { $issues += "usernames/$(Get-DocId $u): campos o nombre no válidos" } }
Test-Check 'Esquema exacto de accounts, profiles y usernames' $issues

# 2. Cada asociación apunta a un perfil existente.
$issues = @()
foreach ($a in $accounts) { $q = Get-StringField $a 'qsymId'; if (-not $profileById.ContainsKey([string]$q)) { $issues += "accounts/$(Show-Uid (Get-DocId $a)) → profiles/$q no existe" } }
Test-Check 'Cada asociación (accounts) apunta a un perfil existente' $issues

# 3. Cada perfil tiene exactamente una asociación (sin perfiles huérfanos ni compartidos).
$issues = @()
$owners = @{}
foreach ($a in $accounts) { $q = [string](Get-StringField $a 'qsymId'); if (-not $owners.ContainsKey($q)) { $owners[$q] = 0 }; $owners[$q]++ }
foreach ($id in $profileById.Keys) { $n = if ($owners.ContainsKey($id)) { $owners[$id] } else { 0 }; if ($n -ne 1) { $issues += "profiles/$id tiene $n asociaciones (esperada 1)" } }
Test-Check 'Cada perfil pertenece a exactamente una cuenta (una sesión → una identidad)' $issues

# 4. Perfil → reserva del nombre que apunta de vuelta al mismo perfil.
$issues = @()
foreach ($p in $profiles) {
    $id = Get-DocId $p; $name = [string](Get-StringField $p 'username')
    if (-not $reservation.ContainsKey($name)) { $issues += "profiles/$id → usernames/$name no existe" }
    elseif ((Get-StringField $reservation[$name] 'qsymId') -cne $id) { $issues += "usernames/$name no apunta a profiles/$id" }
}
Test-Check 'Cada perfil tiene su reserva de nombre y la reserva apunta a él' $issues

# 5. Reserva → perfil existente con ese mismo nombre (sin reservas huérfanas).
$issues = @()
foreach ($u in $usernames) {
    $name = Get-DocId $u; $q = [string](Get-StringField $u 'qsymId')
    if (-not $profileById.ContainsKey($q)) { $issues += "usernames/$name → profiles/$q no existe" }
    elseif ((Get-StringField $profileById[$q] 'username') -cne $name) { $issues += "usernames/$name → profiles/$q tiene otro nombre" }
}
Test-Check 'Cada reserva de nombre apunta a un perfil con ese nombre' $issues

# 6. Recuentos iguales en las tres colecciones.
$issues = @(); if (-not ($accounts.Count -eq $profiles.Count -and $profiles.Count -eq $usernames.Count)) { $issues += "accounts=$($accounts.Count), profiles=$($profiles.Count), usernames=$($usernames.Count)" }
Test-Check 'Mismo número de documentos en las tres colecciones' $issues

if ($ExpectIdentities -ge 0) {
    $issues = @(); if ($profiles.Count -ne $ExpectIdentities) { $issues += "hay $($profiles.Count), se esperaban $ExpectIdentities" }
    Test-Check "Número de identidades = $ExpectIdentities" $issues
}

# Inventario (datos públicos de prueba). Avisa de nombres que no siguen el patrón ficticio.
Write-Output 'Identidades:'
foreach ($p in ($profiles | Sort-Object { Get-StringField $_ 'username' })) {
    $name = Get-StringField $p 'username'
    $flag = if ($name -match '^(lfaz_prueba_|smoke_)') { 'ficticia' } else { '⚠️ no sigue el patrón de datos ficticios' }
    Write-Output "   @$name · $(Get-DocId $p) · $flag"
}
$headers = $null
Write-Output $(if ($fail) { 'Resultado: integridad NO superada' } else { 'Resultado: integridad superada' })
exit $fail
