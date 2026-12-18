#Requires -RunAsAdministrator
<#
Installs the Microsoft-signed build returned by Partner Center (attestation or WHQL),
replaces the local test-signed filter, removes the local test certificate, and turns
Test Signing off. Run as Administrator after extracting the signed package from Microsoft.

Example:
  .\install-microsoft-signed.ps1 -PackageDir C:\Downloads\SamsungCF39Brightness-signed

The script refuses to touch the current installation unless it can verify Microsoft's
signature on both the .sys and the .cat.
#>
param(
    [Parameter(Mandatory = $true)]
    [string]$PackageDir
)
$ErrorActionPreference = 'Stop'
$monitor = Get-PnpDevice -Class Monitor -PresentOnly -ErrorAction SilentlyContinue |
           Where-Object { $_.InstanceId -like 'DISPLAY\SAM0D32\*' } | Select-Object -First 1
if (-not $monitor) { throw 'No compatible Samsung monitor (DISPLAY\SAM0D32\*) is present.' }
$monitorId = $monitor.InstanceId
$relayTask = 'SamsungBrightnessRelay'
$relayExe = Join-Path $env:LOCALAPPDATA 'Programs\SamsungBrightnessControl\samsung-relay.exe'
$testSubject = 'CN=Samsung CF39 Brightness Custom Filter Test Signing'
$testThumbs = @()
$stageCert = 'C:\ProgramData\SamsungBrightnessControl\driver\SbppMonFilter-test.cer'
if (Test-Path -LiteralPath $stageCert) {
    try { $testThumbs += (New-Object System.Security.Cryptography.X509Certificates.X509Certificate2 $stageCert).Thumbprint } catch {}
}
$testThumbs += @(Get-ChildItem Cert:\CurrentUser\My, Cert:\LocalMachine\My -ErrorAction SilentlyContinue |
                 Where-Object { $_.Subject -eq $testSubject } | ForEach-Object { $_.Thumbprint })
$testThumbs = @($testThumbs | Where-Object { $_ } | Select-Object -Unique)
$logDir = 'C:\ProgramData\SamsungBrightnessControl\logs'
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$logFile = Join-Path $logDir 'microsoft-signed-install.log'

function Log([string]$s = '') {
    $line = ('[{0}] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff'), $s)
    $line | Out-File -FilePath $logFile -Append -Encoding utf8
    Write-Host $line
}
function Get-Stack {
    try { return @((Get-PnpDeviceProperty -InstanceId $monitorId -KeyName 'DEVPKEY_Device_Stack' -ErrorAction Stop).Data) } catch { return @() }
}
function Get-BrightnessInstance {
    Get-CimInstance -Namespace root/wmi -ClassName WmiMonitorBrightness -ErrorAction SilentlyContinue |
        Where-Object { $_.InstanceName -like 'DISPLAY\SAM0D32*' } | Select-Object -First 1
}

