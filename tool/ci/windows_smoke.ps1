# Starts the built app on a sample folder and saves pictures of the screen.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
New-Item -ItemType Directory -Force shots, C:\Demo\Projects, C:\Demo\Photos, C:\Demo\Documents | Out-Null
1..3 | ForEach-Object { [IO.File]::WriteAllBytes("C:\Demo\Report $_.pdf", (New-Object byte[] (300000 * $_))) }
Set-Content C:\Demo\notes.md "# IngUn Explorer`n- FTP, SMB, IP transfer`n- Two panes" -Encoding utf8
$b = New-Object Drawing.Bitmap 900, 600
$g = [Drawing.Graphics]::FromImage($b); $g.Clear([Drawing.Color]::SteelBlue); $g.FillEllipse([Drawing.Brushes]::Gold, 300, 150, 300, 300)
$b.Save('C:\Demo\cover.jpg', [Drawing.Imaging.ImageFormat]::Jpeg)
function Shot($name) {
  $s = [Windows.Forms.Screen]::PrimaryScreen.Bounds
  $i = New-Object Drawing.Bitmap $s.Width, $s.Height
  [Drawing.Graphics]::FromImage($i).CopyFromScreen($s.Location, [Drawing.Point]::Empty, $s.Size)
  $i.Save("$PWD\shots\$name.png")
}
$p = Start-Process build\windows\x64\runner\Release\IngUnExplorer.exe 'C:\Demo' -PassThru
Start-Sleep 12
if ($p.HasExited) { throw "The app closed with code $($p.ExitCode)" }
(New-Object -ComObject WScript.Shell).AppActivate($p.Id) | Out-Null
Shot '1-folder'
Add-Type @'
using System; using System.Runtime.InteropServices; using System.Text;
public static class Ui {
  [DllImport("user32.dll")] static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr x);
  [DllImport("user32.dll")] static extern uint MapVirtualKey(uint code, uint type);
  [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, IntPtr pid);
  [DllImport("user32.dll")] static extern bool GetGUIThreadInfo(uint thread, ref Info i);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] static extern void mouse_event(uint flags, int x, int y, int data, UIntPtr extra);
  [StructLayout(LayoutKind.Sequential)] struct Info { public int size, flags; public IntPtr active, focus, capture, menu, move, caret; public int l, t, r, b; }
  public static string Focus() {
    var i = new Info(); i.size = Marshal.SizeOf(i);
    if (!GetGUIThreadInfo(GetWindowThreadProcessId(GetForegroundWindow(), IntPtr.Zero), ref i)) return "?";
    var s = new StringBuilder(200); GetClassName(i.focus, s, 200); return s.ToString();
  }
  public static void Click(int x, int y) { SetCursorPos(x, y); System.Threading.Thread.Sleep(200); mouse_event(2, 0, 0, 0, UIntPtr.Zero); System.Threading.Thread.Sleep(60); mouse_event(4, 0, 0, 0, UIntPtr.Zero); System.Threading.Thread.Sleep(500); }
  // Real scan codes, as a keyboard sends; SendKeys leaves them out.
  static void Key(byte vk, bool up) { keybd_event(vk, (byte)MapVirtualKey(vk, 0), up ? 2u : 0u, UIntPtr.Zero); System.Threading.Thread.Sleep(30); }
  public static void Press(byte mod, byte vk) { if (mod != 0) Key(mod, false); Key(vk, false); Key(vk, true); if (mod != 0) Key(mod, true); }
  public static string Front() { var s = new StringBuilder(200); GetWindowText(GetForegroundWindow(), s, 200); return s.ToString(); }
}
'@
"In front: $([Ui]::Front())"
# '^d' is Ctrl+D, '%p' is Alt+P, '{ESC}' is Escape, anything else is typed.
function Keys($k, $wait = 2) {
  if ($k -eq '{ESC}') { [Ui]::Press(0, 27) }
  elseif ($k[0] -eq '^') { [Ui]::Press(17, [byte][char]"$($k[1])".ToUpper()) }
  elseif ($k[0] -eq '%') { [Ui]::Press(18, [byte][char]"$($k[1])".ToUpper()) }
  else { foreach ($c in $k.ToUpper().ToCharArray()) { [Ui]::Press(0, [byte]$c) } }
  Start-Sleep $wait
}
function CopyCover { Keys 'cover' 1; Keys '^c' 1; [Windows.Forms.Clipboard]::GetFileDropList() }
"Focus is on: $([Ui]::Focus())"
$files = CopyCover
if (-not $files) {
  Shot 'before-click'
  [Ui]::Click(600, 600)
  "No answer to keys before a click. Focus is now on: $([Ui]::Focus())"
  $files = CopyCover
  if ($files) { throw 'The keyboard works only after a click' }
}
$files = @($files)
Keys '^d'; Keys '%p' 3; Shot '2-two-panes'
if ($files.Count -ne 1 -or $files[0] -ne 'C:\Demo\cover.jpg') { Shot 'error'; throw "Clipboard holds: $files" }
Keys '^v' 3
if (-not (Test-Path 'C:\Demo\cover (2).jpg')) { Shot 'error'; throw 'Paste made no copy' }
Keys '^z' 4
if (Test-Path 'C:\Demo\cover (2).jpg') { Shot 'error'; throw 'Undo left the copy' }
Keys '^f'; Keys 'cover' 4; Shot '3-search'; Keys '{ESC}'
$m = Get-Process -Id $p.Id
"Memory: {0:N0} MB" -f ($m.WorkingSet64 / 1MB)
Stop-Process $p
# Once more with Windows set to dark.
Set-ItemProperty HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize AppsUseLightTheme 0
$p = Start-Process build\windows\x64\runner\Release\IngUnExplorer.exe 'C:\Demo' -PassThru
Start-Sleep 8
if ($p.HasExited) { throw "The app closed with code $($p.ExitCode)" }
(New-Object -ComObject WScript.Shell).AppActivate($p.Id) | Out-Null
Keys 'cover' 1; Keys '^d'; Shot '4-dark'
Stop-Process $p
