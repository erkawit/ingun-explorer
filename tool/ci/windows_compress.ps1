# Hands files from the right-click menu to the installed IngUn Compress.
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force shots, C:\Demo | Out-Null
Set-Content 'C:\Demo\a b.txt' 'one'; Set-Content C:\Demo\c.txt 'two'
Compress-Archive C:\Demo\c.txt C:\Demo\d.zip
. $PSScriptRoot\ui.ps1
$p = Start-Process build\windows\x64\runner\Release\IngUnExplorer.exe 'C:\Demo' -PassThru
Start-Sleep 12
# The menu's line is the twelfth for one file; $line counts in the menu behind it.
function Send($y, $down, $line, $name) {
  (New-Object -ComObject WScript.Shell).AppActivate($p.Id) | Out-Null; Start-Sleep 1
  [Ui]::RightClick(320, $y); 1..$down | ForEach-Object { Keys '{DOWN}' 0 }; Shot "$name-menu"
  Keys '{ENTER}' 2; Shot "$name-choices"
  1..$line | ForEach-Object { Keys '{DOWN}' 0 }; Keys '{ENTER}' 10; Shot $name
}
function Asked { (Get-CimInstance Win32_Process -Filter "Name='IngUnCompress.exe'").CommandLine }
Send 176 12 1 'missing'
if (Asked) { throw 'Something started without IngUn Compress' }
Keys '{ESC}'
Start-Process other\dist\IngUn-Compress-Setup.exe '/VERYSILENT /SUPPRESSMSGBOXES' -Wait
Get-Process IngUnCompress -ErrorAction SilentlyContinue | Stop-Process
function Check($want) {
  $c = Asked; "Started with: $c"
  if (-not $c -or $c -notlike "*IngUnCompress.exe* $want") { throw "Not started with $want" }
  Stop-Process -Name IngUnCompress; Start-Sleep 2
}
Send 176 12 1 'compress'; Check '--compress "C:\Demo\a b.txt"'
Send 176 12 2 'open'; Check '"C:\Demo\a b.txt"'
Send 240 12 1 'compress-archive'; Check '--compress C:\Demo\d.zip'
Send 240 12 2 'extract'; Check 'C:\Demo\d.zip'
# Several at once. Without the lines for a single file, it is the ninth.
(New-Object -ComObject WScript.Shell).AppActivate($p.Id) | Out-Null; Start-Sleep 1; Keys '^a' 1
Send 176 9 1 'compress-several'; Check '--compress "C:\Demo\a b.txt" C:\Demo\c.txt C:\Demo\d.zip'
Stop-Process $p
