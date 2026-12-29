# Lets the installed app show the window in which other programs choose files,
# and uses it from real ones: 64-bit and 32-bit, Qt, and the browsers.
$ErrorActionPreference = 'Stop'
. $PSScriptRoot\ui.ps1
New-Item -ItemType Directory -Force shots | Out-Null
$exe = "$env:LOCALAPPDATA\Programs\IngUn Explorer\IngUnExplorer.exe"
$dir = 'C:\Demo\Pick'; $out = "$env:TEMP\picked.txt"
New-Item -ItemType Directory -Force "$dir\Sub" | Out-Null
'one' | Set-Content "$dir\report.txt"; 'two' | Set-Content "$dir\second.txt"; 'x' | Set-Content "$dir\image.png"
$bad = @(); $n = 0
function Bad($why) { "::error::$why"; $script:bad += $why; Shot "dialog-bad-$($bad.Count)" }
# Without administrator rights: with them, Windows does not look at a person's own choices.
function Plain($line) {
  $script:n++; $cmd = "$env:PUBLIC\plain$n.cmd"
  "start `"`" $line" | Set-Content $cmd
  runas /trustlevel:0x20000 "cmd /c $cmd" | Out-Null
}
function Pickers { @(Get-CimInstance Win32_Process -Filter "Name='IngUnExplorer.exe'" | Where-Object { $_.CommandLine -like '*--pick*' }) }
function Wait-For($what, $seconds = 30) { $t = [Diagnostics.Stopwatch]::StartNew(); while ($t.Elapsed.TotalSeconds -lt $seconds) { if (& $what) { return $true }; Start-Sleep -Milliseconds 100 }; $false }
function Shown { $front = [Ui]::FrontProcess(); @(Pickers | Where-Object { $_.ProcessId -eq $front }).Count -gt 0 }
# A message of Windows itself came up on one build machine and kept the front for
# minutes: no window that opened then could get there.
$k = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\PushNotifications'
try {
  if (-not (Test-Path $k)) { New-Item $k | Out-Null }
  Set-ItemProperty $k ToastEnabled 0 -Type DWord
  Get-Service WpnUserService* | Restart-Service -Force
} catch { "Windows' messages stay on: $_" }
function Tidy { if ([Ui]::Front() -eq 'New notification') { 'A message of Windows is in front'; Shot "dialog-message-$n"; [Ui]::Click(120, 744) }; Pickers | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }; Start-Sleep 1; ClearScreen; Remove-Item $out -ErrorAction SilentlyContinue }

"UAC: $((Get-ItemProperty HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System).EnableLUA)"
"Portable copy: $((Start-Process build\windows\x64\runner\Release\IngUnExplorer.exe '--dialog-on' -Wait -PassThru).ExitCode) (must refuse)"
Plain "`"$exe`" --dialog-on"
function Servers { foreach ($n in '', 'Wow6432Node\') { foreach ($i in '{DC1C5A9C-E88A-4DDE-A5A1-60F82A20AEF7}', '{C0B4E2F3-BA21-4773-8DBA-335EC946EB8B}') { (Get-ItemProperty "HKCU:\Software\Classes\${n}CLSID\$i\InprocServer32" -ErrorAction SilentlyContinue).'(default)' | Where-Object { $_ } } } }
if (-not (Wait-For { @(Servers).Count -eq 4 } 15)) { Bad "Not switched on: $(Servers)" }
Start-Sleep 3
Servers

function Client($name, $line, $want, [scriptblock]$use, $also = '') {
  Tidy
  $t = [Diagnostics.Stopwatch]::StartNew()
  Plain $line
  if (-not (Wait-For { Shown } 40)) { Bad "${name}: no window of ours; in front: $([Ui]::Front())"; Keys '{ESC}' 1; return }
  $ms = $t.ElapsedMilliseconds
  Start-Sleep 2; Shot "dialog-$name"
  if (-not [Ui]::Maximized()) { Bad "${name}: does not fill the screen" }
  "${name}: in front '$([Ui]::Front())', after $ms ms from the program's start"
  & $use
  if ($want -and -not (Wait-For { Test-Path $out } 15)) { Bad "${name}: no answer"; return }
  if ($want) {
    $got = (Get-Content $out -Raw).Trim()
    if ($got -notlike $want) { Bad "${name}: got '$got', not '$want'" } else { "${name}: $got" }
    if (-not (Wait-For { (Pickers).Count -eq 0 } 5)) { Bad "${name}: the window stayed" }
  }
}
$ps = { param($bits, $kind) "$env:SystemRoot\$bits\WindowsPowerShell\v1.0\powershell.exe -NoProfile -ExecutionPolicy Bypass -File $PSScriptRoot\dialog_client.ps1 $kind $out" }
Client 'open' (& $ps 'System32' 'open') "OK $dir\report.txt 1 enabled True" { Keys 'report' 1; Keys '{ENTER}' }
Client 'open-32' (& $ps 'SysWOW64' 'open') "OK $dir\second.txt 1 enabled True" { Keys 'second' 1; Keys '{ENTER}' }
Client 'save' (& $ps 'System32' 'save') "OK $dir\new.txt 1 enabled True" { Keys '{ENTER}' }
Client 'save-over' (& $ps 'System32' 'save') "OK $dir\report.txt 1 enabled True" { Keys 'report' 1; Keys '{ENTER}'; Shot 'dialog-replace'; Keys '{ENTER}' }
Client 'refuse' (& $ps 'System32' 'refuse') "OK $dir\report.txt 1 asked 2 enabled True" { Keys 'report' 1; Keys '{ENTER}'; if ((Pickers).Count -ne 1) { Bad 'Closed although the program refused' }; Keys '{ENTER}' }
Client 'cancel' (& $ps 'System32' 'open') "Cancel*enabled True" { Keys '{ESC}' }
# The program ends: so does its window.
Client 'gone' (& $ps 'System32' 'open') '' { Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like '*dialog_client.ps1*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }; if (-not (Wait-For { (Pickers).Count -eq 0 } 5)) { Bad 'The window outlived its program' } }

$py = (Get-Command python).Source
& $py -m pip install -q PySide6-Essentials
$qt = { param($kind) "$py $PSScriptRoot\dialog_client.py $kind $out" }
Client 'qt-open' (& $qt 'open') 'C:/Demo/Pick/report.txt' { Keys 'report' 1; Keys '{ENTER}' }
Client 'qt-save' (& $qt 'save') 'C:/Demo/Pick/new.txt' { Keys '{ENTER}'; if ((Pickers).Count) { Keys '{ENTER}' } }
Client 'qt-folder' (& $qt 'folder') 'C:/Demo/Pick/Sub' { Keys 'sub' 1; Keys '{ENTER}' }

@'
<!doctype html><title>Upload</title><body style="margin:0"><input type="file" multiple style="position:fixed;inset:0;width:100vw;height:100vh;font-size:60px" onchange="document.title='GOT '+[...this.files].map(f=>f.name+f.size).join()">
'@ | Set-Content 'C:\Demo\up.html'
$pf = $env:ProgramFiles; $x86 = ${env:ProgramFiles(x86)}
foreach ($b in @(
    @{ n = 'chrome'; l = "`"$pf\Google\Chrome\Application\chrome.exe`" --user-data-dir=$env:TEMP\c1 --no-first-run --no-default-browser-check --start-maximized file:///C:/Demo/up.html" },
    @{ n = 'msedge'; l = "`"$x86\Microsoft\Edge\Application\msedge.exe`" --user-data-dir=$env:TEMP\e1 --no-first-run --start-maximized file:///C:/Demo/up.html" },
    @{ n = 'firefox'; l = "`"$pf\Mozilla Firefox\firefox.exe`" -no-remote -profile $env:TEMP\f1 file:///C:/Demo/up.html" })) {
  Tidy
  New-Item -ItemType Directory -Force "$env:TEMP\f1" | Out-Null
  'user_pref("browser.aboutwelcome.enabled", false); user_pref("datareporting.policy.dataSubmissionEnabled", false); user_pref("browser.shell.checkDefaultBrowser", false); user_pref("termsofuse.bypassNotification", true);' | Set-Content "$env:TEMP\f1\user.js"
  Plain $b.l
  Start-Sleep 12
  (New-Object -ComObject WScript.Shell).AppActivate('Upload') | Out-Null; Start-Sleep 1
  [Ui]::Click(500, 480)
  if (-not (Wait-For { Shown } 20)) { Bad "$($b.n): no window of ours; in front: $([Ui]::Front())" }
  else {
    Start-Sleep 2; Shot "dialog-$($b.n)"
    # The window starts where the browser wants; the whole path is always right.
    [Windows.Forms.Clipboard]::SetText("$dir\report.txt"); Keys '^v' 1; Keys '{ENTER}' 3
    # The program is in front again.
    $title = [Ui]::Front()
    if ($title -like 'GOT report.txt5*') { "$($b.n): $title" } else { Bad "$($b.n): title is '$title'" }
  }
  Get-Process $b.n -ErrorAction SilentlyContinue | Stop-Process -Force
}

# Only to know: the way of asking from before Windows Vista.
Tidy; Plain (& $ps 'System32' 'old')
"Old programs get ours: $(Wait-For { Shown } 12)"; Shot 'dialog-old'; Keys '{ESC}' 2

# Without the app, Windows' own dialog comes.
Tidy
$key = 'HKCU:\Software\IngUn Explorer\Dialog'
Set-ItemProperty $key Exe 'C:\gone\IngUnExplorer.exe'
Plain (& $ps 'System32' 'open'); Start-Sleep 8; Shot 'dialog-fallback'
if ((Pickers).Count) { Bad 'Ours came although it is gone' }
Keys 'report' 1; Keys '{ENTER}'
if (-not (Wait-For { Test-Path $out } 10)) { Bad 'The fallback gave no answer' } else { "fallback: $((Get-Content $out -Raw).Trim())" }
Set-ItemProperty $key Exe $exe

Plain "`"$exe`" --dialog-off"; Start-Sleep 4
if (Servers) { Bad "Left behind: $(Servers)" }
if (Test-Path $key) { Bad 'Settings left behind' }
Tidy; Plain (& $ps 'System32' 'open'); Start-Sleep 8; Shot 'dialog-off'
if ((Pickers).Count) { Bad 'Still ours after switching it off' }
Keys '{ESC}' 2
if ($bad) { throw "$($bad.Count) problems: $($bad -join '; ')" }
