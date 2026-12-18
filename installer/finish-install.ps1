#Requires -RunAsAdministrator
<#
Runs once after Windows restarts with Test Signing enabled. Starts from a copy in
C:\ProgramData\SamsungBrightnessControl (the install.ps1 staging directory).

1. Installs the custom SbppMonFilter extension INF on the Samsung CF39 (SAM0D32).
2. Restarts Windows' Display Enhancement Service so the Settings brightness slider appears.
3. Installs and starts the per-user samsung-relay.exe gamma bridge at every logon.
4. Verifies the full path with root\wmi WmiSetBrightness and the real gamma readback.
#>
param([string]$ScheduledTask = '')
$ErrorActionPreference = 'Continue'
$Stage = Split-Path -Parent $MyInvocation.MyCommand.Path
$LogDir = Join-Path $Stage 'logs'
New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
$LogFile = Join-Path $LogDir 'finish-install.log'
$ResultFile = Join-Path $LogDir 'finish-install.result.txt'
$ok = $false

function Log([string]$s = '') {
    $line = ('[{0}] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff'), $s)
    $line | Out-File -FilePath $LogFile -Append -Encoding utf8
    Write-Host $line
}
function Get-Stack([string]$id) {
    try { return @((Get-PnpDeviceProperty -InstanceId $id -KeyName 'DEVPKEY_Device_Stack' -ErrorAction Stop).Data) } catch { return @() }
}
function Get-BrightnessInstance {
    Get-CimInstance -Namespace root/wmi -ClassName WmiMonitorBrightness -ErrorAction SilentlyContinue |
        Where-Object { $_.InstanceName -like 'DISPLAY\SAM0D32*' } | Select-Object -First 1
}
function Get-RelayGammaPercent([string]$exe) {
    try {
        $o = & $exe get 2>&1 | Out-String
        if ($o -match 'display reads (\d+)%') { return [int]$Matches[1] }
        return $null
    } catch { return $null }
}

