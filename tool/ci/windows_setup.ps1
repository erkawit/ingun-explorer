# Uses the installer as a person does, then again over the installed copy.
$ErrorActionPreference = 'Stop'
. $PSScriptRoot\ui.ps1
New-Item -ItemType Directory -Force shots | Out-Null
$app = "$env:LOCALAPPDATA\Programs\IngUn Explorer\IngUnExplorer.exe"
$theme = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
function Fail($why) { Shot 'setup-error'; Get-ChildItem $env:TEMP -Recurse -Filter '*.txt' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName }; throw $why }
function Screen { Get-Process IngUnExplorer -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 -and $_.Path -ne $app } | Select-Object -First 1 }
function Same($where) {
  foreach ($f in 'IngUnExplorer.exe', 'flutter_windows.dll', 'data\app.so') {
    if ((Get-FileHash "$PWD\build\windows\x64\runner\Release\$f").Hash -ne (Get-FileHash (Join-Path (Split-Path $app) $f)).Hash) { return $false }
  }
  $true
}
function Setup($name, $light, $wait = 14) {
  Set-ItemProperty $theme AppsUseLightTheme $light
  $setup = Start-Process dist\IngUn-Explorer-Setup.exe -PassThru
  $t = [Diagnostics.Stopwatch]::StartNew()
  while (-not (Screen) -and $t.Elapsed.TotalSeconds -lt 40) { Start-Sleep -Milliseconds 200 }
  $ui = Screen
  if (-not $ui) { Fail 'The installer did not appear' }
  "Installer on screen after {0:N1} s, from {1}" -f $t.Elapsed.TotalSeconds, $ui.Path
  Start-Sleep 5
  (New-Object -ComObject WScript.Shell).AppActivate($ui.Id) | Out-Null
  Start-Sleep 1; Shot "$name-1-welcome"
  [Ui]::Press(0, 13)
  Start-Sleep -Milliseconds 1200; Shot "$name-2-installing"
  Start-Sleep $wait; Shot "$name-3-done"
  if (-not (Test-Path $app)) { Fail 'Nothing was installed' }
  $lnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'IngUn Explorer.lnk'
  if (-not (Test-Path $lnk)) { Fail 'No shortcut on the desktop' }
  [Ui]::Press(0, 13); Start-Sleep 7
  $p = Get-Process IngUnExplorer -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $app }
  if (-not $p) { Fail 'The installed app did not open' }
  if (-not $setup.HasExited) { Fail 'The installer is still running' }
  Shot "$name-4-opened"
  if (-not (Same)) { Fail 'The installed files are not the new ones' }
  $p | Stop-Process
  Start-Sleep 1
}
Setup 'setup' 1
Setup 'setup-dark' 0
Set-ItemProperty $theme AppsUseLightTheme 1
# Over the last published version, while that is still open.
$old = "$env:RUNNER_TEMP\old-setup.exe"
Invoke-WebRequest https://github.com/erkawit/ingun-explorer/releases/download/v1.2.0/IngUn-Explorer-Setup.exe -OutFile $old
Start-Process $old '/VERYSILENT /SUPPRESSMSGBOXES' -Wait
if (Same) { Fail 'The old version did not get installed' }
$running = Start-Process $app -PassThru; Start-Sleep 8
Setup 'setup-over-old' 1 60
if (-not $running.HasExited) { Fail 'The old version is still open' }
# Over a copy with the same version number and other contents, open as well.
foreach ($f in $app, (Join-Path (Split-Path $app) 'data\app.so')) { [IO.File]::AppendAllText($f, 'old') }
if (Same) { Fail 'The changed copy looks the same' }
$running = Start-Process $app -PassThru; Start-Sleep 8
if ($running.HasExited) { Fail 'The changed copy did not start' }
Setup 'setup-over-same' 1 30
if (-not $running.HasExited) { Fail 'The changed copy is still open' }
'Replaced both an older and an equal version while it was open'
