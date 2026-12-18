#Requires -RunAsAdministrator
<#
Samsung CF39 / C27F390 brightness slider - Test Signing installer.

This script:
  1. finds the supported Samsung monitor (PnP hardware ID DISPLAY\SAM0D32\*);
  2. creates/reuses a per-PC, non-exportable test-signing certificate;
  3. signs the custom driver and its catalog locally;
  4. trusts that certificate for this PC and enables Test Signing in the boot BCD;
  5. stages the driver, relay and a one-shot finish task;
  6. asks you to restart. On the next logon the finish task installs the driver,
     starts the gamma relay and verifies brightness end to end.

Run from an elevated PowerShell:
    powershell -ExecutionPolicy Bypass -File .\installer\install.ps1

The driver is NOT signed by Microsoft. It only loads while Test Signing is on.
For a normal Windows 11 setup (no "Test Mode") see docs\ATTESTATION.md.
#>
$ErrorActionPreference = 'Stop'
$RepoRoot = Split-Path -Parent $PSScriptRoot
$Stage = 'C:\ProgramData\SamsungBrightnessControl'
$driverPkg = Join-Path $RepoRoot 'driver\package'
$inf = Join-Path $driverPkg 'SbppMonFilter.inf'
$sys = Join-Path $driverPkg 'SbppMonFilter.sys'
$cat = Join-Path $driverPkg 'SbppMonFilter.cat'
$relay = Join-Path $RepoRoot 'bin\samsung-relay.exe'
$subject = 'CN=Samsung CF39 Brightness Custom Filter Test Signing'
$taskName = 'SamsungBrightnessInstallOnLogon'

foreach ($f in $inf, $sys, $cat, $relay, (Join-Path $PSScriptRoot 'finish-install.ps1'), (Join-Path $PSScriptRoot 'uninstall.ps1')) {
    if (-not (Test-Path -LiteralPath $f)) { throw "Missing required file: $f" }
}
if (-not [Environment]::Is64BitOperatingSystem -or $env:PROCESSOR_ARCHITECTURE -ne 'AMD64') {
    throw 'This package is for 64-bit x64 Windows.'
}

$monitors = @(Get-PnpDevice -Class Monitor -PresentOnly -ErrorAction SilentlyContinue |
              Where-Object { $_.InstanceId -like 'DISPLAY\SAM0D32\*' })
if ($monitors.Count -eq 0) {
    throw 'No compatible Samsung CF39 / C27F390 monitor was found (expected PnP hardware ID DISPLAY\SAM0D32\*). See docs\COMPATIBILITY.md.'
}
Write-Host ("Compatible monitor: {0}  [{1}]" -f $monitors[0].FriendlyName, $monitors[0].InstanceId)

$secureBoot = $false
try { $secureBoot = [bool](Confirm-SecureBootUEFI -ErrorAction Stop) } catch {}
if ($secureBoot) {
    throw 'Secure Boot is enabled. This test-signed driver needs Test Signing, which Secure Boot blocks. Turn Secure Boot off in firmware or use the Microsoft attestation path in docs\ATTESTATION.md.'
}

Write-Host 'Staging files in C:\ProgramData\SamsungBrightnessControl ...'
New-Item -ItemType Directory -Force -Path $Stage, (Join-Path $Stage 'bin'), (Join-Path $Stage 'driver'), (Join-Path $Stage 'logs') | Out-Null
Copy-Item -LiteralPath $inf, $sys, $cat (Join-Path $Stage 'driver') -Force
Copy-Item -LiteralPath $relay (Join-Path $Stage 'bin\samsung-relay.exe') -Force
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'finish-install.ps1'), (Join-Path $PSScriptRoot 'uninstall.ps1') $Stage -Force

# --- Per-PC test certificate (private key is non-exportable) --------------------
$cert = Get-ChildItem Cert:\CurrentUser\My |
        Where-Object { $_.Subject -eq $subject -and $_.HasPrivateKey -and $_.NotAfter -gt (Get-Date).AddDays(7) } |
        Sort-Object NotAfter -Descending | Select-Object -First 1
