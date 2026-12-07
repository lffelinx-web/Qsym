# Prueba en Windows PowerShell 5.1 (CI pública, sin secretos) de
# scripts/github/Export-QSymDistributionCertificate.ps1 con un almacén de fastlane match v2 FICTICIO
# cifrado por Ruby con el algoritmo literal de fastlane (scripts/ci/match-fixture.rb).
$ErrorActionPreference = 'Continue'   # Windows PowerShell 5.1: el stderr de los ejecutables nativos no debe abortar; se comprueban códigos de salida
$fail = 0
function Pass([string]$m) { Write-Output "✅ $m" }
function Fail([string]$m) { Write-Output "❌ $m"; $script:fail = 1 }

Write-Output "PowerShell $($PSVersionTable.PSVersion) · $([Runtime.InteropServices.RuntimeInformation]::FrameworkDescription)"
$ruby = (Get-Command ruby -ErrorAction SilentlyContinue).Source
if (-not $ruby) { $ruby = Get-ChildItem 'C:\hostedtoolcache\windows\Ruby\*\x64\bin\ruby.exe' -ErrorAction SilentlyContinue | Sort-Object FullName | Select-Object -Last 1 -ExpandProperty FullName }
if (-not $ruby) { throw 'Ruby no está disponible en el runner.' }
$openssl = (Get-Command openssl -ErrorAction SilentlyContinue).Source
if (-not $openssl) { $openssl = "$env:ProgramFiles\Git\usr\bin\openssl.exe" }

$root = Join-Path $env:RUNNER_TEMP 'qsym-match-test'
$fx = Join-Path $root 'fx'
New-Item -ItemType Directory -Force -Path $fx | Out-Null
& $ruby scripts/ci/match-fixture.rb $fx
if ($LASTEXITCODE -ne 0) { throw 'No se pudo generar el almacén ficticio.' }
$tool = 'scripts/github/Export-QSymDistributionCertificate.ps1'
$p8 = Join-Path $fx 'AuthKey_FIXTURE001.p8'

function Invoke-Tool([string[]]$Extra) {
    $out = & powershell -NoProfile -ExecutionPolicy Bypass -File $tool -P8Path $p8 -EncryptedDir $fx -WriteFilesOnly @Extra 2>&1
    return @{ Code = $LASTEXITCODE; Text = ($out | Out-String) }
}

foreach ($id in 'FIXPEM0001', 'FIXP120001') {
    $out = Join-Path $root "out-$id"
    $r = Invoke-Tool @('-CertificateId', $id, '-OutDir', $out)
    if ($r.Code -ne 0) { Fail "${id}: la herramienta falló"; Write-Output $r.Text; continue }
    $b64 = [IO.File]::ReadAllText((Join-Path $out 'APPLE_DIST_CERT_P12_BASE64.txt'))
    $env:QSYM_TEST_P12_PASS = [IO.File]::ReadAllText((Join-Path $out 'APPLE_DIST_CERT_P12_PASSWORD.txt'))
    [IO.File]::WriteAllBytes((Join-Path $out 'id.p12'), [Convert]::FromBase64String($b64))
    $sha1 = ((& $openssl pkcs12 -in (Join-Path $out 'id.p12') -passin env:QSYM_TEST_P12_PASS -clcerts -nokeys 2>$null |
              & $openssl x509 -noout -fingerprint -sha1 2>$null) -join '') -replace '^.*=', '' -replace ':', ''
    $keys = @(& $openssl pkcs12 -in (Join-Path $out 'id.p12') -passin env:QSYM_TEST_P12_PASS -nocerts -nodes 2>$null | Select-String 'BEGIN .*PRIVATE KEY').Count
    Remove-Item Env:\QSYM_TEST_P12_PASS
    $expected = ([IO.File]::ReadAllText((Join-Path $fx "expected-sha1-$id.txt"))).Trim()
    if ($sha1 -eq $expected -and $keys -eq 1) { Pass "${id}: descifrado match v2 (AES-256-GCM de fastlane) y .p12 con el certificado y su clave" }
    else { Fail "${id}: .p12 incorrecto (SHA-1 «$sha1», esperado «$expected», claves $keys)" }
    if ($r.Text -match 'Zo|Ficticio|ez Fic') { Fail "${id}: la salida contiene el nombre del titular" } else { Pass "${id}: la salida no contiene el nombre del titular" }
    if ($r.Text -match 'material intermedio .* borrado') { Pass "${id}: material intermedio borrado" } else { Fail "${id}: no confirma el borrado del material intermedio" }
}

