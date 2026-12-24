#include "default.h"

#include <windows.h>
#include <shlobj.h>
#include <shlwapi.h>

#include <optional>

#include "dialog_switch.h"
#include "registry.h"

namespace {

constexpr wchar_t kVerb[] = L"IngUnExplorer";
constexpr wchar_t kSaved[] = L"Software\\IngUn Explorer\\Before";
constexpr wchar_t kWinE[] = L"Software\\Classes\\CLSID\\{52205fd8-5dfb-447d-801a-d0b52f2e83e1}";
constexpr wchar_t kUninstall[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\{6E1E2B57-3C0C-4E0B-9C53-1A6E0F2D7A41}_is1";

std::wstring ShellKey(const wchar_t* kind) { return std::wstring(L"Software\\Classes\\") + kind + L"\\shell"; }
std::wstring WinECommand() { return std::wstring(kWinE) + L"\\shell\\opennewwindow\\command"; }

// Whether a Win+E command is ours, wherever the program was at the time.
bool Ours(const std::wstring& command) { return StrStrIW(command.c_str(), L"\\IngUnExplorer.exe\"") != nullptr; }

bool TurnOn() {
  const std::wstring exe = L"\"" + OwnPath() + L"\"";
  bool ok = true;
  for (const wchar_t* kind : {L"Directory", L"Drive"}) {
    const std::wstring shell = ShellKey(kind), verb = shell + L"\\" + kVerb;
    auto before = ReadText(shell, nullptr);
    if (before && !before->empty() && *before != kVerb) WriteText(kSaved, kind, *before);
    // The command first: a default that names nothing would open nothing.
    ok = ok && WriteText(verb + L"\\command", nullptr, exe + L" \"%1\"") && WriteText(verb, L"MUIVerb", L"IngUn Explorer") &&
         WriteText(verb, L"Icon", exe) && WriteText(shell, nullptr, kVerb);
  }
  auto before = ReadText(WinECommand(), nullptr);
  if (before && !before->empty() && !Ours(*before)) WriteText(kSaved, L"WinE", *before);
  return ok && WriteText(WinECommand(), L"DelegateExecute", L"") && WriteText(WinECommand(), nullptr, exe + L" --home");
}

void TurnOff() {
  for (const wchar_t* kind : {L"Directory", L"Drive"}) {
    const std::wstring shell = ShellKey(kind);
    // Someone may have chosen another program since; that choice stays.
    if (ReadText(shell, nullptr).value_or(L"") == kVerb) {
      auto before = ReadText(kSaved, kind);
      before ? static_cast<void>(WriteText(shell, nullptr, *before)) : RemoveText(shell, nullptr);
    }
    SHDeleteKeyW(HKEY_CURRENT_USER, (shell + L"\\" + kVerb).c_str());
    SHDeleteEmptyKeyW(HKEY_CURRENT_USER, shell.c_str());
  }
  if (Ours(ReadText(WinECommand(), nullptr).value_or(L""))) {
    if (auto before = ReadText(kSaved, L"WinE")) {
      WriteText(WinECommand(), nullptr, *before);
    } else {
      SHDeleteKeyW(HKEY_CURRENT_USER, (std::wstring(kWinE) + L"\\shell\\opennewwindow").c_str());
      SHDeleteEmptyKeyW(HKEY_CURRENT_USER, (std::wstring(kWinE) + L"\\shell").c_str());
      SHDeleteEmptyKeyW(HKEY_CURRENT_USER, kWinE);
    }
  }
  SHDeleteKeyW(HKEY_CURRENT_USER, kSaved);
  SHDeleteEmptyKeyW(HKEY_CURRENT_USER, L"Software\\IngUn Explorer");
}

// Whether two paths name one folder, however they are written.
bool SameFolder(const std::wstring& a, const std::wstring& b) {
  BY_HANDLE_FILE_INFORMATION info[2] = {};
  const std::wstring* paths[] = {&a, &b};
  for (int i = 0; i < 2; i++) {
    HANDLE h = CreateFileW(paths[i]->c_str(), 0, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, nullptr);
    if (h == INVALID_HANDLE_VALUE) return false;
    const BOOL ok = GetFileInformationByHandle(h, &info[i]);
    CloseHandle(h);
    if (!ok) return false;
  }
  return info[0].dwVolumeSerialNumber == info[1].dwVolumeSerialNumber && info[0].nFileIndexHigh == info[1].nFileIndexHigh &&
         info[0].nFileIndexLow == info[1].nFileIndexLow;
}

BOOL CALLBACK FindTaker(HWND h, LPARAM out) {
  if (!GetPropW(h, kTakesPaths)) return TRUE;
  *reinterpret_cast<HWND*>(out) = h;
  return FALSE;
}

}  // namespace

bool DefaultAvailable() {
  const std::wstring exe = OwnPath();
  const std::wstring own = exe.substr(0, exe.rfind(L'\\'));
  // Installed for this person, or for everyone on the computer.
  for (HKEY root : {HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE}) {
    const auto dir = ReadText(kUninstall, L"InstallLocation", root);
    if (dir && !dir->empty() && SameFolder(*dir, own)) return true;
  }
  return false;
}

bool DefaultIsOn() { return ReadText(ShellKey(L"Directory"), nullptr).value_or(L"") == kVerb; }

bool SetDefault(bool on) {
  if (on && !DefaultAvailable()) return false;
  const bool ok = !on || TurnOn();
  // A half-made change would be worse than none.
  if (!on || !ok) TurnOff();
  SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST, nullptr, nullptr);
  return ok;
}

void GiveBack() {
  ForEveryone([] {
    SetDefault(false);
    SetDialog(false);
  });
}

bool HandToOpenWindow(const std::string& path) {
  HWND h = nullptr;
  EnumWindows(FindTaker, reinterpret_cast<LPARAM>(&h));
  if (!h) return false;
  DWORD pid = 0;
  GetWindowThreadProcessId(h, &pid);
  AllowSetForegroundWindow(pid);
  COPYDATASTRUCT data = {kOpenPath, static_cast<DWORD>(path.size()), const_cast<char*>(path.data())};
  DWORD_PTR taken = 0;
  return SendMessageTimeoutW(h, WM_COPYDATA, 0, reinterpret_cast<LPARAM>(&data), SMTO_ABORTIFHUNG, 3000, &taken) && taken;
}
