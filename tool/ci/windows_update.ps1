# Lets the installed app find, download and install a new version, as a person
# does: "Later" at first, and "Install now" the next time the app opens.
$ErrorActionPreference = 'Stop'
. $PSScriptRoot\ui.ps1
New-Item -ItemType Directory -Force shots | Out-Null
$dir = "$env:LOCALAPPDATA\Programs\IngUn Explorer"
$app = "$dir\IngUnExplorer.exe"
$so = "$dir\data\app.so"
$new = (Get-FileHash $so).Hash
function Fail($why) {
  Shot 'update-error'
  Get-ChildItem $dir | ForEach-Object Name
  Get-ChildItem $env:APPDATA, $env:LOCALAPPDATA -Recurse -Filter state.json -ErrorAction SilentlyContinue | Where-Object { $_.FullName -match 'updates' } | ForEach-Object { $_.FullName; Get-Content $_.FullName }
  Get-Content server.txt -ErrorAction SilentlyContinue
  throw $why
}
function Open {
  $p = Start-Process $app -PassThru; Start-Sleep 12
  if ($p.HasExited) { Fail 'The app closed' }
  (New-Object -ComObject WScript.Shell).AppActivate($p.Id) | Out-Null
  Start-Sleep 1
  $p
}
$server = Start-Process python 'tool\ci\releases.py', '8123', 'dist\IngUn-Explorer-Setup.exe' -PassThru -RedirectStandardError server.txt
# Python looks up the machine's name before it listens, which can take a while here.
$up = $false
for ($i = 0; $i -lt 60 -and -not $up; $i++) {
  try { $up = (Invoke-WebRequest http://127.0.0.1:8123/releases/download/v9.9.9/SHA256SUMS.txt -TimeoutSec 5).StatusCode -eq 200 } catch { Start-Sleep 1 }
}
if (-not $up) { Fail 'The pretended releases are not there' }
"Pretended releases ready after $i tries"
$env:INGUN_UPDATES = 'http://127.0.0.1:8123'
# So that the new copy can be told from the one it replaces.
[IO.File]::AppendAllText($so, 'old')
$p = Open; Shot 'update-1-found'
Keys '{TAB}' 1; Keys '{TAB}' 1; Keys '{ENTER}' 4; Shot 'update-2-downloading'
$t = [Diagnostics.Stopwatch]::StartNew()
function Waiting { Get-ChildItem $env:APPDATA, $env:LOCALAPPDATA -Recurse -Filter IngUn-Explorer-Setup.exe -ErrorAction SilentlyContinue | Where-Object { $_.FullName -match 'updates' } }
while (-not (Waiting) -and $t.Elapsed.TotalSeconds -lt 60) { Start-Sleep 1 }
Start-Sleep 2; Shot 'update-3-ready'
if (-not (Waiting)) { Fail 'Nothing was downloaded' }
Stop-Process $p; Start-Sleep 2
$p = Open; Shot 'update-4-asks-again'
Keys '{TAB}' 1; Keys '{TAB}' 1; Keys '{ENTER}' 1
$t.Restart()
while (-not $p.HasExited -and $t.Elapsed.TotalSeconds -lt 20) { Start-Sleep -Milliseconds 300 }
if (-not $p.HasExited) { Fail 'The old version did not close' }
Start-Sleep 6; Shot 'update-5-installing'
function Fresh { Get-Process IngUnExplorer -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $app } }
while (-not (Fresh) -and $t.Elapsed.TotalSeconds -lt 90) { Start-Sleep 1 }
if (-not (Fresh)) { Fail 'The new version did not open' }
Start-Sleep 8; Shot 'update-6-opened'
if ((Get-FileHash $so).Hash -ne $new) { Fail 'The files are still the old ones' }
if (@(Get-Process IngUnExplorer, IngUn-Explorer-Setup* -ErrorAction SilentlyContinue).Count -ne 1) { Fail 'The installer is still open' }
Fresh | Stop-Process
Stop-Process $server
$env:INGUN_UPDATES = 'off'
"Updated itself in {0:N0} s" -f $t.Elapsed.TotalSeconds
