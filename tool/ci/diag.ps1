New-Item -ItemType Directory -Force shots, C:\Demo | Out-Null
Set-Content C:\Demo\notes.md "hello"
. $PSScriptRoot\ui.ps1
$log = 'C:\Users\Public\share.log'
$exe = (Get-ChildItem build\windows -Recurse -Filter ctl.exe | Select-Object -First 1).FullName
$env:INGUN_V = '256'; $p = Start-Process $exe -PassThru; Start-Sleep 4
[Ui]::Click(400, 300); Start-Sleep 9; Shot 'site'; Get-Content $log -ErrorAction Ignore
Stop-Process $p -ErrorAction Ignore
exit 0
