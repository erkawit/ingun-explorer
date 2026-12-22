
New-Item -ItemType Directory -Force shots, C:\Demo | Out-Null
Set-Content C:\Demo\notes.md "hello"
. $PSScriptRoot\ui.ps1
explorer C:\Demo; Start-Sleep 6
[Ui]::Click(352, 250); [Ui]::Click(445, 183); Start-Sleep 8; Shot 'explorer-share'
exit 0
