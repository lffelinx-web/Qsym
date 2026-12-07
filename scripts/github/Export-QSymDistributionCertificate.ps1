# Prepara los DOS secretos de la firma local de QSym (APPLE_DIST_CERT_P12_BASE64 y
# APPLE_DIST_CERT_P12_PASSWORD) a partir del certificado Apple Distribution VIGENTE que LF’AZ ya
# usa en Galería y Horizonte (ID KU44C648PA), guardado por fastlane match (formato v2, AES-256-GCM)
# en la rama «certificados». Solo LECTURA de ese almacén: no modifica Galería, Horizonte ni la
# cuenta de Apple, y no genera ni revoca certificados.
#
# Ejecutar en la estación de LF’AZ (Windows PowerShell 5.1 o PowerShell 7), con Git para Windows
# (OpenSSL) y gh autenticado. La contraseña de match es SHA-256 de la clave .p8 de App Store
# Connect (la de esas apps): se lee del archivo local y nunca se muestra ni se envía.
#
#   powershell -ExecutionPolicy Bypass -File scripts\github\Export-QSymDistributionCertificate.ps1 `
#        -P8Path C:\privado\AuthKey_XXXXXXXXXX.p8
#
# Resultado por defecto: los dos secretos cargados por stdin en el entorno «testflight» de
# lffelinx-web/Qsym y TODO el material intermedio borrado. Nada de la clave privada sale del equipo
# salvo cifrado dentro del .p12 (contraseña aleatoria de 256 bits que solo conoce el secreto).
# -WriteFilesOnly -OutDir <carpeta>: no carga secretos; deja el .p12 en Base64 y su contraseña en esa
#   carpeta (uso de pruebas de la CI; si lo usas a mano, borra la carpeta después).
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$P8Path,
    [ValidatePattern('^[A-Z0-9]{10}$')][string]$CertificateId = 'KU44C648PA',
    [ValidatePattern('^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$')][string]$SourceRepo = 'lffelinx-web/Galer-a-FV-Nas',
    [ValidatePattern('^[A-Za-z0-9_./-]+$')][string]$SourceBranch = 'certificados',
    [string]$EncryptedDir,
    [ValidatePattern('^[A-Z0-9]{10}$')][string]$TeamId = 'DQ8GKWMTSV',
    [switch]$WriteFilesOnly,
    [string]$OutDir,
    [switch]$Replace
)
$ErrorActionPreference = 'Stop'
$Repo = 'lffelinx-web/Qsym'
$Environment = 'testflight'
if ($WriteFilesOnly -and -not $OutDir) { throw '-WriteFilesOnly requiere -OutDir.' }

