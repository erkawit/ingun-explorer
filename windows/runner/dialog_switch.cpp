#include "dialog_switch.h"

#include <windows.h>
#include <aclapi.h>
#include <sddl.h>
#include <shlobj.h>
#include <shlwapi.h>
#include <shobjidl.h>

#include <fstream>
#include <iterator>

#include "default.h"
#include "registry.h"

namespace {

constexpr wchar_t kSettings[] = L"Software\\IngUn Explorer\\Dialog";
constexpr wchar_t kBefore[] = L"Software\\IngUn Explorer\\Dialog\\Before";
constexpr const wchar_t* kDialogs[] = {L"{DC1C5A9C-E88A-4DDE-A5A1-60F82A20AEF7}",   // open
                                       L"{C0B4E2F3-BA21-4773-8DBA-335EC946EB8B}"};  // save

struct Kind {
  const wchar_t *classes, *file;
};
constexpr Kind kKinds[] = {{L"Software\\Classes\\CLSID\\", L"IngUnDialog64.dll"},
                           {L"Software\\Classes\\Wow6432Node\\CLSID\\", L"IngUnDialog32.dll"}};

std::wstring ServerKey(const Kind& kind, const wchar_t* id) { return std::wstring(kind.classes) + id + L"\\InprocServer32"; }

bool Ours(const std::wstring& path) { return StrStrIW(path.c_str(), L"\\IngUnDialog") != nullptr; }

std::wstring Beside() {
  const std::wstring exe = OwnPath();
  return exe.substr(0, exe.rfind(L'\\')) + L"\\dialog\\";
}

std::wstring Home() {
  PWSTR s = nullptr;
  std::wstring out;
  if (SUCCEEDED(SHGetKnownFolderPath(FOLDERID_LocalAppData, 0, nullptr, &s))) out = std::wstring(s) + L"\\IngUn Explorer Dialog";
  CoTaskMemFree(s);
  return out;
}

// Programs keep the files open for as long as they run, so they live outside
// the program's folder, which updates replace, and each version in a folder of
// its own. Removing or moving the program then never leaves others without a
// dialog: the files stay and fall back to Windows' own.
std::wstring Place() {
  unsigned long long hash = 14695981039346656037ull;
  for (const Kind& kind : kKinds) {
    std::ifstream file((Beside() + kind.file).c_str(), std::ios::binary);
    if (!file) return L"";
    for (std::istreambuf_iterator<char> i(file), end; i != end; ++i) hash = (hash ^ static_cast<unsigned char>(*i)) * 1099511628211ull;
  }
  wchar_t name[20];
  swprintf_s(name, L"%016llx", hash);
  const std::wstring home = Home();
  return home.empty() ? L"" : home + L"\\" + name + L"\\";
}

// Lets programs from the Store load the files too.
void OpenToAll(const std::wstring& folder) {
  PSECURITY_DESCRIPTOR extra = nullptr, old = nullptr;
  PACL now = nullptr, more = nullptr, both = nullptr;
  BOOL present = FALSE, defaulted = FALSE;
  // Read and run, for ALL (RESTRICTED) APPLICATION PACKAGES.
  if (ConvertStringSecurityDescriptorToSecurityDescriptorW(L"D:(A;OICI;GRGX;;;AC)(A;OICI;GRGX;;;S-1-15-2-2)", SDDL_REVISION_1, &extra, nullptr) &&
      GetSecurityDescriptorDacl(extra, &present, &more, &defaulted) && present &&
      GetNamedSecurityInfoW(folder.c_str(), SE_FILE_OBJECT, DACL_SECURITY_INFORMATION, nullptr, nullptr, &now, nullptr, &old) == ERROR_SUCCESS) {
    PEXPLICIT_ACCESSW entries = nullptr;
    ULONG n = 0;
    if (GetExplicitEntriesFromAclW(more, &n, &entries) == ERROR_SUCCESS && SetEntriesInAclW(n, entries, now, &both) == ERROR_SUCCESS) {
      SetNamedSecurityInfoW(const_cast<wchar_t*>(folder.c_str()), SE_FILE_OBJECT, DACL_SECURITY_INFORMATION, nullptr, nullptr, both, nullptr);
      LocalFree(both);
    }
    LocalFree(entries);
  }
  LocalFree(old);
  LocalFree(extra);
}

bool PutFiles(const std::wstring& place) {
  const int made = SHCreateDirectoryExW(nullptr, Home().c_str(), nullptr);
  if (made != ERROR_SUCCESS && made != ERROR_ALREADY_EXISTS && made != ERROR_FILE_EXISTS) return false;
  OpenToAll(Home());
  CreateDirectoryW(place.c_str(), nullptr);
  for (const Kind& kind : kKinds) {
    const std::wstring to = place + kind.file;
    // Named after their contents, so what is there already is right.
    if (GetFileAttributesW(to.c_str()) != INVALID_FILE_ATTRIBUTES) continue;
    const std::wstring part = to + L".part";
    if (!CopyFileW((Beside() + kind.file).c_str(), part.c_str(), FALSE) || !MoveFileExW(part.c_str(), to.c_str(), MOVEFILE_REPLACE_EXISTING)) return false;
  }
  return true;
}

// Files of other versions, as far as no program uses them.
void Sweep(const std::wstring& keep) {
  const std::wstring home = Home();
  WIN32_FIND_DATAW found;
  HANDLE h = home.empty() ? INVALID_HANDLE_VALUE : FindFirstFileW((home + L"\\????????????????").c_str(), &found);
  if (h == INVALID_HANDLE_VALUE) return;
  do {
    const std::wstring folder = home + L"\\" + found.cFileName + L"\\";
    if (wcslen(found.cFileName) != 16 || _wcsicmp(folder.c_str(), keep.c_str()) == 0) continue;
    for (const Kind& kind : kKinds) DeleteFileW((folder + kind.file).c_str());
    RemoveDirectoryW(folder.c_str());
  } while (FindNextFileW(h, &found));
  FindClose(h);
  if (keep.empty()) RemoveDirectoryW(home.c_str());
}

bool TurnOn(const std::wstring& place) {
  if (place.empty() || !PutFiles(place) || !WriteText(kSettings, L"Exe", OwnPath())) return false;
  for (const Kind& kind : kKinds) {
    for (const wchar_t* id : kDialogs) {
      const std::wstring key = ServerKey(kind, id);
      auto before = ReadText(key, nullptr);
      if (before && !before->empty() && !Ours(*before)) WriteText(kBefore, key.c_str(), *before);
      if (!WriteText(key, L"ThreadingModel", L"Apartment") || !WriteText(key, nullptr, place + kind.file)) return false;
    }
  }
  return true;
}

void TurnOff() {
  for (const Kind& kind : kKinds) {
    for (const wchar_t* id : kDialogs) {
      const std::wstring key = ServerKey(kind, id);
      // Another program may have taken over since; that stays.
      if (!Ours(ReadText(key, nullptr).value_or(L""))) continue;
      if (auto before = ReadText(kBefore, key.c_str())) {
        WriteText(key, nullptr, *before);
      } else {
        SHDeleteKeyW(HKEY_CURRENT_USER, key.c_str());
        SHDeleteEmptyKeyW(HKEY_CURRENT_USER, (std::wstring(kind.classes) + id).c_str());
      }
    }
  }
  SHDeleteKeyW(HKEY_CURRENT_USER, kSettings);
  SHDeleteEmptyKeyW(HKEY_CURRENT_USER, L"Software\\IngUn Explorer");
  Sweep(L"");
}

bool CheckApart() {
  const std::wstring exe = OwnPath();
  std::wstring line = L"\"" + exe + L"\" --dialog-check";
  STARTUPINFOW start = {sizeof(start)};
  PROCESS_INFORMATION info = {};
  if (!CreateProcessW(exe.c_str(), line.data(), nullptr, nullptr, FALSE, 0, nullptr, nullptr, &start, &info)) return false;
  DWORD code = 1;
  if (WaitForSingleObject(info.hProcess, 20000) != WAIT_OBJECT_0) TerminateProcess(info.hProcess, 1);
  WaitForSingleObject(info.hProcess, 2000);
  GetExitCodeProcess(info.hProcess, &code);
  CloseHandle(info.hThread);
  CloseHandle(info.hProcess);
  return code == 0;
}

}  // namespace

