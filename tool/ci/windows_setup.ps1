# Uses the installer as a person does, then again over the installed copy.
$ErrorActionPreference = 'Stop'
. $PSScriptRoot\ui.ps1
New-Item -ItemType Directory -Force shots | Out-Null
$app = "$env:LOCALAPPDATA\Programs\IngUn Explorer\IngUnExplorer.exe"
$theme = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
function Fail($why) { Shot 'setup-error'; Get-ChildItem $env:TEMP -Recurse -Filter '*.txt' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName }; throw $why }
function Screen { Get-Process IngUnExplorer -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1 }
function Setup($name, $light) {
  Set-ItemProperty $theme AppsUseLightTheme $light
  $setup = Start-Process dist\IngUn-Explorer-Setup.exe -PassThru
  $t = [Diagnostics.Stopwatch]::StartNew()
  while (-not (Screen) -and $t.Elapsed.TotalSeconds -lt 40) { Start-Sleep -Milliseconds 200 }
  $ui = Screen
  if (-not $ui) { Fail 'The installer did not appear' }
  "Installer on screen after {0:N1} s, from {1}" -f $t.Elapsed.TotalSeconds, $ui.Path
  if ($ui.Path -eq $app) { Fail 'That is the installed app, not the installer' }
  Start-Sleep 5
  (New-Object -ComObject WScript.Shell).AppActivate($ui.Id) | Out-Null
  Start-Sleep 1; Shot "$name-1-welcome"
  [Ui]::Press(0, 13)
  Start-Sleep -Milliseconds 1200; Shot "$name-2-installing"
  Start-Sleep 14; Shot "$name-3-done"
  if (-not (Test-Path $app)) { Fail 'Nothing was installed' }
  $lnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'IngUn Explorer.lnk'
  if (-not (Test-Path $lnk)) { Fail 'No shortcut on the desktop' }
  [Ui]::Press(0, 13); Start-Sleep 7
  $p = Get-Process IngUnExplorer -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $app }
  if (-not $p) { Fail 'The installed app did not open' }
  if (-not $setup.HasExited) { Fail 'The installer is still running' }
  Shot "$name-4-opened"
  $p | Stop-Process
  Start-Sleep 1
}
Setup 'setup' 1
Setup 'setup-dark' 0
Set-ItemProperty $theme AppsUseLightTheme 1
