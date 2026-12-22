// Temporary: a bare window that shares a file, to tell our app from the machine.
#include <windows.h>
#include <shobjidl_core.h>
#include <winrt/Windows.ApplicationModel.DataTransfer.h>
#include <winrt/Windows.Foundation.h>
#include "share.h"
LRESULT CALLBACK P(HWND h, UINT m, WPARAM w, LPARAM l) {
  if (m == WM_LBUTTONUP) ShowShareWindow(h, {L"C:\\Demo\\notes.md"}, L"notes.md", [](bool) {});
  if (m == WM_DESTROY) PostQuitMessage(0);
  return DefWindowProcW(h, m, w, l);
}
int WINAPI wWinMain(HINSTANCE i, HINSTANCE, PWSTR, int) {
  winrt::init_apartment(winrt::apartment_type::single_threaded);
  WNDCLASSW c{}; c.lpfnWndProc = P; c.hInstance = i; c.lpszClassName = L"ctl"; c.hbrBackground = (HBRUSH)(COLOR_WINDOW + 1);
  RegisterClassW(&c);
  CreateWindowW(L"ctl", L"ctl", WS_OVERLAPPEDWINDOW | WS_VISIBLE, 50, 50, 700, 600, nullptr, nullptr, i, nullptr);
  MSG m; while (GetMessageW(&m, nullptr, 0, 0)) { TranslateMessage(&m); DispatchMessageW(&m); }
}
