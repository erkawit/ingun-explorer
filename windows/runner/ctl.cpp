// Temporary: a bare window that shares a file, to tell our app from the machine.
#include <windows.h>
#include <shobjidl_core.h>
#include <shlobj.h>
#include <propkey.h>
#include <propvarutil.h>
#include <string>
#include <winrt/Windows.ApplicationModel.DataTransfer.h>
#include <winrt/Windows.Foundation.h>
#include "share.h"
LRESULT CALLBACK P(HWND h, UINT m, WPARAM w, LPARAM l) {
  if (m == WM_LBUTTONUP) ShowShareWindow(h, {L"C:\\Demo\\notes.md"}, L"notes.md", [](bool) {});
  if (m == WM_DESTROY) PostQuitMessage(0);
  return DefWindowProcW(h, m, w, l);
}
int WINAPI wWinMain(HINSTANCE i, HINSTANCE, PWSTR args, int) {
  winrt::init_apartment(winrt::apartment_type::single_threaded);
  // "link" puts a shortcut with an identity in the Start menu, as an installer does.
  if (wcsstr(args, L"link")) {
    wchar_t exe[MAX_PATH], menu[MAX_PATH];
    GetModuleFileNameW(nullptr, exe, MAX_PATH);
    SHGetFolderPathW(nullptr, CSIDL_PROGRAMS, nullptr, 0, menu);
    auto link = winrt::create_instance<IShellLinkW>(CLSID_ShellLink);
    link->SetPath(exe);
    auto store = link.as<IPropertyStore>();
    PROPVARIANT id;
    InitPropVariantFromString(L"IngUn.Ctl", &id);
    store->SetValue(PKEY_AppUserModel_ID, id);
    store->Commit();
    link.as<IPersistFile>()->Save((std::wstring(menu) + L"\\ctl.lnk").c_str(), TRUE);
    return 0;
  }
  if (GetFileAttributesW(L"C:\\Demo\\identity") != INVALID_FILE_ATTRIBUTES) SetCurrentProcessExplicitAppUserModelID(L"IngUn.Ctl");
  WNDCLASSW c{}; c.lpfnWndProc = P; c.hInstance = i; c.lpszClassName = L"ctl"; c.hbrBackground = (HBRUSH)(COLOR_WINDOW + 1);
  RegisterClassW(&c);
  CreateWindowW(L"ctl", L"ctl", WS_OVERLAPPEDWINDOW | WS_VISIBLE, 50, 50, 700, 600, nullptr, nullptr, i, nullptr);
  MSG m; while (GetMessageW(&m, nullptr, 0, 0)) { TranslateMessage(&m); DispatchMessageW(&m); }
}
