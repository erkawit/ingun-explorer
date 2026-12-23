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
function Insert {
  Write-Host "The disc is attached: $((Get-DiskImage C:\disc.iso).Attached)"
  Dismount-DiskImage C:\disc.iso -ErrorAction SilentlyContinue | Out-Null
  Mount-DiskImage C:\disc.iso | Out-Null
  # The letter comes a moment before the files.
  foreach ($i in 1..40) {
    $l = (Get-DiskImage C:\disc.iso | Get-Volume -ErrorAction SilentlyContinue).DriveLetter
    if ($l -and [IO.File]::Exists("${l}:\hello.txt")) { Write-Host "The disc is ${l}:"; return $l }
    Start-Sleep -Milliseconds 500
  }
  throw 'The disc did not appear'
}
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
# The same with the buttons in the sidebar, while the app itself shows the disc
# and was started inside it. Without settings there are two tabs, so the disc is
# the third drive and the network drive comes after it. The empty list of pins is above.
Get-ChildItem $env:APPDATA, $env:LOCALAPPDATA -Recurse -Filter ingun.json -ErrorAction SilentlyContinue | Remove-Item
$x = Insert; MapZ
$start = New-Object Diagnostics.ProcessStartInfo "$PWD\build\windows\x64\runner\Release\IngUnExplorer.exe", "${x}:\"
$start.WorkingDirectory = "${x}:\"
$start.UseShellExecute = $false
$p = [Diagnostics.Process]::Start($start)
Start-Sleep 12
(New-Object -ComObject WScript.Shell).AppActivate($p.Id) | Out-Null
Shot '8-drives'
function Gone($path) { -not [IO.Directory]::Exists($path) }
[Ui]::Click(222, 595); Start-Sleep 5; Shot '8-ejected'
if (-not (Gone "${x}:\")) { throw 'The button did not eject the disc' }
[Ui]::Click(222, 595); Start-Sleep 2; Shot '8-disconnect-ask'
if (Gone 'Z:\') { throw 'The network drive went without a question' }
Keys '{ENTER}' 4; Shot '8-disconnected'
if (-not (Gone 'Z:\')) { throw 'The button did not disconnect the network drive' }
if ($p.HasExited) { throw 'The app closed' }
Stop-Process $p
