
New-Item -ItemType Directory -Force shots, C:\Demo | Out-Null
Set-Content C:\Demo\notes.md "hello"
. $PSScriptRoot\ui.ps1
$exe = "$PWD\build\windows\x64\runner\Release\IngUnExplorer.exe"
function Try-Share($n) {
  Start-Sleep 12
  $p = Get-Process IngUnExplorer; "running: $($p.Id)"
  (New-Object -ComObject WScript.Shell).AppActivate($p.Id) | Out-Null
  [Ui]::Click(400, 176); if ($n -eq 1) { Keys '%p' 3 }
  [Ui]::Click(400, 176); Shot "$n-before"
  [Ui]::Click(805, 655); Start-Sleep 6; Shot "$n-share"
  Get-Content C:\Users\Public\share.log -ErrorAction Ignore; Remove-Item C:\Users\Public\share.log -ErrorAction Ignore
  Stop-Process -Name IngUnExplorer; Start-Sleep 2
}
"elevated"; Start-Process $exe C:\Demo; Try-Share 1
"limited"
icacls . /grant "*S-1-5-32-545:(OI)(CI)RX" /T /Q | Out-Null
$a = New-ScheduledTaskAction -Execute $exe -Argument 'C:\Demo'
$u = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive -RunLevel Limited
Register-ScheduledTask -TaskName ingun -Action $a -Principal $u | Out-Null; Start-ScheduledTask ingun; Try-Share 2
"runas"; runas /trustlevel:0x20000 "$exe C:\Demo"; Try-Share 3
exit 0
