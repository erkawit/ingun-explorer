# Starts the built app on a sample folder and saves pictures of the screen.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
New-Item -ItemType Directory -Force shots, C:\Demo\Projects, C:\Demo\Photos, C:\Demo\Documents | Out-Null
1..3 | ForEach-Object { [IO.File]::WriteAllBytes("C:\Demo\Report $_.pdf", (New-Object byte[] (300000 * $_))) }
Set-Content C:\Demo\notes.md "# IngUn Explorer`n- FTP, SMB, IP transfer`n- Two panes" -Encoding utf8
$b = New-Object Drawing.Bitmap 900, 600
$g = [Drawing.Graphics]::FromImage($b); $g.Clear([Drawing.Color]::SteelBlue); $g.FillEllipse([Drawing.Brushes]::Gold, 300, 150, 300, 300)
$b.Save('C:\Demo\cover.jpg', [Drawing.Imaging.ImageFormat]::Jpeg)
function Shot($name) {
  $s = [Windows.Forms.Screen]::PrimaryScreen.Bounds
  $i = New-Object Drawing.Bitmap $s.Width, $s.Height
  [Drawing.Graphics]::FromImage($i).CopyFromScreen($s.Location, [Drawing.Point]::Empty, $s.Size)
  $i.Save("$PWD\shots\$name.png")
}
$p = Start-Process build\windows\x64\runner\Release\IngUnExplorer.exe 'C:\Demo' -PassThru
Start-Sleep 12
if ($p.HasExited) { throw "The app closed with code $($p.ExitCode)" }
(New-Object -ComObject WScript.Shell).AppActivate($p.Id) | Out-Null
Shot '1-folder'
function Keys($k, $wait = 2) { [Windows.Forms.SendKeys]::SendWait($k); Start-Sleep $wait }
Keys '^d'; Keys 'cover' 1; Keys '%p' 3; Shot '2-two-panes'
Keys '^c' 1
Shot '2b-after-copy'
[Windows.Forms.Clipboard]::GetDataObject().GetFormats() | Out-Host
[Threading.Thread]::CurrentThread.GetApartmentState() | Out-Host
$files = [Windows.Forms.Clipboard]::GetFileDropList()
if ($files.Count -ne 1 -or $files[0] -ne 'C:\Demo\cover.jpg') { Shot 'error'; throw "Clipboard holds: $files" }
Keys '^v' 3
if (-not (Test-Path 'C:\Demo\cover (2).jpg')) { Shot 'error'; throw 'Paste made no copy' }
Keys '^z' 4
if (Test-Path 'C:\Demo\cover (2).jpg') { Shot 'error'; throw 'Undo left the copy' }
Keys '^f'; Keys 'cover' 3; Shot '3-search'; Keys '{ESC}'
$m = Get-Process -Id $p.Id
"Memory: {0:N0} MB" -f ($m.WorkingSet64 / 1MB)
Stop-Process $p
