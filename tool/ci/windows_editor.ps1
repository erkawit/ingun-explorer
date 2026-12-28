# Opens and creates files with the installed IngUn Text Editor.
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force shots, C:\Demo | Out-Null
Set-Content 'C:\Demo\a b.txt' 'Hello from IngUn Explorer'
. $PSScriptRoot\ui.ps1
$exe = 'build\windows\x64\runner\Release\IngUnExplorer.exe'
function Fail($why) { Shot 'error'; throw $why }
# A first run writes the settings, which the switch is then added to.
$p = Start-Process $exe 'C:\Demo' -PassThru; Start-Sleep 12
(New-Object -ComObject WScript.Shell).AppActivate($p.Id) | Out-Null
Keys '^d' 3; Stop-Process $p; Start-Sleep 2
$set = Get-ChildItem $env:APPDATA, $env:LOCALAPPDATA -Recurse -Filter ingun.json -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $set) { Fail 'No settings were saved' }
$j = Get-Content $set.FullName -Raw -Encoding utf8 | ConvertFrom-Json
$j.textEditor = $true; $j.language = 'th'
foreach ($w in $j.workspaces) { foreach ($t in $w.tabs) { $t.dual = $false } }
[IO.File]::WriteAllText($set.FullName, ($j | ConvertTo-Json -Depth 20))
Start-Process editor-setup.exe '/S' -Wait
Get-Process 'IngUn Text Editor' -ErrorAction SilentlyContinue | Stop-Process
$p = Start-Process $exe 'C:\Demo' -PassThru; Start-Sleep 12
function Front { (New-Object -ComObject WScript.Shell).AppActivate($p.Id) | Out-Null; Start-Sleep 1 }
function Asked($name) {
  $c = (Get-CimInstance Win32_Process -Filter "Name='IngUn Text Editor.exe'").CommandLine | Where-Object { $_ -like "*$name*" }
  if (-not $c) { Fail "The editor was not started with $name" }
  "Started with: $c"
}
Front; [Ui]::RightClick(320, 176); Shot '1-file-menu'
Keys '{DOWN}' 0; Keys '{ENTER}' 15; Shot '2-opened'; Asked 'a b.txt'
# An empty part of the folder: the third line, after paste and new folder, creates a file; Python is the eighth kind.
Front; [Ui]::RightClick(500, 500); Shot '3-folder-menu'
1..3 | ForEach-Object { Keys '{DOWN}' 0 }; Keys '{ENTER}' 2; Shot '4-kinds'
1..8 | ForEach-Object { Keys '{DOWN}' 0 }; Keys '{ENTER}' 2; Keys 'hello' 1; Shot '5-name'; Keys '{ENTER}' 10
Shot '6-created'
if (-not (Test-Path C:\Demo\hello.py)) { Fail 'hello.py was not created' }
"In front: $([Ui]::Front())"
if ([Ui]::Front() -notmatch 'hello\.py|IngUn Text Editor') { Fail 'The editor is not in front' }
# Typing and saving there reaches the file. The editor waits for a click before it takes keys.
[Ui]::Click(700, 400)
Keys 'x=1' 1; Keys '^s' 3; Shot '7-saved'
if ((Get-Item C:\Demo\hello.py).Length -eq 0) { Fail 'The editor did not save hello.py' }
Front; Shot '8-folder'
Stop-Process $p
