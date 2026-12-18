#Requires -RunAsAdministrator
<#
Removes the custom Samsung CF39 brightness control and restores the PC's
pre-install state (the Test Mode watermark disappears after the next reboot).

Run as Administrator:
    powershell -ExecutionPolicy Bypass -File C:\ProgramData\SamsungBrightnessControl\uninstall.ps1
#>
$ErrorActionPreference = 'Continue'
$Stage = if ($PSScriptRoot -like '*SamsungBrightnessControl*') { $PSScriptRoot } else { 'C:\ProgramData\SamsungBrightnessControl' }
$installDir = Join-Path $env:LOCALAPPDATA 'Programs\SamsungBrightnessControl'
$relayExe = Join-Path $installDir 'samsung-relay.exe'

Write-Host 'Restoring full brightness...'
if (Test-Path -LiteralPath $relayExe) { & $relayExe set 100 | Out-Host }
try { Stop-ScheduledTask -TaskName 'SamsungBrightnessRelay' -ErrorAction SilentlyContinue } catch {}
Get-Process samsung-relay -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue

foreach ($task in 'SamsungBrightnessRelay', 'SamsungBrightnessInstallOnLogon') {
    try { Unregister-ScheduledTask -TaskName $task -Confirm:$false -ErrorAction Stop; Write-Host "Removed scheduled task $task" } catch {}
}

# Identify the test certificate before the staging directory is removed.
$thumb = $null
$cerPath = Join-Path $Stage 'driver\SbppMonFilter-test.cer'
if (Test-Path -LiteralPath $cerPath) {
    try { $thumb = (New-Object System.Security.Cryptography.X509Certificates.X509Certificate2 $cerPath).Thumbprint } catch {}
}
$testCerts = @(Get-ChildItem Cert:\CurrentUser\My, Cert:\LocalMachine\My -ErrorAction SilentlyContinue |
               Where-Object { $_.Subject -eq 'CN=Samsung CF39 Brightness Custom Filter Test Signing' })
if (-not $thumb -and $testCerts.Count) { $thumb = $testCerts[0].Thumbprint }

Write-Host 'Removing brightness value from the Samsung monitor class key...'
$samsungMonitors = @(Get-PnpDevice -Class Monitor -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'DISPLAY\SAM0D32\*' })
foreach ($mon in $samsungMonitors) {
    try {
        $enumKey = "HKLM:\SYSTEM\CurrentControlSet\Enum\$($mon.InstanceId)"
        $drv = (Get-ItemProperty -LiteralPath $enumKey -Name Driver -ErrorAction Stop).Driver
        if ($drv) {
            $classKey = "HKLM:\SYSTEM\CurrentControlSet\Control\Class\$drv"
            Remove-ItemProperty -LiteralPath $classKey -Name 'BrightnessControl' -ErrorAction SilentlyContinue
            Write-Host "  removed BrightnessControl from $classKey"
        }
    } catch {}
}

Write-Host 'Removing Samsung brightness driver package(s)...'
$drivers = & pnputil.exe /enum-drivers 2>&1 | Out-String
$published = @([regex]::Matches($drivers, '(?is)Published Name:\s+(oem\d+\.inf)\s*\r?\n\s*Original Name:\s+sbppmonfilter\.inf') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
if ($published.Count -eq 0) { Write-Host '  No Samsung brightness driver package was found.' }
foreach ($name in $published) {
    & pnputil.exe /delete-driver $name /uninstall /force 2>&1 | Out-Host
}
if (Get-Service 'SbppMonFilter' -ErrorAction SilentlyContinue) { & sc.exe delete SbppMonFilter | Out-Host }
foreach ($mon in $samsungMonitors) { & pnputil.exe /restart-device $mon.InstanceId 2>&1 | Out-Host }

Write-Host 'Restoring display gamma and removing relay files...'
if (Test-Path -LiteralPath $relayExe) { & $relayExe set 100 | Out-Host }
Remove-Item -Recurse -Force -LiteralPath $installDir -ErrorAction SilentlyContinue
Remove-Item -Recurse -Force -LiteralPath (Join-Path $env:LOCALAPPDATA 'SamsungBrightnessControl') -ErrorAction SilentlyContinue
Remove-Item -Recurse -Force -LiteralPath $Stage -ErrorAction SilentlyContinue

Write-Host 'Removing the local test-signing certificate and extended gamma setting...'
$thumbs = @($thumb, ($testCerts | ForEach-Object { $_.Thumbprint })) | Where-Object { $_ } | Select-Object -Unique
foreach ($t in $thumbs) {
    foreach ($store in 'Root', 'TrustedPublisher') {
        $certPath = "Cert:\LocalMachine\$store\$t"
        if (Test-Path -LiteralPath $certPath) { Remove-Item -LiteralPath $certPath -Force -ErrorAction SilentlyContinue }
    }
    $userPath = "Cert:\CurrentUser\My\$t"
    if (Test-Path -LiteralPath $userPath) { Remove-Item -LiteralPath $userPath -Force -ErrorAction SilentlyContinue }
}
Remove-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ICM' -Name 'GdiIcmGammaRange' -ErrorAction SilentlyContinue

$bcd = & bcdedit.exe /set testsigning off 2>&1 | Out-String
Write-Host $bcd
Write-Host ''
Write-Host 'Uninstall complete. Restart Windows to leave Test Mode and finish removing the driver.'
Write-Host 'If this folder remains, you can delete C:\ProgramData\SamsungBrightnessControl after restarting.'
