#include "share.h"

#include <shobjidl_core.h>
#include <unknwn.h>

#include <winrt/Windows.ApplicationModel.DataTransfer.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Storage.h>

namespace dt = winrt::Windows::ApplicationModel::DataTransfer;
namespace st = winrt::Windows::Storage;

namespace {

winrt::event_token g_requested{};

winrt::fire_and_forget Show(HWND window, std::vector<std::wstring> paths, std::wstring title, std::function<void(bool)> done) {
  winrt::apartment_context ui;
  bool shown = false;
  try {
    auto items = winrt::single_threaded_vector<st::IStorageItem>();
    for (const auto& p : paths) items.Append(co_await st::StorageFile::GetFileFromPathAsync(p));
    co_await ui;
    auto interop = winrt::get_activation_factory<dt::DataTransferManager, IDataTransferManagerInterop>();
    dt::DataTransferManager manager{nullptr};
    winrt::check_hresult(interop->GetForWindow(window, winrt::guid_of<dt::DataTransferManager>(), winrt::put_abi(manager)));
    // The window keeps one manager, so the files of the last time must go.
    if (g_requested) manager.DataRequested(g_requested);
    g_requested = manager.DataRequested([items, title](const dt::DataTransferManager&, const dt::DataRequestedEventArgs& e) {
      auto data = e.Request().Data();
      data.Properties().Title(title);
      data.SetStorageItems(items, true);
      data.RequestedOperation(dt::DataPackageOperation::Copy);
    });
    winrt::check_hresult(interop->ShowShareUIForWindow(window));
    shown = true;
  } catch (const winrt::hresult_error&) {
  }
  // A file that could not be opened leaves us on another thread.
  co_await ui;
  done(shown);
}

}  // namespace

void ShowShareWindow(HWND window, std::vector<std::wstring> paths, std::wstring title, std::function<void(bool)> done) {
  Show(window, std::move(paths), std::move(title), std::move(done));
}
