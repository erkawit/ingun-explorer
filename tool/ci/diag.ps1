
New-Item -ItemType Directory -Force shots, C:\Demo | Out-Null
Set-Content C:\Demo\notes.md "hello"
. $PSScriptRoot\ui.ps1
explorer C:\Demo; Start-Sleep 6
$f = (New-Object -ComObject Shell.Application).NameSpace('C:\Demo').ParseName('notes.md')
$f.InvokeVerb('Windows.ModernShare'); Start-Sleep 8; Shot 'explorer-share'
exit 0
