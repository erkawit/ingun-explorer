# A program that asks for a file, for windows_dialog.ps1. Runs with an ordinary
# person's rights and writes what it was given to $out.
param($kind, $out)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type @'
using System; using System.Runtime.InteropServices;
public static class Old {
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] public class Name {
    public int size = Marshal.SizeOf(typeof(Name)); public IntPtr owner, instance; public string filter; public string custom; public int customMax, index;
    public IntPtr file; public int fileMax; public string title; public int titleMax; public string dir; public string caption; public int flags;
    public short offset, extension; public string ext; public IntPtr data, hook; public string template; public IntPtr reserved; public int reserved2, flagsEx;
  }
  [DllImport("comdlg32.dll", CharSet = CharSet.Unicode)] static extern bool GetOpenFileNameW([In, Out] Name n);
  public static string Ask(IntPtr owner) {
    var n = new Name(); n.owner = owner; n.filter = "Text\0*.txt\0\0"; n.dir = "C:\\Demo\\Pick"; n.fileMax = 2000; n.file = Marshal.AllocHGlobal(4000); Marshal.WriteInt16(n.file, 0); n.flags = 0x81000;
    return GetOpenFileNameW(n) ? Marshal.PtrToStringUni(n.file) : "";
  }
}
'@
$form = New-Object Windows.Forms.Form -Property @{ Text = 'Client'; Width = 1100; Height = 700; StartPosition = 'Manual'; Left = 20; Top = 20 }
$form.Add_Shown({
  $form.Activate()
  $r = ''
  try {
    if ($kind -eq 'old') { $r = [Old]::Ask($form.Handle) }
    else {
      $d = if ($kind -eq 'save') { New-Object Windows.Forms.SaveFileDialog -Property @{ DefaultExt = 'txt'; FileName = 'new' } } else { New-Object Windows.Forms.OpenFileDialog -Property @{ Multiselect = $kind -eq 'many' } }
      $d.InitialDirectory = 'C:\Demo\Pick'; $d.Filter = 'Text|*.txt|Everything|*.*'
      # The program may refuse; then the window has to stay.
      if ($kind -eq 'refuse') { $script:asked = 0; $d.Add_FileOk({ param($s, $e) $script:asked++; if ($script:asked -eq 1) { $e.Cancel = $true } }) }
      $r = "$($d.ShowDialog($form)) $($d.FileNames -join '|') $($d.FilterIndex)"
      if ($kind -eq 'refuse') { $r += " asked $asked" }
      $r += " enabled $([bool]$form.CanFocus)"
    }
  } catch { $r = "error $_" }
  Set-Content "$out.part" $r -Encoding utf8; Move-Item "$out.part" $out -Force
  $form.Close()
})
[void]$form.ShowDialog()
