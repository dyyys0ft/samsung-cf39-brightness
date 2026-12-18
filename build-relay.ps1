# Builds bin\samsung-relay.exe (the user-mode gamma relay) with Visual Studio 2022 C++ tools.
# Not needed for a normal install: a prebuilt relay is included in bin\samsung-relay.exe.
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot

$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
$vs = if (Test-Path $vswhere) { & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath }
if (-not $vs) { throw 'Visual Studio C++ tools not found.' }
$vcvars = Join-Path $vs 'VC\Auxiliary\Build\vcvars64.bat'

New-Item -ItemType Directory -Force -Path (Join-Path $root 'bin'), (Join-Path $root 'obj') | Out-Null

# /W4 /WX: warnings are errors. /MT: no runtime DLLs to install alongside it.
$rc = 'rc /nologo /fo obj\relay.res relay\relay.rc'
$cl = 'cl /nologo /utf-8 /DUNICODE /D_UNICODE /std:c++20 /EHsc /O2 /MT /W4 /WX /Iinclude ' +
      '/DSDB_COMMIT=local /Foobj\ /Febin\samsung-relay.exe relay\relay.cpp obj\relay.res ' +
      '/link /SUBSYSTEM:WINDOWS /MANIFEST:EMBED dxva2.lib'
cmd /c "`"$vcvars`" >nul 2>&1 && cd /d `"$root`" && $rc && $cl"
if ($LASTEXITCODE -ne 0) { throw "Build failed ($LASTEXITCODE)." }
Get-Item (Join-Path $root 'bin\samsung-relay.exe') | Select-Object Name, Length, LastWriteTime