if (-not $cert) {
    Write-Host "Creating test certificate '$subject' in Cert:\CurrentUser\My ..."
    $cert = New-SelfSignedCertificate -Type CodeSigningCert -Subject $subject `
                -CertStoreLocation Cert:\CurrentUser\My -KeyAlgorithm RSA -KeyLength 3072 `
                -HashAlgorithm SHA256 -KeyExportPolicy NonExportable -NotAfter (Get-Date).AddYears(2)
} else {
    Write-Host ("Using existing test certificate {0} (expires {1:yyyy-MM-dd})." -f $cert.Thumbprint, $cert.NotAfter)
}

foreach ($f in 'SbppMonFilter.sys', 'SbppMonFilter.cat') {
    $path = Join-Path $Stage "driver\$f"
    $sig = Set-AuthenticodeSignature -FilePath $path -Certificate $cert -HashAlgorithm SHA256
    # 'UnknownError' is normal before this certificate is trusted in LocalMachine stores.
    if (-not $sig.SignerCertificate -or $sig.SignerCertificate.Thumbprint -ne $cert.Thumbprint -or
        $sig.Status -notin 'Valid', 'UnknownError') {
        throw ("Signing {0} failed: {1} {2}" -f $f, $sig.Status, $sig.StatusMessage)
    }
    Write-Host "  signed $f"
}
$cerPath = Join-Path $Stage 'driver\SbppMonFilter-test.cer'
Export-Certificate -Cert $cert -FilePath $cerPath -Type CERT -Force | Out-Null
foreach ($store in 'Root', 'TrustedPublisher') {
    if (-not (Get-ChildItem "Cert:\LocalMachine\$store\$($cert.Thumbprint)" -ErrorAction SilentlyContinue)) {
        Import-Certificate -FilePath $cerPath -CertStoreLocation "Cert:\LocalMachine\$store" | Out-Null
    }
}

# --- Settings that survive the reboot ------------------------------------------
$icm = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ICM'
New-Item -Path $icm -Force | Out-Null
New-ItemProperty -Path $icm -Name 'GdiIcmGammaRange' -PropertyType DWord -Value 256 -Force | Out-Null

$bcd = & bcdedit.exe /set testsigning on 2>&1 | Out-String
if ($LASTEXITCODE -ne 0) { throw "Could not enable Test Signing. Turn off Secure Boot in firmware first. bcdedit said: $bcd" }
Write-Host 'Test Signing enabled for the next boot.'

$user = "$env:USERDOMAIN\$env:USERNAME"
$ps = 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe'
$finish = Join-Path $Stage 'finish-install.ps1'
$action = New-ScheduledTaskAction -Execute $ps -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$finish`" -ScheduledTask $taskName"
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $user
$principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 15) -StartWhenAvailable
$task = New-ScheduledTask -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Description 'One-shot finishing step for the custom Samsung CF39 brightness driver (test-signed).'
Register-ScheduledTask -TaskName $taskName -InputObject $task -Force | Out-Null

Write-Host ''
Write-Host 'Ready. Restart Windows now, then sign in again.'
Write-Host 'A one-shot task will finish installing the driver and relay automatically (about 30 seconds),'
Write-Host 'and will verify brightness end to end. The "Test Mode" watermark will appear on the desktop.'
Write-Host ''
Write-Host 'After logging in: Settings > System > Display > Brightness & color > Brightness.'
Write-Host 'Logs: C:\ProgramData\SamsungBrightnessControl\logs\finish-install.log'
Write-Host 'To remove everything: run install.ps1''s companion uninstall.ps1 from C:\ProgramData\SamsungBrightnessControl as Administrator, then restart.'
Write-Host 'For normal Windows without Test Mode see docs\ATTESTATION.md.'