# Clave .p8 distinta: no descifra y no deja archivos.
$other = Join-Path $root 'AuthKey_OTHER.p8'
& $openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out $other 2>$null
$p8 = $other
$r = Invoke-Tool @('-CertificateId', 'FIXPEM0001', '-OutDir', (Join-Path $root 'out-bad'))
if ($r.Code -ne 0 -and -not (Test-Path (Join-Path $root 'out-bad'))) { Pass 'Una clave .p8 distinta no descifra el almacén y no deja archivos' }
else { Fail 'Una clave .p8 distinta no se rechaza' }
$p8 = Join-Path $fx 'AuthKey_FIXTURE001.p8'

# Otro equipo: se rechaza.
$r = Invoke-Tool @('-CertificateId', 'FIXPEM0001', '-TeamId', 'ABCDEFGHIJ', '-OutDir', (Join-Path $root 'out-team'))
if ($r.Code -ne 0 -and -not (Test-Path (Join-Path $root 'out-team'))) { Pass 'Un certificado de otro equipo se rechaza' } else { Fail 'Un certificado de otro equipo no se rechaza' }

# Carga por stdin sin BOM: con la consola en UTF-8, .NET Framework escribe EF BB BF al arrancar el
# proceso y el secreto deja de ser Base64 válido (ejecución 47885667564). La herramienta arranca gh
# con una codificación de entrada sin BOM; aquí se reproduce el mismo bloque contra un lector de bytes.
$src = Get-Content -LiteralPath $tool -Raw -Encoding UTF8
if ($src -notmatch '\[Console\]::InputEncoding = New-Object Text\.UTF8Encoding\(\$false\)') { Fail 'La carga de secretos no fija una codificación de entrada sin BOM' }
else { Pass 'La carga de secretos fija una codificación de entrada sin BOM' }
$prev = [Console]::InputEncoding
try {
    [Console]::InputEncoding = New-Object Text.UTF8Encoding($true)
    $start = New-Object Diagnostics.ProcessStartInfo
    $start.FileName = 'powershell'; $start.UseShellExecute = $false; $start.CreateNoWindow = $true
    $start.RedirectStandardInput = $true; $start.RedirectStandardOutput = $true
    $start.Arguments = '-NoProfile -Command "$s=[Console]::OpenStandardInput(); $m=New-Object IO.MemoryStream; $s.CopyTo($m); ($m.ToArray()|%{$_.ToString(''x2'')}) -join ''''"'
    $savedEncoding = [Console]::InputEncoding
    try {
        [Console]::InputEncoding = New-Object Text.UTF8Encoding($false)
        $p = [Diagnostics.Process]::Start($start)
    } finally { [Console]::InputEncoding = $savedEncoding }
    $p.StandardInput.Write('QUJD'); $p.StandardInput.Close()
    $hex = $p.StandardOutput.ReadToEnd().Trim(); $p.WaitForExit()
    if ($hex -eq '51554a44') { Pass 'stdin recibe exactamente los bytes, sin BOM, con la consola en UTF-8' }
    else { Fail "stdin recibe bytes inesperados: $hex" }
} finally { [Console]::InputEncoding = $prev }

Remove-Item -LiteralPath $root -Recurse -Force
exit $fail
