#include "share.h"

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

winrt::fire_and_forget Show(HWND window, std::vector<std::wstring> paths, std::wstring title, std::function<void(bool)> done) {
  static dt::DataTransferManager keep{nullptr};
  const char* ev = getenv("INGUN_V"); const int v = ev ? atoi(ev) : 0;
  if (v & 8) SetCurrentProcessExplicitAppUserModelID(L"com.ingun.explorer");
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
