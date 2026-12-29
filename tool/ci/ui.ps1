# Pictures of the screen and real key presses, for the other scripts here.
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
function Shot($name) {
  $s = [Windows.Forms.Screen]::PrimaryScreen.Bounds
  $i = New-Object Drawing.Bitmap $s.Width, $s.Height
  [Drawing.Graphics]::FromImage($i).CopyFromScreen($s.Location, [Drawing.Point]::Empty, $s.Size)
  $i.Save("$PWD\shots\$name.png")
}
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
  public static void RightClick(int x, int y) { SetCursorPos(x, y); System.Threading.Thread.Sleep(200); mouse_event(8, 0, 0, 0, UIntPtr.Zero); System.Threading.Thread.Sleep(60); mouse_event(16, 0, 0, 0, UIntPtr.Zero); System.Threading.Thread.Sleep(2500); }
  // Real scan codes, as a keyboard sends; SendKeys leaves them out.
  static void Key(byte vk, bool up) { keybd_event(vk, (byte)MapVirtualKey(vk, 0), (up ? 2u : 0u) | (vk == 46 || vk == 40 ? 1u : 0u), UIntPtr.Zero); System.Threading.Thread.Sleep(30); }
  public static void Press(byte mod, byte vk) { if (mod != 0) Key(mod, false); Key(vk, false); Key(vk, true); if (mod != 0) Key(mod, true); }
  [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  public static void CloseFront() { PostMessage(GetForegroundWindow(), 0x10, IntPtr.Zero, IntPtr.Zero); }
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  public static uint FrontProcess() { uint pid; GetWindowThreadProcessId(GetForegroundWindow(), out pid); return pid; }
  [DllImport("user32.dll")] static extern bool IsZoomed(IntPtr h);
  [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int how);
  delegate bool Each(IntPtr h, IntPtr x);
  [DllImport("user32.dll")] static extern bool EnumWindows(Each f, IntPtr x);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
  // Minimizes the windows with this in the title, without bringing another to the front.
  public static int Minimize(string title) {
    var n = 0;
    EnumWindows((h, x) => {
      var s = new StringBuilder(300); GetWindowText(h, s, 300);
      if (IsWindowVisible(h) && !IsIconic(h) && s.ToString().Contains(title)) { ShowWindow(h, 7); n++; }
      return true;
    }, IntPtr.Zero);
    return n;
  }
  public static bool Maximized() { return IsZoomed(GetForegroundWindow()); }
  public static void Restore() { ShowWindow(GetForegroundWindow(), 9); }
  public static string Front() { var s = new StringBuilder(200); GetWindowText(GetForegroundWindow(), s, 200); return s.ToString(); }
}
'@
# GitHub's own console lies on the screen of some build machines. A program that opens
# behind it does not get the clicks meant for it.
function ClearScreen { if ([Ui]::Minimize('hosted-compute-agent')) { "Minimized GitHub's console" } }
ClearScreen
# '^d' is Ctrl+D, '%p' is Alt+P, '{ESC}' is Escape, '{ENTER}' is Enter, '{DOWN}' is the arrow, anything else is typed.
function Keys($k, $wait = 2) {
  if ($k -eq '{ESC}') { [Ui]::Press(0, 27) }
  elseif ($k -eq '{ENTER}') { [Ui]::Press(0, 13) }
  elseif ($k -eq '{TAB}') { [Ui]::Press(0, 9) }
  elseif ($k -eq '+{TAB}') { [Ui]::Press(16, 9) }
  elseif ($k -eq '{DOWN}') { [Ui]::Press(0, 40) }
  elseif ($k -eq '{DEL}') { [Ui]::Press(0, 46) }
  elseif ($k -eq '+{DEL}') { [Ui]::Press(16, 46) }
  elseif ($k[0] -eq '^') { [Ui]::Press(17, [byte][char]"$($k[1])".ToUpper()) }
  elseif ($k[0] -eq '%') { [Ui]::Press(18, [byte][char]"$($k[1])".ToUpper()) }
  else { foreach ($c in $k.ToUpper().ToCharArray()) { [Ui]::Press(0, [byte]$c) } }
  Start-Sleep $wait
}