bool DialogIsOn() { return Ours(ReadText(ServerKey(kKinds[0], kDialogs[0]), nullptr).value_or(L"")); }

bool SetDialog(bool on) {
  if (on && !DefaultAvailable()) return false;
  // Security software may keep other programs from loading the files. Every
  // program would then be without a dialog, so it is tried out first.
  const bool ok = !on || (TurnOn(Place()) && CheckApart());
  if (!on || !ok) TurnOff();
  return ok;
}

void RefreshDialog() {
  if (!DialogIsOn() || !DefaultAvailable()) return;
  const std::wstring place = Place();
  if (place.empty()) return;
  const std::wstring now = ReadText(ServerKey(kKinds[0], kDialogs[0]), nullptr).value_or(L"");
  if (_wcsicmp(now.c_str(), (place + kKinds[0].file).c_str()) != 0) SetDialog(true);
  Sweep(place);
}

bool CheckDialog() {
  if (FAILED(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED))) return false;
  bool ok = true;
  for (const CLSID& id : {CLSID_FileOpenDialog, CLSID_FileSaveDialog}) {
    IFileDialog* dialog = nullptr;
    DWORD options = 0;
    ok = SUCCEEDED(CoCreateInstance(id, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&dialog))) && SUCCEEDED(dialog->GetOptions(&options)) && ok;
    if (dialog) dialog->Release();
  }
  ok = ok && GetModuleHandleW(kKinds[0].file);
  CoUninitialize();
  return ok;
}
