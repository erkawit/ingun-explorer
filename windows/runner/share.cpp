#include "share.h"

#include <windows.h>
#include <shellapi.h>
#include <servprov.h>
#include <oleidl.h>
#include <shlwapi.h>
#include <shlobj.h>
#include <shobjidl_core.h>
#include <cstdlib>
#include <unknwn.h>

#include <winrt/Windows.ApplicationModel.DataTransfer.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Storage.h>

namespace dt = winrt::Windows::ApplicationModel::DataTransfer;
namespace st = winrt::Windows::Storage;

#include <cstdio>
static void Log(const char* s, long hr = 0) { FILE* f = nullptr; if (fopen_s(&f, "C:\\Users\\Public\\share.log", "a") == 0 && f) { fprintf(f, "%s %08lx\n", s, hr); fclose(f); } }
namespace {

winrt::event_token g_requested{};

// Tells the command which window it belongs to.
struct Site : winrt::implements<Site, IServiceProvider, IOleWindow> {
  explicit Site(HWND window) : window_(window) {}
  HRESULT __stdcall QueryService(REFGUID service, REFIID id, void** out) noexcept override {
    wchar_t a[64], b[64]; char line[200];
    StringFromGUID2(service, a, 64); StringFromGUID2(id, b, 64);
    snprintf(line, sizeof line, "service %ls %ls", a, b); Log(line);
    return QueryInterface(id, out);
  }
  HRESULT __stdcall GetWindow(HWND* out) noexcept override { Log("GetWindow"); *out = window_; return S_OK; }
  HRESULT __stdcall ContextSensitiveHelp(BOOL) noexcept override { return E_NOTIMPL; }
  HWND window_;
};

// File Explorer's own Share command, on these files.
long ShellShare(HWND window, const std::vector<std::wstring>& paths) {
  std::vector<PIDLIST_ABSOLUTE> ids;
  long hr = S_OK;
  for (const auto& p : paths) {
    PIDLIST_ABSOLUTE id = nullptr;
    hr = SHParseDisplayName(p.c_str(), nullptr, &id, 0, nullptr);
    if (FAILED(hr)) break;
    ids.push_back(id);
  }
  winrt::com_ptr<IShellItemArray> items;
  winrt::com_ptr<IContextMenu> menu;
  if (SUCCEEDED(hr)) hr = SHCreateShellItemArrayFromIDLists(static_cast<UINT>(ids.size()), const_cast<LPCITEMIDLIST*>(ids.data()), items.put());
  for (auto id : ids) CoTaskMemFree(id);
  if (SUCCEEDED(hr)) hr = items->BindToHandler(nullptr, BHID_SFUIObject, IID_PPV_ARGS(menu.put()));
  if (FAILED(hr)) return hr;
  UINT share = 0;
  HMENU popup = CreatePopupMenu();
  hr = menu->QueryContextMenu(popup, 0, 1, 0x7fff, CMF_NORMAL);
  for (int i = 0; i < GetMenuItemCount(popup); i++) {
    const UINT id = GetMenuItemID(popup, i);
    char verb[200] = "";
    if (id != 0 && id != UINT(-1)) menu->GetCommandString(id - 1, GCS_VERBA, nullptr, verb, 200);
    if (strcmp(verb, "Windows.ModernShare") == 0) share = id - 1;
  }
  CMINVOKECOMMANDINFOEX info{sizeof(info)};
  info.fMask = CMIC_MASK_UNICODE;
  info.hwnd = window;
  info.lpVerb = MAKEINTRESOURCEA(share);
  info.lpVerbW = MAKEINTRESOURCEW(share);
  info.nShow = SW_SHOWNORMAL;
  auto site = winrt::make<Site>(window);
  Log("set site", IUnknown_SetSite(menu.get(), site.get()));
  hr = menu->InvokeCommand(reinterpret_cast<CMINVOKECOMMANDINFO*>(&info));
  IUnknown_SetSite(menu.get(), nullptr);
  DestroyMenu(popup);
  return hr;
}

winrt::fire_and_forget Show(HWND window, std::vector<std::wstring> paths, std::wstring title, std::function<void(bool)> done) {
  static dt::DataTransferManager keep{nullptr};
  const char* ev = getenv("INGUN_V"); const int v = ev ? atoi(ev) : 0;
  if (v & 8) SetCurrentProcessExplicitAppUserModelID(L"com.ingun.explorer");
  if (v & 256) { Log("shell", ShellShare(window, paths)); done(true); co_return; }
  winrt::apartment_context ui;
  bool shown = false;
  try {
    auto items = winrt::single_threaded_vector<st::IStorageItem>();
    for (const auto& p : paths) items.Append(co_await st::StorageFile::GetFileFromPathAsync(p));
    co_await ui;
    auto interop = winrt::get_activation_factory<dt::DataTransferManager, IDataTransferManagerInterop>();
    dt::DataTransferManager manager{nullptr};
    winrt::check_hresult(interop->GetForWindow(window, winrt::guid_of<dt::DataTransferManager>(), winrt::put_abi(manager)));
    if (v & 1) keep = manager;
    // The window keeps one manager, so the files of the last time must go.
    if (g_requested) manager.DataRequested(g_requested);
    g_requested = manager.DataRequested([items, title, v](const dt::DataTransferManager&, const dt::DataRequestedEventArgs& e) {
      Log("requested");
      try {
      auto data = e.Request().Data();
      data.Properties().Title(title);
      if (v & 16) data.Properties().ApplicationName(L"IngUn Explorer");
      if (v & 32) data.Properties().Description(title);
      if (v & 2) data.SetText(L"hello"); else data.SetStorageItems(items, !(v & 64));
      if (!(v & 4)) data.RequestedOperation(dt::DataPackageOperation::Copy);
      Log("filled");
      } catch (const winrt::hresult_error& x) { Log("handler", x.code()); }
    });
    winrt::check_hresult(interop->ShowShareUIForWindow(window));
    shown = true;
    Log("shown");
  } catch (const winrt::hresult_error& x) {
    Log("failed", x.code());
  }
  // A file that could not be opened leaves us on another thread.
  co_await ui;
  done(shown);
}

}  // namespace

void ShowShareWindow(HWND window, std::vector<std::wstring> paths, std::wstring title, std::function<void(bool)> done) {
  Show(window, std::move(paths), std::move(title), std::move(done));
}