try {
    '======================================================================' | Out-File -FilePath $LogFile -Append -Encoding utf8
    Log "Samsung CF39 brightness finish-install started. User=$env:USERNAME Admin=$(([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) Session=$([System.Diagnostics.Process]::GetCurrentProcess().SessionId)"
    $opts = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control' -Name SystemStartOptions -ErrorAction SilentlyContinue).SystemStartOptions
    Log "SystemStartOptions: $opts"
    if ($opts -notmatch 'TESTSIGNING') { throw 'Test signing is not active in this boot. Restart after running install.ps1.' }

    $mon = Get-PnpDevice -Class Monitor -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'DISPLAY\SAM0D32\*' } | Select-Object -First 1
    if (-not $mon) { throw 'No compatible Samsung monitor (DISPLAY\SAM0D32\*) is present.' }
    $MonitorId = $mon.InstanceId
    Log "Monitor: $($mon.FriendlyName) [$MonitorId]"

    $icm = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ICM'
    New-Item -Path $icm -Force | Out-Null
    New-ItemProperty -Path $icm -Name 'GdiIcmGammaRange' -PropertyType DWord -Value 256 -Force | Out-Null
    Log "GdiIcmGammaRange=$((Get-ItemProperty -Path $icm -Name GdiIcmGammaRange).GdiIcmGammaRange)"

    # --- Relay: per-user program + scheduled task at logon ---------------------
    $installDir = Join-Path $env:LOCALAPPDATA 'Programs\SamsungBrightnessControl'
    New-Item -ItemType Directory -Path $installDir -Force | Out-Null
    $relayExe = Join-Path $installDir 'samsung-relay.exe'
    Copy-Item (Join-Path $Stage 'bin\samsung-relay.exe') $relayExe -Force
    Log "Relay installed: $relayExe ($((Get-Item $relayExe).Length) bytes)"
    $relayTask = 'SamsungBrightnessRelay'
    $user = "$env:USERDOMAIN\$env:USERNAME"
    $act = New-ScheduledTaskAction -Execute $relayExe -Argument 'run' -WorkingDirectory $installDir
    $trg = New-ScheduledTaskTrigger -AtLogOn -User $user
    $prin = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
    $set = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 3 -RestartInterval ([TimeSpan]::FromMinutes(1)) -StartWhenAvailable
    $relayTaskObj = New-ScheduledTask -Action $act -Trigger $trg -Principal $prin -Settings $set -Description 'Samsung C27F390 brightness relay: applies Windows brightness to the display gamma ramp.'
    Register-ScheduledTask -TaskName $relayTask -InputObject $relayTaskObj -Force | Out-Null
    Log "Relay task '$relayTask' registered for $user (Limited)."

    # --- Driver: add/install the extension INF ---------------------------------
    $inf = Join-Path $Stage 'driver\SbppMonFilter.inf'
    Log 'Installing driver package with pnputil /add-driver /install ...'
    $pn = & pnputil.exe /add-driver $inf /install 2>&1 | Out-String
    $rc = $LASTEXITCODE
    Log "pnputil exit=$rc`n$pn"
    if ($rc -notin 0, 3010) { throw "pnputil failed ($rc)" }

    $stack = Get-Stack $MonitorId
    if (-not ($stack -contains '\Driver\SbppMonFilter')) {
        Log "Filter not yet in stack: $($stack -join ' -> '); restarting monitor device..."
        & pnputil.exe /restart-device $MonitorId 2>&1 | ForEach-Object { Log $_ }
        Start-Sleep -Seconds 5
        $stack = Get-Stack $MonitorId
    }
    Log "Monitor stack: $($stack -join ' -> ')"
    if (-not ($stack -contains '\Driver\SbppMonFilter')) { throw 'SbppMonFilter is not in the Samsung monitor stack.' }
    $dev = Get-PnpDevice -InstanceId $MonitorId -ErrorAction SilentlyContinue
    Log "Monitor status=$($dev.Status) problem=$($dev.Problem)"

    # --- Restart Display Enhancement Service -----------------------------------
    try { Restart-Service DisplayEnhancementService -Force -ErrorAction Stop; Log 'DisplayEnhancementService restarted.' }
    catch { Log "DisplayEnhancementService restart error: $($_.Exception.Message)" }
    Start-Sleep -Seconds 2
    Log "DES status: $((Get-Service DisplayEnhancementService -ErrorAction SilentlyContinue).Status)"

    # --- Wait for Windows to publish the brightness WMI instances ---------------
    $b = $null
    for ($i = 0; $i -lt 40; $i++) {
        $b = Get-BrightnessInstance
        if ($b) { break }
        if ($i -in 8, 18) { try { Restart-Service DisplayEnhancementService -Force -ErrorAction Stop } catch {} }
        Start-Sleep -Milliseconds 500
    }
    if (-not $b) { throw 'Windows did not publish WmiMonitorBrightness for DISPLAY\SAM0D32.' }
    Log "WmiMonitorBrightness instance=$($b.InstanceName) current=$($b.CurrentBrightness) levels=$($b.Levels -join ',')"
    $methods = Get-CimInstance -Namespace root/wmi -ClassName WmiMonitorBrightnessMethods -ErrorAction SilentlyContinue | Where-Object { $_.InstanceName -like 'DISPLAY\SAM0D32*' } | Select-Object -First 1
    if (-not $methods) { throw 'Windows did not publish WmiMonitorBrightnessMethods.' }
    Log "WmiMonitorBrightnessMethods instance=$($methods.InstanceName)"

    # --- Start relay through its limited-privilege scheduled task --------------
    Start-ScheduledTask -TaskName $relayTask
    Start-Sleep -Seconds 2
    $connected = $false
    for ($i = 0; $i -lt 30; $i++) {
        $p = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\SbppMonFilter\Parameters' -ErrorAction SilentlyContinue
        if ($p -and $p.ClientConnected) { $connected = $true; break }
        Start-Sleep -Milliseconds 500
    }
    Log "Relay connected to driver: $connected"
    $relayLog = Join-Path $env:LOCALAPPDATA 'SamsungBrightnessControl\relay.log'
    if (Test-Path $relayLog) { Log "Relay log tail:`n$((Get-Content $relayLog -Tail 20 -ErrorAction SilentlyContinue) -join "`n")" }

    # --- End-to-end verification: Windows WMI -> driver -> relay -> gamma ramp -
    $allGood = $true
    foreach ($want in @(80, 30, 0, 100)) {
        $m = Get-CimInstance -Namespace root/wmi -ClassName WmiMonitorBrightnessMethods -ErrorAction SilentlyContinue | Where-Object { $_.InstanceName -like 'DISPLAY\SAM0D32*' } | Select-Object -First 1
        try {
            Invoke-CimMethod -InputObject $m -MethodName WmiSetBrightness -Arguments @{ Timeout = [uint32]0; Brightness = [byte]$want } -ErrorAction Stop | Out-Null
        } catch { Log "WmiSetBrightness($want) ERROR: $($_.Exception.Message)"; $allGood = $false; continue }
        $got = $null; $wmiNow = $null
        for ($i = 0; $i -lt 12; $i++) {
            Start-Sleep -Milliseconds 300
            $got = Get-RelayGammaPercent $relayExe
            $bNow = Get-BrightnessInstance
            if ($bNow) { $wmiNow = [int]$bNow.CurrentBrightness }
            if ($got -eq $want) { break }
        }
        $match = ($got -eq $want)
        if (-not $match) { $allGood = $false }
        Log ("VERIFY set {0,3}% -> WMI reports {1}% ; actual display gamma {2}% ; {3}" -f $want, $wmiNow, $got, $(if ($match) { 'PASS' } else { 'FAIL' }))
    }
    Log "End-to-end verification: $(if ($allGood) { 'PASS' } else { 'FAIL' })"
    if (Test-Path $relayLog) { Log "Relay log tail after test:`n$((Get-Content $relayLog -Tail 30 -ErrorAction SilentlyContinue) -join "`n")" }
    $ok = $allGood
    if (-not $allGood) { throw 'One or more brightness round-trips failed; see VERIFY lines above.' }

    Log 'FINISH-INSTALL SUCCESS: Windows brightness slider is backed by the custom driver and relay.'
    if ($ScheduledTask) {
        try { Unregister-ScheduledTask -TaskName $ScheduledTask -Confirm:$false -ErrorAction Stop; Log "Removed one-shot task $ScheduledTask" } catch { Log "Task self-removal note: $($_.Exception.Message)" }
    }
} catch {
    Log "FINISH-INSTALL ERROR: $($_.Exception.Message)"
    Log ($_ | Out-String)
} finally {
    $summary = @(
        "RESULT=$(if ($ok) { 'SUCCESS' } else { 'FAILED' })",
        "TIME=$(Get-Date -Format o)",
        "LOG=$LogFile"
    )
    $summary | Out-File -FilePath $ResultFile -Encoding utf8
}
if (-not $ok) { exit 1 }