# --- AES-256-GCM (Windows CNG) y PBKDF2-SHA256, idénticos a Match::Encryption::EncryptionV2 ---------
if (-not ('QSymMatchCrypto' -as [type])) {
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
public static class QSymMatchCrypto {
    [StructLayout(LayoutKind.Sequential)]
    struct AuthInfo {
        public int cbSize; public int dwInfoVersion;
        public IntPtr pbNonce; public int cbNonce;
        public IntPtr pbAuthData; public int cbAuthData;
        public IntPtr pbTag; public int cbTag;
        public IntPtr pbMacContext; public int cbMacContext;
        public int cbAAD; public long cbData; public int dwFlags;
    }
    [DllImport("bcrypt.dll", CharSet = CharSet.Unicode)] static extern int BCryptOpenAlgorithmProvider(out IntPtr h, string alg, string impl, int flags);
    [DllImport("bcrypt.dll", CharSet = CharSet.Unicode)] static extern int BCryptSetProperty(IntPtr h, string prop, byte[] value, int cb, int flags);
    [DllImport("bcrypt.dll")] static extern int BCryptGenerateSymmetricKey(IntPtr alg, out IntPtr key, IntPtr obj, int cbObj, byte[] secret, int cbSecret, int flags);
    [DllImport("bcrypt.dll")] static extern int BCryptDecrypt(IntPtr key, byte[] input, int cbInput, ref AuthInfo info, byte[] iv, int cbIv, byte[] output, int cbOutput, out int cbResult, int flags);
    [DllImport("bcrypt.dll")] static extern int BCryptDestroyKey(IntPtr key);
    [DllImport("bcrypt.dll")] static extern int BCryptCloseAlgorithmProvider(IntPtr alg, int flags);

    // Devuelve null si la etiqueta GCM no verifica (contraseña incorrecta o datos alterados).
    public static byte[] Decrypt(byte[] stored, string password) {
        byte[] prefix = Encoding.ASCII.GetBytes("match_encrypted_v2__");
        if (stored.Length < 44) throw new ArgumentException("Archivo cifrado demasiado corto.");
        for (int i = 0; i < prefix.Length; i++) if (stored[i] != prefix[i]) throw new ArgumentException("No es el formato match v2.");
        byte[] salt = new byte[8]; Buffer.BlockCopy(stored, 20, salt, 0, 8);
        byte[] tag = new byte[16]; Buffer.BlockCopy(stored, 28, tag, 0, 16);
        byte[] data = new byte[stored.Length - 44]; Buffer.BlockCopy(stored, 44, data, 0, data.Length);
        byte[] material;
        using (Rfc2898DeriveBytes kdf = new Rfc2898DeriveBytes(Encoding.UTF8.GetBytes(password), salt, 10000, HashAlgorithmName.SHA256)) {
            material = kdf.GetBytes(32 + 12 + 24);
        }
        byte[] key = new byte[32]; Buffer.BlockCopy(material, 0, key, 0, 32);
        byte[] nonce = new byte[12]; Buffer.BlockCopy(material, 32, nonce, 0, 12);
        byte[] aad = new byte[24]; Buffer.BlockCopy(material, 44, aad, 0, 24);
        IntPtr alg = IntPtr.Zero, hKey = IntPtr.Zero;
        GCHandle hn = GCHandle.Alloc(nonce, GCHandleType.Pinned), ha = GCHandle.Alloc(aad, GCHandleType.Pinned), ht = GCHandle.Alloc(tag, GCHandleType.Pinned);
        try {
            Check(BCryptOpenAlgorithmProvider(out alg, "AES", null, 0));
            byte[] mode = Encoding.Unicode.GetBytes("ChainingModeGCM\0");
            Check(BCryptSetProperty(alg, "ChainingMode", mode, mode.Length, 0));
            Check(BCryptGenerateSymmetricKey(alg, out hKey, IntPtr.Zero, 0, key, key.Length, 0));
            AuthInfo info = new AuthInfo();
            info.cbSize = Marshal.SizeOf(typeof(AuthInfo)); info.dwInfoVersion = 1;
            info.pbNonce = hn.AddrOfPinnedObject(); info.cbNonce = nonce.Length;
            info.pbAuthData = ha.AddrOfPinnedObject(); info.cbAuthData = aad.Length;
            info.pbTag = ht.AddrOfPinnedObject(); info.cbTag = tag.Length;
            byte[] output = new byte[data.Length]; int written;
            int status = BCryptDecrypt(hKey, data, data.Length, ref info, null, 0, output, output.Length, out written, 0);
            if (status == unchecked((int)0xC000A002)) return null;   // STATUS_AUTH_TAG_MISMATCH
            Check(status);
            if (written != output.Length) Array.Resize(ref output, written);
            return output;
        } finally {
            if (hKey != IntPtr.Zero) BCryptDestroyKey(hKey);
            if (alg != IntPtr.Zero) BCryptCloseAlgorithmProvider(alg, 0);
            hn.Free(); ha.Free(); ht.Free();
            Array.Clear(key, 0, key.Length); Array.Clear(material, 0, material.Length);
        }
    }
    static void Check(int status) { if (status != 0) throw new CryptographicException("CNG 0x" + status.ToString("X8")); }
}
'@
}

