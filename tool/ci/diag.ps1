New-Item -ItemType Directory -Force shots, C:\Demo | Out-Null
Set-Content C:\Demo\notes.md "hello"
. $PSScriptRoot\ui.ps1
$log = 'C:\Users\Public\share.log'
$exe = (Get-ChildItem build\windows -Recurse -Filter ctl.exe | Select-Object -First 1).FullName
function Try-It($name) {
  Start-Sleep 4; [Ui]::Click(400, 300); Start-Sleep 9; Shot $name
  $name; Get-Content $log -ErrorAction Ignore; Remove-Item $log -ErrorAction Ignore
  Get-CimInstance Win32_Process -Filter "Name='ctl.exe'" | ForEach-Object { "parent $((Get-Process -Id $_.ParentProcessId -ErrorAction Ignore).Name)" }
  Get-Process ctl -ErrorAction Ignore | Stop-Process; Start-Sleep 2
}
whoami /groups | Select-String 'Label'
$env:INGUN_V = '256'; Start-Process $exe; Try-It 'shell-id'
$env:INGUN_V = '0'
explorer.exe $exe; Try-It 'by-explorer'
Start-Process $exe link; Start-Sleep 5
Set-Content C:\Demo\identity 1
explorer.exe "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\ctl.lnk"; Try-It 'by-shortcut'
Get-WinEvent -FilterHashtable @{LogName='Application','Microsoft-Windows-TWinUI/Operational'; StartTime=(Get-Date).AddMinutes(-3); Level=1,2,3} -ErrorAction Ignore | Select-Object -First 12 | Format-List TimeCreated, ProviderName, Message | Out-String
exit 0
