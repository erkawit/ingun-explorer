# Starts the built app on a sample folder and saves pictures of the screen.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
New-Item -ItemType Directory -Force shots, C:\Demo\Projects, C:\Demo\Photos, C:\Demo\Documents | Out-Null
1..3 | ForEach-Object { [IO.File]::WriteAllBytes("C:\Demo\Report $_.pdf", (New-Object byte[] (300000 * $_))) }
Set-Content C:\Demo\notes.md "# IngUn Explorer`n- FTP, SMB, IP transfer`n- Two panes" -Encoding utf8
$b = New-Object Drawing.Bitmap 900, 600
$g = [Drawing.Graphics]::FromImage($b); $g.Clear([Drawing.Color]::SteelBlue); $g.FillEllipse([Drawing.Brushes]::Gold, 300, 150, 300, 300)
$b.Save('C:\Demo\cover.jpg', [Drawing.Imaging.ImageFormat]::Jpeg)
foreach ($e in 'pdf', 'docx', 'xlsx', 'pptx') { Copy-Item test\data\a.$e C:\Demo\$e-sample.$e }
. $PSScriptRoot\ui.ps1
$p = Start-Process build\windows\x64\runner\Release\IngUnExplorer.exe 'C:\Demo' -PassThru
Start-Sleep 12
if ($p.HasExited) { throw "The app closed with code $($p.ExitCode)" }
(New-Object -ComObject WScript.Shell).AppActivate($p.Id) | Out-Null
Shot '1-folder'
"In front: $([Ui]::Front())"
if (-not [Ui]::Maximized()) { throw 'The window does not fill the screen' }
function CopyCover { Keys 'cover' 1; Keys '^c' 1; [Windows.Forms.Clipboard]::GetFileDropList() }
"Focus is on: $([Ui]::Focus())"
$files = CopyCover
if (-not $files) {
  Shot 'before-click'
  [Ui]::Click(600, 600)
  "No answer to keys before a click. Focus is now on: $([Ui]::Focus())"
  $files = CopyCover
  if ($files) { throw 'The keyboard works only after a click' }
}
$files = @($files)
Keys '^d'; Keys '%p' 3; Shot '2-two-panes'
if ($files.Count -ne 1 -or $files[0] -ne 'C:\Demo\cover.jpg') { Shot 'error'; throw "Clipboard holds: $files" }
Keys '^v' 3
if (-not (Test-Path 'C:\Demo\cover (2).jpg')) { Shot 'error'; throw 'Paste made no copy' }
Keys '^z' 4
if (Test-Path 'C:\Demo\cover (2).jpg') { Shot 'error'; throw 'Undo left the copy' }
Keys '^f'; Keys 'cover' 4; Shot '3-search'; Keys '{ESC}'
foreach ($e in 'pdf', 'docx', 'xlsx', 'pptx') { Keys $e 1; Keys ' ' 4; Shot "5-$e"; Keys '{ESC}' 1 }
# The menu of cover.jpg: its first line opens the file, the second asks which program.
[Ui]::RightClick(320, 254); Shot '6-open-menu'
[Ui]::Click(416, 129); Start-Sleep 4; Shot '6-open-chooser'; Keys '{ESC}'
[Ui]::RightClick(320, 254); [Ui]::Click(416, 95); Start-Sleep 8; Shot '6-open-usual'
"Opened cover.jpg, now in front: $([Ui]::Front())"
if ([Ui]::Front() -notmatch 'cover') { throw 'The first line of the menu did not open the picture' }
[Ui]::CloseFront(); Start-Sleep 2
(New-Object -ComObject WScript.Shell).AppActivate($p.Id) | Out-Null
# To the Recycle Bin and back, then for good: tick with the keyboard once the wait is over.
# Two letters choose it: the app forgets typed ones after a moment, and a slow machine takes longer over a whole name.
Set-Content C:\Demo\zz-old.txt 'old'; Start-Sleep 5
"Before deleting, in front: $([Ui]::Front())"
Keys 'zz' 2; Shot '7-delete-selected'; Keys '{DEL}'; Shot '7-delete-trash'; Keys '{ENTER}' 4
if (Test-Path C:\Demo\zz-old.txt) { Shot 'error'; throw 'Delete left the file' }
Keys '^z' 4
if (-not (Test-Path C:\Demo\zz-old.txt)) { Shot 'error'; throw 'Undo did not bring the file back from the Recycle Bin' }
Keys 'zz' 2; Keys '+{DEL}' 1; Shot '7-delete-forever'
Keys '{ENTER}' 2
if (-not (Test-Path C:\Demo\zz-old.txt)) { throw 'Enter alone deleted the file for good' }
Keys '+{DEL}' 7; Keys '+{TAB}' 1; Keys ' ' 1; Shot '7-delete-ready'; Keys '{TAB}' 1; Keys '{TAB}' 1; Keys '{ENTER}' 4
if (Test-Path C:\Demo\zz-old.txt) { Shot 'error'; throw 'The permanent delete left the file' }
$log = Get-ChildItem $env:APPDATA, $env:LOCALAPPDATA -Recurse -Filter deletions.jsonl -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $log -or (Get-Content $log.FullName -Raw) -notmatch 'zz-old') { throw 'The permanent delete is not on record' }
# The buttons under the preview: "Compress", then "Other apps".
# The share window says "Try that again" on this server for every program but File
# Explorer, a bare test window included, so its list of apps has to be seen on a PC.
[Ui]::Click(320, 254); [Ui]::Click(971, 673); Start-Sleep 3
if (-not (Test-Path 'C:\Demo\cover.zip')) { Shot 'error'; throw 'Compress made no archive' }
Expand-Archive C:\Demo\cover.zip C:\Unpacked
if ((Get-FileHash C:\Unpacked\cover.jpg).Hash -ne (Get-FileHash C:\Demo\cover.jpg).Hash) { throw 'The archive holds something else' }
[Ui]::Click(820, 673); Start-Sleep 5; Shot '3-share-window'
"After Other apps, in front: $([Ui]::Front())"
Keys '{ESC}'; Remove-Item C:\Demo\cover.zip
$m = Get-Process -Id $p.Id
"Memory: {0:N0} MB" -f ($m.WorkingSet64 / 1MB)
Stop-Process $p
# Once more with Windows set to dark, and Notepad chosen for .md files.
$settings = (Get-ChildItem $env:APPDATA, $env:LOCALAPPDATA -Recurse -Filter ingun.json -ErrorAction SilentlyContinue | Select-Object -First 1).FullName
$j = Get-Content $settings -Raw | ConvertFrom-Json
$j.openWith = @{ md = "$env:WINDIR\System32\notepad.exe" }
[IO.File]::WriteAllText($settings, ($j | ConvertTo-Json -Depth 20))
Set-ItemProperty HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize AppsUseLightTheme 0
$p = Start-Process build\windows\x64\runner\Release\IngUnExplorer.exe 'C:\Demo' -PassThru
Start-Sleep 8
if ($p.HasExited) { throw "The app closed with code $($p.ExitCode)" }
(New-Object -ComObject WScript.Shell).AppActivate($p.Id) | Out-Null
Keys 'cover' 1; Keys '^d'; Shot '4-dark'
Keys 'notes' 1; Keys '{ENTER}' 6; Shot '6-open-chosen'
"Opened notes.md, now in front: $([Ui]::Front())"
if ([Ui]::Front() -notmatch 'notes.*Notepad') { throw 'The chosen program did not open the file' }
Get-Process *notepad* | Stop-Process -Force
Stop-Process $p
# At rest the app must not work, with CloudShare on as well.
$file = Get-ChildItem $env:APPDATA, $env:LOCALAPPDATA -Recurse -Filter ingun.json -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty FullName
foreach ($on in $false, $true) {
  $j = Get-Content $file -Raw | ConvertFrom-Json -AsHashtable
  $j.cloudShare = @{ on = $on; seen = $true }
  $j | ConvertTo-Json -Depth 20 | Set-Content $file -Encoding utf8NoBOM
  $p = Start-Process build\windows\x64\runner\Release\IngUnExplorer.exe 'C:\Demo' -PassThru
  Start-Sleep 25  # names are being indexed at first
  # The list of file names is still being made here for a while, in bursts, so
  # one measurement says little: what never rests is busy in all of them.
  $use = 100.0
  for ($i = 0; $i -lt 6 -and $use -gt 5; $i++) {
    $a = (Get-Process -Id $p.Id).TotalProcessorTime.TotalSeconds; Start-Sleep 15
    $n = Get-Process -Id $p.Id
    $use = [Math]::Min($use, ($n.TotalProcessorTime.TotalSeconds - $a) / 15 * 100)
  }
  "At rest, CloudShare ${on}: {0:N1}% of one processor, {1:N0} MB, listening: {2}" -f $use, ($n.WorkingSet64 / 1MB), @(Get-NetUDPEndpoint -LocalPort 42044 -ErrorAction SilentlyContinue).Count
  Stop-Process $p; Start-Sleep 2
  if ($on -and $use -gt $off + 10) { throw 'CloudShare works while nothing happens' }
  if ($use -gt 65) { throw 'The app works while nothing happens' }
  $off = $use
}
