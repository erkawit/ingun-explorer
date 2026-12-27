# Lets the installed app open folders, checks that it does, then uninstalls it
# and checks that File Explorer has them back.
$ErrorActionPreference = 'Stop'
. $PSScriptRoot\ui.ps1
$dir = "$env:LOCALAPPDATA\Programs\IngUn Explorer"
$exe = "$dir\IngUnExplorer.exe"
function Running { @(Get-Process IngUnExplorer -ErrorAction SilentlyContinue).Count }
function Shells { foreach ($k in 'Directory', 'Drive') { (Get-ItemProperty "HKCU:\Software\Classes\$k\shell" -ErrorAction SilentlyContinue).'(default)' | Where-Object { $_ } } }
function Fail($why) { Shot 'error'; throw $why }
function Switch-Default($how) { if ((Start-Process $exe "--default-$how" -Wait -PassThru).ExitCode) { Fail "Could not switch $how" } }

# The portable copy must refuse.
if ((Start-Process build\windows\x64\runner\Release\IngUnExplorer.exe '--default-on' -Wait -PassThru).ExitCode -eq 0) { Fail 'The portable copy became the default' }
if (Shells) { Fail 'The portable copy left something behind' }

# Another program's choice comes back afterwards.
New-Item HKCU:\Software\Classes\Drive\shell -Force -Value 'other' | Out-Null
Switch-Default on; Switch-Default on; Switch-Default off
if ("$(Shells)".Trim() -ne 'other') { Fail "Not put back: $(Shells)" }
Remove-Item HKCU:\Software\Classes\Drive -Recurse

Switch-Default on
Start-Process 'C:\Demo'; Start-Sleep 10
if ((Running) -ne 1) { Fail "A folder opened $(Running) windows" }
Shot '8-default-folder'
if (-not [Ui]::Maximized()) { Fail 'The folder does not fill the screen' }
[Ui]::Restore(); Start-Sleep 1
if ([Ui]::Maximized()) { Fail 'The window cannot be made smaller' }
Shot '8-default-smaller'
Start-Process 'C:\'; Start-Sleep 4
if ((Running) -ne 1) { Fail "A drive opened $(Running) windows" }
Shot '8-default-drive'
if (-not [Ui]::Maximized()) { Fail 'The drive does not fill the screen' }
Get-Process IngUnExplorer | Stop-Process; Start-Sleep 1
[Ui]::Press(0x5B, 0x45); Start-Sleep 10; Shot '8-default-win-e'
"Win+E started $(Running) window(s); in front: $([Ui]::Front())"
if ((Running) -ne 1) { Fail 'Win+E did not open the app' }
if (-not [Ui]::Maximized()) { Fail 'Win+E does not fill the screen' }
Get-Process IngUnExplorer | Stop-Process

# The uninstaller also has to give the file dialogs back.
$dialog = 'HKCU:\Software\Classes\CLSID\{DC1C5A9C-E88A-4DDE-A5A1-60F82A20AEF7}'
"start `"`" `"$exe`" --dialog-on" | Set-Content "$env:PUBLIC\on.cmd"; runas /trustlevel:0x20000 "cmd /c $env:PUBLIC\on.cmd" | Out-Null; Start-Sleep 6
if (-not (Test-Path $dialog)) { Fail 'The file dialog was not switched on' }
Start-Process "$dir\unins000.exe" '/VERYSILENT /SUPPRESSMSGBOXES' -Wait
for ($i = 0; (Test-Path $exe) -and $i -lt 30; $i++) { Start-Sleep 1 }
if (Test-Path $exe) { Fail 'Not uninstalled' }
if (Shells) { Fail "Left behind: $(Shells)" }
if (Test-Path 'HKCU:\Software\Classes\CLSID\{52205fd8-5dfb-447d-801a-d0b52f2e83e1}') { Fail 'Win+E was left behind' }
if (Test-Path $dialog) { Fail 'The file dialog was left behind' }
Start-Process 'C:\Demo'; Start-Sleep 6; Shot '8-default-uninstalled'
"After uninstalling, in front: $([Ui]::Front())"
if ([Ui]::Front() -notlike '*Demo*') { Fail 'The folder did not open in File Explorer' }

# The same for a copy that is installed for everyone on the computer.
$dir = "$env:ProgramFiles\IngUn Explorer"; $exe = "$dir\IngUnExplorer.exe"
Start-Process dist\IngUn-Explorer-Setup.exe '/VERYSILENT /SUPPRESSMSGBOXES /ALLUSERS' -Wait
if (-not (Test-Path $exe)) { Fail 'Not installed for everyone' }
Switch-Default on
if ("$(Shells)" -ne 'IngUnExplorer IngUnExplorer') { Fail "Not the default when installed for everyone: $(Shells)" }
Start-Process $exe; Start-Sleep 8; Shot '8-everyone'; Get-Process IngUnExplorer | Stop-Process
Start-Process "$dir\unins000.exe" '/VERYSILENT /SUPPRESSMSGBOXES' -Wait
for ($i = 0; (Test-Path $exe) -and $i -lt 30; $i++) { Start-Sleep 1 }
if (Shells) { Fail "Left behind by the copy for everyone: $(Shells)" }
