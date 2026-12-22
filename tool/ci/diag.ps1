New-Item -ItemType Directory -Force shots, C:\Demo | Out-Null
Set-Content C:\Demo\notes.md "hello"
. $PSScriptRoot\ui.ps1
Get-ComputerInfo OsName, OsVersion | Out-String
$dir = "$PWD\build\windows\x64\runner\Release"
$log = 'C:\Users\Public\share.log'
$first = $true
foreach ($v in 0, 256) {
  $env:INGUN_V = "$v"
  $c = Get-ChildItem build\windows -Recurse -Filter ctl.exe | Select-Object -First 1
  $p = Start-Process $c.FullName -PassThru; Start-Sleep 3
  [Ui]::Click(400, 300); Start-Sleep 8; Shot "ctl$v"
  "ctl $v"; Get-Content $log -ErrorAction Ignore; Remove-Item $log -ErrorAction Ignore
  Stop-Process $p; Start-Sleep 2
  $p = Start-Process $dir\IngUnExplorer.exe C:\Demo -PassThru; Start-Sleep 9
  (New-Object -ComObject WScript.Shell).AppActivate($p.Id) | Out-Null
  [Ui]::Click(400, 176); if ($first) { Keys '%p' 3; $first = $false }
  [Ui]::Click(400, 176); [Ui]::Click(805, 655); Start-Sleep 8; Shot "app$v"
  "app $v"; Get-Content $log -ErrorAction Ignore; Remove-Item $log -ErrorAction Ignore
  Stop-Process $p; Start-Sleep 2
}
exit 0