try {
    '======================================================================' | Out-File -FilePath $logFile -Append -Encoding utf8
    Log "Installing Microsoft-signed Samsung CF39 brightness driver from: $PackageDir"
    if (-not (Test-Path -LiteralPath $PackageDir)) { throw 'PackageDir not found.' }
    $inf = Get-ChildItem -LiteralPath $PackageDir -Recurse -Filter 'SbppMonFilter.inf' -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $inf) { throw 'SbppMonFilter.inf not found under PackageDir.' }
    $sys = Get-ChildItem -LiteralPath $inf.DirectoryName -Filter 'SbppMonFilter.sys' -ErrorAction SilentlyContinue | Select-Object -First 1
    $cat = Get-ChildItem -LiteralPath $inf.DirectoryName -Filter 'SbppMonFilter.cat' -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $sys -or -not $cat) { throw 'SbppMonFilter.sys / SbppMonFilter.cat not found beside the INF.' }
    Log "Package: INF=$($inf.FullName) SYS=$($sys.FullName) CAT=$($cat.FullName)"

    foreach ($f in $sys, $cat) {
        $sig = Get-AuthenticodeSignature -LiteralPath $f.FullName
        Log "Signature $($f.Name): Status=$($sig.Status) Signer=$($sig.SignerCertificate.Subject) Thumbprint=$($sig.SignerCertificate.Thumbprint)"
        if ($sig.Status -ne 'Valid' -or -not $sig.SignerCertificate) { throw "$($f.Name) does not have a valid trusted signature (status $($sig.Status))." }
        if ($sig.SignerCertificate.Subject -notmatch 'Microsoft Windows Hardware Compatibility Publisher|Microsoft Windows') {
            throw "$($f.Name) is not signed by Microsoft Windows Hardware Compatibility Publisher; refusing to replace the working test driver."
        }
    }

    Log 'Restoring full output gamma, then stopping the relay for the switch...'
    if (Test-Path -LiteralPath $relayExe) { & $relayExe set 100 | Out-Host }
    try { Stop-ScheduledTask -TaskName $relayTask -ErrorAction SilentlyContinue } catch {}
    Get-Process samsung-relay -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 500

    Log 'Removing old test-signed/previous sbppmonfilter.inf driver packages...'
    $drivers = & pnputil.exe /enum-drivers 2>&1 | Out-String
    $published = @([regex]::Matches($drivers, '(?is)Published Name:\s+(oem\d+\.inf)\s*\r?\n\s*Original Name:\s+sbppmonfilter\.inf') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
    if ($published.Count -eq 0) { Log '  (no previous package found)' }
    foreach ($name in $published) {
        Log "  deleting $name ..."
        $o = & pnputil.exe /delete-driver $name /uninstall /force 2>&1 | Out-String
        Log $o
        if ($LASTEXITCODE -notin 0, 3010) { throw "Could not delete old package $name (exit $LASTEXITCODE)." }
    }
    Start-Sleep -Seconds 2

    Log 'Installing the Microsoft-signed package...'
    $pn = & pnputil.exe /add-driver $inf.FullName /install 2>&1 | Out-String
    Log $pn
    if ($LASTEXITCODE -notin 0, 3010) { throw "pnputil install failed (exit $LASTEXITCODE)." }

    $stack = Get-Stack
    if (-not ($stack -contains '\Driver\SbppMonFilter')) {
        Log "Filter not in stack yet ($($stack -join ' -> ')); restarting monitor device..."
        & pnputil.exe /restart-device $monitorId 2>&1 | ForEach-Object { Log $_ }
        Start-Sleep -Seconds 5
        $stack = Get-Stack
    }
    Log "Monitor stack: $($stack -join ' -> ')"
    if (-not ($stack -contains '\Driver\SbppMonFilter')) { throw 'The Microsoft-signed filter is not attached to the Samsung monitor.' }
    $dev = Get-PnpDevice -InstanceId $monitorId -ErrorAction SilentlyContinue
    Log "Monitor status=$($dev.Status) problem=$($dev.Problem)"

    try { Restart-Service DisplayEnhancementService -Force -ErrorAction Stop; Log 'DisplayEnhancementService restarted.' } catch { Log "DES restart: $($_.Exception.Message)" }
    $b = $null
    for ($i = 0; $i -lt 30; $i++) { $b = Get-BrightnessInstance; if ($b) { break }; Start-Sleep -Milliseconds 500 }
    if (-not $b) { throw 'Windows did not publish WmiMonitorBrightness after installing the Microsoft-signed package.' }
    Log "WmiMonitorBrightness: $($b.InstanceName) current=$($b.CurrentBrightness)% levels=$($b.Levels.Count)"

    Log 'Restarting the relay...'
    Start-ScheduledTask -TaskName $relayTask -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 2
    $p = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\SbppMonFilter\Parameters' -ErrorAction SilentlyContinue
    Log "Driver parameters: ClientConnected=$($p.ClientConnected) AcpiNotifyRegistered=$($p.AcpiNotifyRegistered) AttachTime=$($p.AttachTime)"

    Log 'Removing local test certificate trust and disabling Test Signing for the next boot...'
    foreach ($thumb in $testThumbs) {
        foreach ($store in 'Root', 'TrustedPublisher') {
            $certPath = "Cert:\LocalMachine\$store\$thumb"
            if (Test-Path -LiteralPath $certPath) { Remove-Item -LiteralPath $certPath -Force -ErrorAction SilentlyContinue; Log "  removed $store test cert $thumb" }
        }
        $userTestCert = "Cert:\CurrentUser\My\$thumb"
        if (Test-Path -LiteralPath $userTestCert) { Remove-Item -LiteralPath $userTestCert -Force -ErrorAction SilentlyContinue; Log "  removed CurrentUser test signing key $thumb" }
    }
    $bcd = & bcdedit.exe /set testsigning off 2>&1 | Out-String
    Log $bcd
    if ($LASTEXITCODE -ne 0) { throw 'bcdedit /set testsigning off failed.' }

    Log 'MICROSOFT-SIGNED DRIVER INSTALLED. Restart Windows to leave Test Mode. Keep GdiIcmGammaRange and the relay scheduled task.'
    Log 'After logging in again, confirm the Brightness slider in Settings and the watermark is gone.'
} catch {
    Log "ERROR: $($_.Exception.Message)"
    Log ($_ | Out-String)
    throw
}
