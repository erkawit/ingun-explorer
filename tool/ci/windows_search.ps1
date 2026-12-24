# How long the first look at this computer's drives takes, and whether files
# made after that are found at once, wherever they are. GitHub's drives give few
# reads a second: robocopy needs 7 minutes for the same folders, and the app
# 8 seconds once Windows has them in memory.
$ErrorActionPreference = 'Stop'
. $PSScriptRoot\ui.ps1
New-Item -ItemType Directory -Force shots, C:\Demo | Out-Null
Get-ChildItem $env:APPDATA, $env:LOCALAPPDATA -Recurse -Directory -Filter names -ErrorAction SilentlyContinue | Where-Object { Get-ChildItem $_.FullName -Filter *.idx } | ForEach-Object { Remove-Item $_.FullName -Recurse }
$t = [Diagnostics.Stopwatch]::StartNew()
$p = Start-Process build\windows\x64\runner\Release\IngUnExplorer.exe 'C:\Demo' -PassThru
$drives = @(Get-PSDrive -PSProvider FileSystem | Where-Object { $_.Name.Length -eq 1 -and $_.Used -gt 0 })
"Drives: $drives, processors: $env:NUMBER_OF_PROCESSORS"
$home2 = $null
# The numbers at the start of a saved list: mark, names, bytes, gone, names in order.
function Head($f) {
  $s = [IO.File]::Open($f.FullName, 'Open', 'Read', 'ReadWrite,Delete')
  try { $b = New-Object byte[] 24; $s.Read($b, 0, 24) | Out-Null; 0..5 | ForEach-Object { [BitConverter]::ToUInt32($b, $_ * 4) } } finally { $s.Close() }
}
while ($true) {
  Start-Sleep -Milliseconds 500
  if ($p.HasExited) { throw 'The app closed' }
  if ($t.Elapsed.TotalMinutes -gt 14) {
    Shot 'error'
    if ($home2) { Get-ChildItem $home2 | ForEach-Object { "$($_.Name), $($_.LastWriteTime): $(Head $_)" } }
    throw 'The first scan does not end'
  }
  if (-not $home2) { $home2 = Get-ChildItem $env:APPDATA, $env:LOCALAPPDATA -Recurse -Directory -Filter names -ErrorAction SilentlyContinue | Where-Object { $_.Parent.Name -match 'ingun' } | Select-Object -First 1 -ExpandProperty FullName; continue }
  # A list is in order only once its scan is complete; before that it is saved now and then.
  $files = @(Get-ChildItem $home2 -Filter *.idx | Where-Object {
      try { (Head $_)[4] -gt 0 } catch { $false } })
  if ($files.Count -ge $drives.Count) { break }
}
$took = $t.Elapsed.TotalSeconds; $sum = 0
foreach ($f in $files) {
  $n = (Head $f)[1]; $sum += $n
  "{0:N0} names, {1:N0} MB, after {2:N0} s" -f $n, ($f.Length / 1MB), ($f.LastWriteTime - $p.StartTime).TotalSeconds
}
"FIRST SCAN: {0:N0} names in {1:N0} s" -f $sum, $took
"Processor time: {0:N0} s, memory: {1:N0} MB" -f (Get-Process -Id $p.Id).TotalProcessorTime.TotalSeconds, ((Get-Process -Id $p.Id).WorkingSet64 / 1MB)
if ($sum -lt 100000) { throw 'Too few names' }
(New-Object -ComObject WScript.Shell).AppActivate($p.Id) | Out-Null
# Opens the result with Enter and copies what is selected then.
function Find($word) {
  Keys '^f' 1; Keys $word 2; Shot "8-search-$word"; Keys '{ENTER}' 3; Keys '^c' 1
  "$([Windows.Forms.Clipboard]::GetFileDropList())"
}
$places = "$env:ProgramFiles\Common Files\deep\er\zqone.txt", "$env:LOCALAPPDATA\deep\zqtwo.txt", 'D:\deep\zqthree.txt'
foreach ($x in $places) {
  if (-not (Test-Path (Split-Path $x -Qualifier))) { continue }
  New-Item -ItemType Directory -Force (Split-Path $x) | Out-Null; Set-Content $x 'x'; Start-Sleep 2
  $got = Find ([IO.Path]::GetFileNameWithoutExtension($x))
  if ($got -ne $x) { Shot 'error'; throw "Looked for $x, got: $got" }
  "Found $x"
}
# Renamed and deleted.
Rename-Item 'C:\Program Files\Common Files\deep\er\zqone.txt' zqfour.txt; Start-Sleep 2
$got = Find 'zqfour'
if ($got -notmatch 'zqfour') { throw "The new name is not found: $got" }
Keys '^f' 1; Keys 'zqone' 2; Shot '8-search-old-name'; Keys '{ESC}' 1
Keys '^f' 1; Keys 'e' 2; Shot '8-search-many'; Keys '{ESC}' 1
$a = (Get-Process -Id $p.Id).TotalProcessorTime.TotalSeconds; Start-Sleep 15
"At rest: {0:N1}% of one processor, {1:N0} MB" -f (((Get-Process -Id $p.Id).TotalProcessorTime.TotalSeconds - $a) / 15 * 100), ((Get-Process -Id $p.Id).WorkingSet64 / 1MB)
Stop-Process $p; Start-Sleep 1
# The next script starts afresh, but for the names.
Get-ChildItem $env:APPDATA, $env:LOCALAPPDATA -Recurse -Filter ingun.json -ErrorAction SilentlyContinue | Remove-Item