function Find-OpenSsl {
    foreach ($c in @((Get-Command openssl -ErrorAction SilentlyContinue).Source,
                     "$env:ProgramFiles\Git\usr\bin\openssl.exe", "$env:ProgramFiles\Git\mingw64\bin\openssl.exe")) {
        if ($c -and (Test-Path -LiteralPath $c)) { return $c }
    }
    throw 'No se encontró OpenSSL (se instala con Git para Windows).'
}
$openssl = Find-OpenSsl
# Ejecutables nativos: su salida de error se descarta (puede contener el sujeto) y, en Windows
# PowerShell 5.1, no debe convertirse en excepción; el código de salida queda en $script:NativeExit.
function Invoke-Quiet {
    $ErrorActionPreference = 'Continue'
    $exe = $args[0]; $rest = @($args | Select-Object -Skip 1)
    $out = & $exe @rest 2>$null
    $script:NativeExit = $LASTEXITCODE
    return $out
}
function Invoke-OpenSsl {
    $out = Invoke-Quiet $openssl @args
    if ($script:NativeExit -ne 0) { throw "OpenSSL falló ($($args[0]))." }
    return $out
}
function Get-Sha256Hex([byte[]]$Bytes) {
    $h = [Security.Cryptography.SHA256]::Create()
    try { return (($h.ComputeHash($Bytes) | ForEach-Object { $_.ToString('x2') }) -join '') } finally { $h.Dispose() }
}
function Read-Encrypted([string]$RelPath) {
    if ($EncryptedDir) {
        $text = [IO.File]::ReadAllText((Join-Path $EncryptedDir (Split-Path $RelPath -Leaf)))
    } else {
        $gh = (Get-Command gh -ErrorAction Stop).Source
        $lines = Invoke-Quiet $gh api -H 'Accept: application/vnd.github.raw' "repos/$SourceRepo/contents/$($RelPath)?ref=$SourceBranch"
        if ($script:NativeExit -ne 0) { throw "No se pudo leer $RelPath de $SourceRepo ($SourceBranch)." }
        $text = $lines -join ''
    }
    return [Convert]::FromBase64String(($text -replace '\s', ''))
}

