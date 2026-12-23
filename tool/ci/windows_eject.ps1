# Ejects a disc image and disconnects a network drive, with a file open and
# without, then looks at both in the app. GitHub has no USB disk to try.
$ErrorActionPreference = 'Stop'
. $PSScriptRoot\ui.ps1
$vs = & "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -property installationPath
$out = "$env:RUNNER_TEMP\eject_check"
cmd /c "`"$vs\VC\Auxiliary\Build\vcvars64.bat`" && cl /nologo /EHsc /std:c++17 /W4 /WX /DUNICODE /D_UNICODE /DNOMINMAX /Fe$out.exe /Fo$out.obj tool\ci\eject_check.cpp cfgmgr32.lib mpr.lib shell32.lib user32.lib"
if ($LASTEXITCODE) { throw 'The check did not build' }
function Check { $r = & "$out.exe" @args; Write-Host "$args -> $($r -join ' | ')"; $r }
function Expect($want, $got) { if ("$got" -ne $want) { throw "Expected $want, got $got" } }
New-Item -ItemType Directory -Force C:\Disc | Out-Null
Set-Content C:\Disc\hello.txt 'hello'
& "$env:WINDIR\System32\tar.exe" --format iso9660 -cf C:\disc.iso -C C:\Disc .
function Insert { (Mount-DiskImage C:\disc.iso -PassThru | Get-Volume).DriveLetter }
function MapZ { net use Z: '\\localhost\C$' /persistent:yes | Out-Null; if ($LASTEXITCODE) { throw 'No network drive' } }
$x = Insert; MapZ
$all = Check drives
if (-not ($all -match '^C external=0 .*device=\S+')) { throw 'The system disk is wrong' }
if (-not ($all -match "^$x external=1")) { throw 'The disc is not seen as one' }
if (-not ($all -match '^Z external=0 .*remote=\\\\localhost\\C\$')) { throw 'The network drive is not seen as one' }
foreach ($t in @("${x}:\hello.txt", 'eject', $x), @('Z:\Disc\hello.txt', 'disconnect', 'Z')) {
  $f = [IO.File]::OpenRead($t[0])
  Expect 'busy' (Check $t[1] $t[2])
  $f.Close()
  Expect 'ok' (Check $t[1] $t[2])
  if (Test-Path $t[0]) { throw "$($t[0]) is still there" }
}
if (Test-Path HKCU:\Network\Z) { throw 'Windows would connect the drive again' }
if ((Check eject C) -eq 'ok') { throw 'Ejected the system disk' }
$x = Insert; MapZ
$p = Start-Process build\windows\x64\runner\Release\IngUnExplorer.exe "${x}:\" -WorkingDirectory "${x}:\" -PassThru
Start-Sleep 12
(New-Object -ComObject WScript.Shell).AppActivate($p.Id) | Out-Null
Shot '8-drives'
if ($p.HasExited) { throw 'The app closed' }
Stop-Process $p
Dismount-DiskImage C:\disc.iso | Out-Null; net use Z: /delete /y | Out-Null
