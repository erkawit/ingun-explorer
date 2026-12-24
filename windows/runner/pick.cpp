#include "pick.h"

#include <algorithm>
#include <cstdlib>
#include <cwchar>
#include <thread>

#include "utils.h"

namespace {

constexpr wchar_t kSettings[] = L"Software\\IngUn Explorer\\Dialog";
constexpr size_t kMost = 1 << 20;

HANDLE g_in = nullptr, g_out = nullptr;
std::string g_request, g_rest;
bool g_answered = false;

bool ReadMore() {
  char buffer[4096];
  DWORD n = 0;
  if (!ReadFile(g_in, buffer, sizeof(buffer), &n, nullptr) || !n) return false;
  g_rest.append(buffer, n);
  return g_rest.size() < kMost;
}

std::string Field(const std::string& key) {
  const size_t at = g_request.rfind(key + "\t", 0) == 0 ? 0 : g_request.find("\n" + key + "\t");
  if (at == std::string::npos) return "";
  const size_t from = g_request.find('\t', at) + 1;
  return g_request.substr(from, g_request.find('\n', from) - from);
}

HWND Owner() {
  HWND h = reinterpret_cast<HWND>(static_cast<ULONG_PTR>(_strtoui64(Field("owner").c_str(), nullptr, 10)));
  return IsWindow(h) ? h : nullptr;
}

DWORD Setting(const wchar_t* name, DWORD otherwise) {
  DWORD v = 0, bytes = sizeof(v);
  return RegGetValueW(HKEY_CURRENT_USER, kSettings, name, RRF_RT_REG_DWORD, nullptr, &v, &bytes) == ERROR_SUCCESS ? v : otherwise;
}

}  // namespace

bool PickStart(int argc, wchar_t** argv) {
  if (argc < 4) return false;
  g_in = reinterpret_cast<HANDLE>(static_cast<ULONG_PTR>(_wcstoui64(argv[2], nullptr, 10)));
  g_out = reinterpret_cast<HANDLE>(static_cast<ULONG_PTR>(_wcstoui64(argv[3], nullptr, 10)));
  if (GetFileType(g_in) != FILE_TYPE_PIPE || GetFileType(g_out) != FILE_TYPE_PIPE) return false;
  size_t end;
  while ((end = g_rest.find("\n\n")) == std::string::npos) {
    if (!ReadMore()) return false;
  }
  g_request = g_rest.substr(0, end + 1);
  g_rest.erase(0, end + 2);
  return true;
}

bool PickOn() { return !g_request.empty(); }
const std::string& PickRequest() { return g_request; }

void PickPlace(HWND window) {
  HWND owner = Owner();
  if (owner) {
    // Stays in front of it, and has no button of its own in the taskbar.
    SetWindowLongPtrW(window, GWLP_HWNDPARENT, reinterpret_cast<LONG_PTR>(owner));
    SetWindowLongPtrW(window, GWL_STYLE, GetWindowLongPtrW(window, GWL_STYLE) & ~static_cast<LONG_PTR>(WS_MINIMIZEBOX));
  }
  POINT mouse = {};
  GetCursorPos(&mouse);
  const HMONITOR monitor = owner && !IsIconic(owner) ? MonitorFromWindow(owner, MONITOR_DEFAULTTONEAREST) : MonitorFromPoint(mouse, MONITOR_DEFAULTTONEAREST);
  MONITORINFO info = {sizeof(info)};
  GetMonitorInfoW(monitor, &info);
  RECT around = info.rcWork, own;
  if (owner && !IsIconic(owner) && GetWindowRect(owner, &own)) around = own;
  // Moved there first, so that its scale is that screen's.
  SetWindowPos(window, nullptr, info.rcWork.left, info.rcWork.top, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
  const int dpi = static_cast<int>(GetDpiForWindow(window));
  const int w = std::min(MulDiv(static_cast<int>(Setting(L"Width", 1040)), dpi, 96), static_cast<int>(info.rcWork.right - info.rcWork.left));
  const int h = std::min(MulDiv(static_cast<int>(Setting(L"Height", 660)), dpi, 96), static_cast<int>(info.rcWork.bottom - info.rcWork.top));
  const int x = std::clamp(static_cast<int>(around.left + around.right - w) / 2, static_cast<int>(info.rcWork.left), static_cast<int>(info.rcWork.right) - w);
  const int y = std::clamp(static_cast<int>(around.top + around.bottom - h) / 2, static_cast<int>(info.rcWork.top), static_cast<int>(info.rcWork.bottom) - h);
  SetWindowPos(window, nullptr, x, y, w, h, SWP_NOZORDER | SWP_NOACTIVATE);
}

void PickReady(HWND window) {
  PickSend("ready\t" + std::to_string(reinterpret_cast<ULONG_PTR>(window)) + "\n");
  SetForegroundWindow(window);
  std::thread([window] {
    for (;;) {
      size_t end;
      while ((end = g_rest.find('\n')) == std::string::npos) {
        // The other program is gone, or done.
        if (!ReadMore()) {
          PostMessageW(window, kPickLine, 0, reinterpret_cast<LPARAM>(new std::string("close")));
          return;
        }
      }
      PostMessageW(window, kPickLine, 0, reinterpret_cast<LPARAM>(new std::string(g_rest.substr(0, end))));
      g_rest.erase(0, end + 1);
    }
  }).detach();
}

void PickSend(const std::string& text) {
  if (text.rfind("windows\n", 0) == 0 || text.rfind("cancel\n", 0) == 0) g_answered = true;
  DWORD n = 0;
  WriteFile(g_out, text.data(), static_cast<DWORD>(text.size()), &n, nullptr);
}

void PickEnd(HWND window) {
  if (!IsIconic(window) && !IsZoomed(window)) {
    RECT r;
    GetWindowRect(window, &r);
    const int dpi = static_cast<int>(GetDpiForWindow(window));
    const DWORD w = MulDiv(r.right - r.left, 96, dpi), h = MulDiv(r.bottom - r.top, 96, dpi);
    RegSetKeyValueW(HKEY_CURRENT_USER, kSettings, L"Width", REG_DWORD, &w, sizeof(w));
    RegSetKeyValueW(HKEY_CURRENT_USER, kSettings, L"Height", REG_DWORD, &h, sizeof(h));
  }
  // Before this window is gone, or Windows would bring some other one forward.
  if (HWND owner = Owner()) {
    if (Field("block") == "1") EnableWindow(owner, TRUE);
    // Also where the program itself keeps its window disabled a moment longer.
    if (GetForegroundWindow() == window) SetForegroundWindow(owner);
  }
  if (!g_answered) PickSend("cancel\n");
}
