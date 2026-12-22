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
# The buttons under the preview: "Compress", then "Other apps".
# The share window says "Try that again" on this server for every program but File
# Explorer, a bare test window included, so its list of apps has to be seen on a PC.
[Ui]::Click(320, 272); [Ui]::Click(953, 655); Start-Sleep 3
if (-not (Test-Path 'C:\Demo\cover.zip')) { Shot 'error'; throw 'Compress made no archive' }
Expand-Archive C:\Demo\cover.zip C:\Unpacked
if ((Get-FileHash C:\Unpacked\cover.jpg).Hash -ne (Get-FileHash C:\Demo\cover.jpg).Hash) { throw 'The archive holds something else' }
[Ui]::Click(805, 655); Start-Sleep 5; Shot '3-share-window'
"After Other apps, in front: $([Ui]::Front())"
Keys '{ESC}'; Remove-Item C:\Demo\cover.zip
# The menu of cover.jpg: its first line opens the file, the second asks which program.
Start-Sleep 2; [Ui]::RightClick(320, 272); Shot '6-open-menu'
[Ui]::Click(380, 331); Start-Sleep 3; Shot '6-open-chooser'; Keys '{ESC}'
$before = @(Get-Process | ForEach-Object Id)
[Ui]::RightClick(320, 272); [Ui]::Click(380, 297); Start-Sleep 6; Shot '6-open-usual'
$new = @(Get-Process | Where-Object { $_.Id -notin $before })
"Opened cover.jpg, now in front: $([Ui]::Front()); started: $($new.ProcessName -join ', ')"
if ([Ui]::Front() -eq 'IngUn Explorer') { throw 'The first line of the menu opened nothing' }
$new | Where-Object MainWindowHandle -ne 0 | Stop-Process -Force -ErrorAction SilentlyContinue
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
