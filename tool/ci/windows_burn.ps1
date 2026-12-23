# The contents of a disc, and an image written over a whole disk. GitHub has
# neither a burner nor a USB stick, so the first ends in a file and a virtual
# disk stands in for the second.
$ErrorActionPreference = 'Stop'
$vs = & "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -property installationPath
$libs = 'ole32.lib oleaut32.lib shlwapi.lib shell32.lib advapi32.lib user32.lib mpr.lib'
foreach ($b in @('burn_check', '/DINGUN_CHECK'), @('burn_real', '')) {
  $out = "$env:RUNNER_TEMP\$($b[0])"
  cmd /c "`"$vs\VC\Auxiliary\Build\vcvars64.bat`" && cl /nologo /EHsc /std:c++17 /W4 /WX /DUNICODE /D_UNICODE /DNOMINMAX $($b[1]) /Fe$out.exe /Fo$out.obj tool\ci\burn_check.cpp $libs"
  if ($LASTEXITCODE) { throw 'The check did not build' }
}
function Check { $r = & "$env:RUNNER_TEMP\burn_check.exe" @args; Write-Host "$args -> $($r -join ' | ')"; $r }
function Real { $r = & "$env:RUNNER_TEMP\burn_real.exe" @args; Write-Host "real $args -> $($r -join ' | ')"; $r }
function Expect($want, $got) { if ("$got" -ne $want) { throw "Expected $want, got $got" } }
Check burners | Out-Null

# Files and a folder, with names in Thai.
$d = 'C:\Burn'
New-Item -ItemType Directory -Force "$d\in\รูปภาพ\deep" | Out-Null
Set-Content "$d\in\hello.txt" 'hello'
Set-Content "$d\in\รูปภาพ\deep\ทดสอบ.txt" 'deep'
[IO.File]::WriteAllBytes("$d\in\big.bin", (New-Object byte[] 3000001))
foreach ($big in 0, 1) {
  Expect 'ok' (Check iso "$d\out$big.iso" 'งานปี 2026' $big "$d\in\hello.txt" "$d\in\big.bin" "$d\in\รูปภาพ")
  $v = Mount-DiskImage "$d\out$big.iso" -PassThru | Get-Volume
  Write-Host "Label: $($v.FileSystemLabel), $($v.FileSystem)"
  Expect 'hello' (Get-Content "$($v.DriveLetter):\hello.txt")
  Expect 'deep' (Get-Content "$($v.DriveLetter):\รูปภาพ\deep\ทดสอบ.txt")
  Expect '3000001' (Get-Item "$($v.DriveLetter):\big.bin").Length
  Dismount-DiskImage "$d\out$big.iso" | Out-Null
}

# An image over a disk that holds a drive with a file.
$vhd = "$d\stick.vhd"
Set-Content "$d\make.txt" "create vdisk file=$vhd maximum=64`nselect vdisk file=$vhd`nattach vdisk`ncreate partition primary`nformat fs=fat32 quick label=STICK`nassign letter=S"
diskpart /s "$d\make.txt" | Out-Host
$n = (Get-Partition -DriveLetter S).DiskNumber
Set-Content S:\old.txt 'old'
$bytes = New-Object byte[] (30MB + 700)
(New-Object Random 7).NextBytes($bytes)
[IO.File]::WriteAllBytes("$d\image.img", $bytes)
# The app itself must see neither this disk nor the one Windows runs from.
Expect '' (Real targets)
$r = "$(Real write "$d\image.img" $n 1)"
if ($r -match '^(ok|cancelled)') { throw 'The app would write a disk that is not external' }
$sys = (Get-Partition -DriveLetter C).DiskNumber
$all = Check targets
if ($all -match "^$sys ") { throw 'The system disk is offered' }
if (-not ($all -match "^$n size=\d+ .*letters=S")) { throw 'The disk is not offered' }
$f = [IO.File]::OpenRead('S:\old.txt')
Expect 'busy ' (Check write "$d\image.img" $n 1)
$f.Close()
Expect 'old' (Get-Content S:\old.txt)
if ("$(Check write "$d\image.img" $n 1 stop)" -notmatch '^cancelled') { throw 'It did not stop' }
Expect 'ok wc' (Check write "$d\image.img" $n 1)
$s = New-Object IO.FileStream "\\.\PhysicalDrive$n", 'Open', 'Read', 'ReadWrite'
$back = New-Object byte[] (31MB); $at = 0
while ($at -lt $back.Length) { $at += $s.Read($back, $at, 1MB) }
$s.Close()
$sha = [Security.Cryptography.SHA256]::Create()
Expect ([BitConverter]::ToString($sha.ComputeHash($bytes))) ([BitConverter]::ToString($sha.ComputeHash($back, 0, $bytes.Length)))
Set-Content "$d\big.img" ''
$s = [IO.File]::OpenWrite("$d\big.img"); $s.SetLength(65MB); $s.Close()
if ("$(Check write "$d\big.img" $n 0)" -match '^ok') { throw 'Wrote more than fits' }
Set-Content "$d\drop.txt" "select vdisk file=$vhd`ndetach vdisk"
diskpart /s "$d\drop.txt" | Out-Null
