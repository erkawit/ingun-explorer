
New-Item -ItemType Directory -Force shots, C:\Demo | Out-Null
Set-Content C:\Demo\notes.md "hello"
. $PSScriptRoot\ui.ps1
$exe = "$PWD\build\windows\x64\runner\Release\IngUnExplorer.exe"
$first = $true
foreach ($v in 0, 1, 2, 4, 8, 64, 127) {
  $env:INGUN_V = "$v"; $p = Start-Process $exe C:\Demo -PassThru; Start-Sleep 9
  (New-Object -ComObject WScript.Shell).AppActivate($p.Id) | Out-Null
  [Ui]::Click(400, 176); if ($first) { Keys '%p' 3; $first = $false }
  [Ui]::Click(400, 176); [Ui]::Click(805, 655); Start-Sleep 6; Shot "v$v"
  "variant $v"; Get-Content C:\Users\Public\share.log -ErrorAction Ignore; Remove-Item C:\Users\Public\share.log -ErrorAction Ignore
  Stop-Process $p; Start-Sleep 2
}
exit 0