$work = Join-Path ([IO.Path]::GetTempPath()) ("qsym-p12-" + [Guid]::NewGuid().ToString('N'))
$p8Bytes = $null; $keyBytes = $null; $certBytes = $null
try {
    New-Item -ItemType Directory -Path $work | Out-Null
    # Solo el usuario actual puede leer la carpeta de trabajo.
    Invoke-Quiet icacls $work /inheritance:r /grant:r "$($env:USERNAME):(OI)(CI)F" | Out-Null
    if ($script:NativeExit -ne 0) { throw 'No se pudo restringir la carpeta de trabajo al usuario actual.' }

    # 1. Contraseña de match: SHA-256 (hex) de la clave .p8, tal como la calculan los workflows de
    #    Galería y Horizonte. Se prueban las variantes de fin de línea; la etiqueta GCM confirma la buena.
    $p8 = (Resolve-Path -LiteralPath $P8Path).Path
    $p8Bytes = [IO.File]::ReadAllBytes($p8)
    $p8Text = [Text.Encoding]::UTF8.GetString($p8Bytes)
    if (-not $p8Text.TrimStart([char]0xFEFF).TrimStart().StartsWith('-----BEGIN PRIVATE KEY-----')) { throw 'El archivo no parece una clave .p8 (PEM).' }
    $variants = @($p8Text, $p8Text.TrimEnd(), ($p8Text -replace "`r`n", "`n"), ($p8Text -replace "`r`n", "`n").TrimEnd(),
                  (($p8Text -replace "`r`n", "`n").TrimEnd() + "`n")) | Select-Object -Unique
    $encCert = Read-Encrypted "certs/distribution/$CertificateId.cer"
    $encKey = Read-Encrypted "certs/distribution/$CertificateId.p12"
    $password = $null
    foreach ($v in $variants) {
        $candidate = Get-Sha256Hex ([Text.Encoding]::UTF8.GetBytes($v))
        $certBytes = [QSymMatchCrypto]::Decrypt($encCert, $candidate)
        if ($certBytes) { $password = $candidate; break }
    }
    $p8Text = $null; $variants = $null
    if (-not $password) { throw 'La clave .p8 no descifra el almacén (no es la clave con la que se cifró). No se ha cargado nada.' }
    $keyBytes = [QSymMatchCrypto]::Decrypt($encKey, $password)
    $password = $null
    if (-not $keyBytes) { throw 'No se pudo descifrar la clave privada del certificado.' }
    Write-Output "✅ Almacén de match descifrado localmente (certificado $CertificateId)"

    # 2. Certificado y clave privada en la carpeta privada (se borra al terminar).
    [IO.File]::WriteAllBytes("$work\cert.der", $certBytes)
    Invoke-OpenSsl x509 -inform DER -in "$work\cert.der" -out "$work\cert.pem" | Out-Null
    $head = [Text.Encoding]::ASCII.GetString($keyBytes, 0, [Math]::Min(11, $keyBytes.Length))
    if ($head -eq '-----BEGIN ') {
        [IO.File]::WriteAllBytes("$work\key.pem", $keyBytes)       # clave PEM (formato de «fastlane cert»)
    } else {
        [IO.File]::WriteAllBytes("$work\key.p12", $keyBytes)       # PKCS#12 sin contraseña («match import»)
        Invoke-Quiet $openssl pkcs12 -in "$work\key.p12" -nocerts -nodes -passin pass: -out "$work\key.pem" | Out-Null
        if ($script:NativeExit -ne 0) { Invoke-Quiet $openssl pkcs12 -legacy -in "$work\key.p12" -nocerts -nodes -passin pass: -out "$work\key.pem" | Out-Null }
        if ($script:NativeExit -ne 0) { throw 'No se pudo leer la clave privada del almacén.' }
        Remove-Item -LiteralPath "$work\key.p12" -Force
    }

    # 3. Comprobaciones (sin mostrar el sujeto: contiene el nombre del titular).
    $subject = (Invoke-OpenSsl x509 -in "$work\cert.pem" -noout -subject -nameopt RFC2253) -join ''
    $issuer = (Invoke-OpenSsl x509 -in "$work\cert.pem" -noout -issuer -nameopt RFC2253) -join ''
    $fail = $false
    function Test-Item([bool]$Ok, [string]$Good, [string]$Bad) {
        if ($Ok) { Write-Output "✅ $Good" } else { Write-Output "❌ $Bad"; $script:fail = $true }
    }
    Test-Item ($subject -match 'CN=(Apple|iPhone) Distribution: ') 'Certificado de distribución (Apple/iPhone Distribution)' 'No es un certificado de distribución'
    Test-Item (($subject -match "(^|,|\s)OU=$TeamId(,|$)") -and ($subject -match "\($TeamId\)")) "Certificado del equipo $TeamId" "El certificado NO es del equipo $TeamId"
    Test-Item ($issuer -match 'Apple Worldwide Developer Relations Certification Authority') 'Emitido por Apple Worldwide Developer Relations' 'Emisor inesperado'
    Invoke-Quiet $openssl x509 -in "$work\cert.pem" -noout -checkend 2592000 | Out-Null
    Test-Item ($script:NativeExit -eq 0) 'Vigente al menos 30 días más' 'Caducado o a menos de 30 días de caducar'
    $pubCert = (Invoke-OpenSsl x509 -in "$work\cert.pem" -noout -pubkey) -join "`n"
    $pubKey = (Invoke-OpenSsl pkey -in "$work\key.pem" -pubout) -join "`n"
    Test-Item ($pubCert -eq $pubKey) 'La clave privada corresponde al certificado' 'La clave privada NO corresponde al certificado'
    $end = ((Invoke-OpenSsl x509 -in "$work\cert.pem" -noout -enddate) -join '') -replace '^notAfter=', ''
    $sha1 = (((Invoke-OpenSsl x509 -in "$work\cert.pem" -noout -fingerprint -sha1) -join '') -replace '^.*=', '') -replace ':', ''
    Write-Output "   vence: $end · huella SHA-1: $sha1"
    $subject = $null
    if ($fail) { throw 'El certificado no supera las comprobaciones. No se ha cargado nada.' }

    # 4. Nuevo .p12 con contraseña aleatoria (3DES/SHA-1: compatible con «security import» de macOS).
    $rnd = New-Object byte[] 32
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create(); $rng.GetBytes($rnd); $rng.Dispose()
    $p12Password = ($rnd | ForEach-Object { $_.ToString('x2') }) -join ''
    [Array]::Clear($rnd, 0, $rnd.Length)
    $env:QSYM_P12_PASS = $p12Password
    Invoke-OpenSsl pkcs12 -export -inkey "$work\key.pem" -in "$work\cert.pem" -name 'QSym Apple Distribution' `
        -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 -passout env:QSYM_P12_PASS -out "$work\qsym.p12" | Out-Null
    Remove-Item -LiteralPath "$work\key.pem" -Force
    Invoke-OpenSsl pkcs12 -in "$work\qsym.p12" -passin env:QSYM_P12_PASS -noout | Out-Null
    Invoke-OpenSsl pkcs12 -in "$work\qsym.p12" -passin env:QSYM_P12_PASS -clcerts -nokeys -out "$work\check.pem" | Out-Null
    $check = ((Invoke-OpenSsl x509 -in "$work\check.pem" -noout -fingerprint -sha1) -join '') -replace '^.*=', '' -replace ':', ''
    if ($check -ne $sha1) { throw 'El .p12 generado no contiene el certificado esperado.' }
    $p12Base64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes("$work\qsym.p12"))
    Write-Output "✅ .p12 generado y comprobado (certificado + clave privada, protegido con contraseña aleatoria)"

    if ($WriteFilesOnly) {
        New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
        [IO.File]::WriteAllText((Join-Path $OutDir 'APPLE_DIST_CERT_P12_BASE64.txt'), $p12Base64)
        [IO.File]::WriteAllText((Join-Path $OutDir 'APPLE_DIST_CERT_P12_PASSWORD.txt'), $p12Password)
        Write-Output "Archivos escritos en $OutDir (no se ha cargado ningún secreto). Bórralos en cuanto los uses."
        return
    }

    # 5. Carga por stdin en el entorno protegido (nunca en la línea de órdenes ni en pantalla).
    $gh = (Get-Command gh -ErrorAction Stop).Source
    $envJson = Invoke-Quiet $gh api "repos/$Repo/environments/$Environment"
    if ($script:NativeExit -ne 0) { throw "No existe el entorno $Environment. No se carga nada." }
    $envInfo = ($envJson -join "`n") | ConvertFrom-Json
    if (-not ($envInfo.protection_rules | Where-Object type -eq 'required_reviewers')) { throw "El entorno $Environment no exige revisores. No se carga nada." }
    $existing = @(Invoke-Quiet $gh api "repos/$Repo/environments/$Environment/secrets" --jq '.secrets[].name')
    if ($script:NativeExit -ne 0) { throw 'No se pudo leer la lista de secretos (solo nombres).' }
    if (-not $Replace -and ($existing -contains 'APPLE_DIST_CERT_P12_BASE64' -or $existing -contains 'APPLE_DIST_CERT_P12_PASSWORD')) {
        throw 'Los secretos del .p12 ya existen. Usa -Replace solo si quieres sustituirlos.'
    }
    function Set-QSymSecret([string]$Name, [string]$Value) {
        $start = New-Object Diagnostics.ProcessStartInfo
        $start.FileName = $gh; $start.UseShellExecute = $false; $start.CreateNoWindow = $true
        $start.RedirectStandardInput = $true; $start.RedirectStandardOutput = $true; $start.RedirectStandardError = $true
        $start.Arguments = "secret set $Name --env $Environment --repo $Repo"
        if ($Value -notmatch '^[A-Za-z0-9+/=]+$') { throw "Valor inesperado para $Name (no se muestra)." }
        # Con la consola en UTF-8, .NET Framework crea StandardInput con la codificación de la consola y
        # escribe su BOM (EF BB BF) al arrancar el proceso: el secreto dejaba de ser Base64 válido
        # (ejecución 47885667564). Se arranca gh con una codificación de entrada SIN BOM.
        $savedEncoding = [Console]::InputEncoding
        try {
            [Console]::InputEncoding = New-Object Text.UTF8Encoding($false)
            $p = [Diagnostics.Process]::Start($start)
        } finally { [Console]::InputEncoding = $savedEncoding }
        $p.StandardInput.Write($Value); $p.StandardInput.Close()
        $null = $p.StandardOutput.ReadToEnd(); $null = $p.StandardError.ReadToEnd()
        $p.WaitForExit()
        if ($p.ExitCode -ne 0) { throw "No se pudo configurar $Name (revisa la autenticación de gh; no se muestran valores)." }
        $p.Dispose()
    }
    Set-QSymSecret 'APPLE_DIST_CERT_P12_BASE64' $p12Base64
    Set-QSymSecret 'APPLE_DIST_CERT_P12_PASSWORD' $p12Password
    Write-Output "✅ Secretos APPLE_DIST_CERT_P12_BASE64 y APPLE_DIST_CERT_P12_PASSWORD cargados en «$Environment» por stdin."
    Write-Output "Comprueba los nombres con: QSYM_EXPECT_SECRETS=7 bash scripts/github/verify-protections.sh"
} finally {
    Remove-Item Env:\QSYM_P12_PASS -ErrorAction SilentlyContinue
    foreach ($b in @($p8Bytes, $keyBytes, $certBytes)) { if ($b) { [Array]::Clear($b, 0, $b.Length) } }
    $p12Password = $null; $p12Base64 = $null
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
    if (-not (Test-Path -LiteralPath $work)) { Write-Output "✅ Material intermedio (clave privada descifrada, certificado, .p12) borrado de este equipo." }
}
