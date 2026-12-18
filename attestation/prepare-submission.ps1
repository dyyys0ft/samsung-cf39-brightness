<#
Builds the CAB for a Microsoft Hardware Developer Program / attestation signing submission.

Requires:
  - an EV (or Partner Center-registered Authenticode) code-signing certificate with a
    private key in CurrentUser\My (or LocalMachine\My when run elevated);
  - signtool.exe and Inf2Cat.exe from the Windows SDK / WDK (already installed on this PC);
  - preferably the driver's PDB (pass -PdbPath). Microsoft says the CAB should contain it.

Example:
  .\prepare-submission.ps1 -CertThumbprint 0123456789ABCDEF0123456789ABCDEF01234567 -PdbPath C:\path\SbppMonFilter.pdb

The EV signature is NOT a replacement for Microsoft's signature. It only lets you submit the
CAB to Partner Center; Microsoft returns the real Microsoft-signed driver package.
#>
param(
    [Parameter(Mandatory = $true)]
    [string]$CertThumbprint,
    [string]$PdbPath = '',
    [string]$TimestampUrl = 'http://timestamp.digicert.com'
)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$repoRoot = Split-Path -Parent $here
$source = Join-Path $repoRoot 'driver\package'
$work = Join-Path $here 'work\SamsungCF39Brightness'
$out = Join-Path $here 'out'
$signtool = 'C:\Program Files (x86)\Windows Kits\10\bin\10.0.26100.0\x64\signtool.exe'
$inf2cat = 'C:\Program Files (x86)\Windows Kits\10\bin\10.0.26100.0\x86\Inf2Cat.exe'
$makecab = Join-Path $env:SystemRoot 'System32\makecab.exe'
$thumb = ($CertThumbprint -replace '[^0-9A-Fa-f]', '').ToUpperInvariant()

foreach ($tool in $signtool, $inf2cat) {
    if (-not (Test-Path -LiteralPath $tool)) { throw "Missing tool: $tool (install the Windows SDK/WDK)." }
}
if (-not (Test-Path -LiteralPath $makecab)) { throw "Missing makecab.exe" }
foreach ($f in 'SbppMonFilter.inf', 'SbppMonFilter.sys') {
    if (-not (Test-Path -LiteralPath (Join-Path $source $f))) { throw "Missing source file: $f" }
}

$cert = Get-ChildItem Cert:\CurrentUser\My, Cert:\LocalMachine\My -ErrorAction SilentlyContinue |
        Where-Object { $_.Thumbprint -eq $thumb } | Select-Object -First 1
if (-not $cert) { throw "No code-signing certificate with thumbprint $thumb found in CurrentUser\My or LocalMachine\My." }
if (-not $cert.HasPrivateKey) { throw 'The certificate has no accessible private key. Connect its hardware token / import it first.' }
if ($cert.Subject -eq 'CN=Samsung CF39 Brightness Custom Filter Test Signing') { throw 'That is the local per-PC test-signing certificate. It cannot be used for Microsoft attestation.' }
if ($cert.Subject -eq $cert.Issuer) { throw 'The certificate is self-signed. Microsoft attestation needs an EV/registered certificate from a public CA.' }
$eku = @($cert.EnhancedKeyUsageList | ForEach-Object { $_.ObjectId })
if ($eku -notcontains '1.3.6.1.5.5.7.3.3') { throw 'The certificate does not have the Code Signing EKU.' }
if ($cert.NotAfter -lt (Get-Date)) { throw 'The certificate is expired.' }
$machineStore = -not (Test-Path -LiteralPath "Cert:\CurrentUser\My\$($cert.Thumbprint)")

if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
New-Item -ItemType Directory -Force -Path $work, $out | Out-Null
Copy-Item (Join-Path $source 'SbppMonFilter.inf'), (Join-Path $source 'SbppMonFilter.sys') $work -Force
$files = @('SbppMonFilter.inf', 'SbppMonFilter.sys')
if ($PdbPath) {
    if (-not (Test-Path -LiteralPath $PdbPath)) { throw "PDB not found: $PdbPath" }
    Copy-Item -LiteralPath $PdbPath (Join-Path $work 'SbppMonFilter.pdb') -Force
    $files += 'SbppMonFilter.pdb'
} else {
    Write-Warning 'No -PdbPath supplied. Microsoft documents the PDB as a required CAB component; include it if you have it.'
}

Write-Host "Certificate: $($cert.Subject)"
Write-Host "Thumbprint : $($cert.Thumbprint)"
Write-Host "Issuer     : $($cert.Issuer)"
Write-Host "Valid until: $($cert.NotAfter)"

function Sign-One([string]$path) {
    $signArgs = @('sign', '/v', '/fd', 'SHA256', '/tr', $TimestampUrl, '/td', 'SHA256', '/sha1', $cert.Thumbprint, '/s', 'My')
    if ($machineStore) { $signArgs += '/sm' }
    $signArgs += $path
    & $signtool @signArgs
    if ($LASTEXITCODE -ne 0) { throw "signtool failed for $path" }
}

# 1) EV-sign the .sys
Sign-One (Join-Path $work 'SbppMonFilter.sys')

# 2) Generate the catalog from the final INF and sign it. Microsoft regenerates it later.
$cat = Join-Path $work 'SbppMonFilter.cat'
Remove-Item -LiteralPath $cat -Force -ErrorAction SilentlyContinue
& $inf2cat "/driver:$work" /os:10_X64 /uselocaltime
if ($LASTEXITCODE -ne 0) { throw 'Inf2Cat failed.' }
Sign-One $cat
$files += 'SbppMonFilter.cat'

# 3) Partner Center accepts CAB submissions; MakeCab is the tool Microsoft documents.
$cab = Join-Path $out 'SamsungCF39Brightness.cab'
Remove-Item -LiteralPath $cab -Force -ErrorAction SilentlyContinue
$ddf = Join-Path $out 'SamsungCF39Brightness.ddf'
$lines = @(
    '.Set DiskDirectoryTemplate=CDROM',
    '.Set CabinetNameTemplate=SamsungCF39Brightness.cab',
    '.Set CompressionType=MSZIP',
    '.Set Cabinet=on',
    ".Set DiskDirectory1=$out",
    '.Set UniqueFiles=off'
) + ($files | ForEach-Object { "`"$_`"" })
Set-Content -LiteralPath $ddf -Value $lines -Encoding ASCII
Push-Location $work
try { & $makecab /F $ddf | Out-Host; if ($LASTEXITCODE -ne 0) { throw 'MakeCab failed.' } } finally { Pop-Location }

# 4) Sign the CAB itself for submission.
Sign-One $cab

Write-Host ''
Write-Host 'SUBMISSION CAB READY (EV-signed):'
Write-Host "  $cab"
Get-ChildItem $work, $out -File | ForEach-Object {
    Write-Host ("  {0,-38} {1,10:N0} bytes  SHA256 {2}" -f $_.FullName, $_.Length, (Get-FileHash $_.FullName -Algorithm SHA256).Hash)
}
Write-Host ''
Write-Host 'Upload this CAB in Partner Center Hardware Developer Program -> Attestation signing.'
Write-Host 'After Microsoft returns the signed package, extract it and run install-microsoft-signed.ps1 as Administrator.'
