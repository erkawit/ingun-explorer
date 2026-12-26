#include "native.h"

#include "pdf.h"
#include "radio.h"

#include <dwmapi.h>
#include <flutter/method_channel.h>
#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>
#include <objidl.h>
#include <shellapi.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <wincodec.h>
#include <wincrypt.h>
#include <windowsx.h>
#include <wrl/client.h>

#include <algorithm>
#include <atomic>
#include <functional>
#include <memory>
#include <string>
#include <thread>
#include <vector>

#include "apps.h"
#include "burn.h"
#include "default.h"
#include "dialog_switch.h"
#include "eject.h"
#include "pick.h"
#include "share.h"
#include "write_image.h"

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;
using Microsoft::WRL::ComPtr;
using Channel = flutter::MethodChannel<EncodableValue>;
using Result = flutter::MethodResult<EncodableValue>;

namespace {

std::unique_ptr<Channel> g_channel;
std::unique_ptr<Channel> g_radio;
HWND g_window = nullptr;
HWND g_view = nullptr;
bool g_dragging_out = false;
bool g_frameless = false;

constexpr UINT kReply = WM_APP + 71;
constexpr UINT kBurnProgress = WM_APP + 73;
constexpr const char* kBurnPhases[] = {"prepare", "erase", "write", "finish", "check"};
constexpr UINT_PTR kSubclass = 71;

std::wstring Wide(const std::string& s) {
  if (s.empty()) return L"";
  int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0);
  std::wstring w(n, 0);
  MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), w.data(), n);
  return w;
}

std::string Narrow(const std::wstring& w) {
  if (w.empty()) return "";
  int n = WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()), nullptr, 0, nullptr, nullptr);
  std::string s(n, 0);
  WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()), s.data(), n, nullptr, nullptr);
  return s;
}

const EncodableValue* Find(const EncodableMap& m, const char* key) {
  auto it = m.find(EncodableValue(key));
  return it == m.end() ? nullptr : &it->second;
}

std::vector<std::wstring> Paths(const EncodableMap& m) {
  std::vector<std::wstring> out;
  if (auto v = Find(m, "paths")) {
    if (auto list = std::get_if<EncodableList>(v)) {
      for (const auto& e : *list) {
        if (auto s = std::get_if<std::string>(&e)) out.push_back(Wide(*s));
      }
    }
  }
  return out;
}

int Number(const EncodableMap& m, const char* key) {
  auto v = Find(m, key);
  auto d = v ? std::get_if<double>(v) : nullptr;
  return d ? static_cast<int>(*d) : 0;
}

EncodableList FromDrop(HDROP drop) {
  EncodableList out;
  UINT n = DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
  for (UINT i = 0; i < n; i++) {
    std::wstring s(DragQueryFileW(drop, i, nullptr, 0) + 1, 0);
    DragQueryFileW(drop, i, s.data(), static_cast<UINT>(s.size()));
    s.pop_back();
    out.push_back(EncodableValue(Narrow(s)));
  }
  return out;
}

// ---- dropping files onto the window

class DropTarget : public IDropTarget {
 public:
  ULONG STDMETHODCALLTYPE AddRef() override { return ++refs_; }
  ULONG STDMETHODCALLTYPE Release() override {
    ULONG n = --refs_;
    if (n == 0) delete this;
    return n;
  }
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID id, void** out) override {
    if (id == IID_IUnknown || id == IID_IDropTarget) {
      *out = static_cast<IDropTarget*>(this);
      AddRef();
      return S_OK;
    }
    *out = nullptr;
    return E_NOINTERFACE;
  }
  HRESULT STDMETHODCALLTYPE DragEnter(IDataObject* data, DWORD keys, POINTL pt, DWORD* effect) override {
    FORMATETC f = {CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
    ok_ = data->QueryGetData(&f) == S_OK;
    return DragOver(keys, pt, effect);
  }
  HRESULT STDMETHODCALLTYPE DragOver(DWORD keys, POINTL pt, DWORD* effect) override {
    *effect = Choose(keys, *effect);
    if (ok_) Send("dragOver", pt, nullptr, keys);
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE DragLeave() override {
    POINTL none = {};
    if (ok_) Send("dragLeave", none, nullptr, 0);
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE Drop(IDataObject* data, DWORD keys, POINTL pt, DWORD* effect) override {
    if (!ok_) {
      *effect = DROPEFFECT_NONE;
      return S_OK;
    }
    FORMATETC f = {CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
    STGMEDIUM m = {};
    if (SUCCEEDED(data->GetData(&f, &m))) {
      EncodableList list = FromDrop(static_cast<HDROP>(m.hGlobal));
      ReleaseStgMedium(&m);
      Send("dragDrop", pt, &list, keys);
    }
    // Always answer "copy": we move files ourselves, and a source told
    // "move" would delete the originals a second time.
    *effect = DROPEFFECT_COPY;
    return S_OK;
  }

 private:
  DWORD Choose(DWORD, DWORD allowed) const {
    if (!ok_) return DROPEFFECT_NONE;
    return allowed & DROPEFFECT_COPY ? DROPEFFECT_COPY : (allowed & DROPEFFECT_MOVE ? DROPEFFECT_MOVE : DROPEFFECT_LINK);
  }
  void Send(const char* what, POINTL pt, EncodableList* paths, DWORD keys) {
    if (!g_channel) return;
    POINT p = {pt.x, pt.y};
    ScreenToClient(g_view, &p);
    EncodableMap a;
    a[EncodableValue("x")] = EncodableValue(static_cast<double>(p.x));
    a[EncodableValue("y")] = EncodableValue(static_cast<double>(p.y));
    if (paths) a[EncodableValue("paths")] = EncodableValue(*paths);
    if (keys & MK_SHIFT) a[EncodableValue("move")] = EncodableValue(true);
    if (keys & MK_CONTROL) a[EncodableValue("move")] = EncodableValue(false);
    g_channel->InvokeMethod(what, std::make_unique<EncodableValue>(a));
  }
  std::atomic<ULONG> refs_{1};
  bool ok_ = false;
};

// ---- dragging files out of the window

ComPtr<IDataObject> DataFor(const std::vector<std::wstring>& paths) {
  std::vector<PIDLIST_ABSOLUTE> ids;
  for (const auto& p : paths) {
    PIDLIST_ABSOLUTE id = nullptr;
    if (SUCCEEDED(SHParseDisplayName(p.c_str(), nullptr, &id, 0, nullptr))) ids.push_back(id);
  }
  ComPtr<IDataObject> data;
  ComPtr<IShellItemArray> items;
  if (!ids.empty() &&
      SUCCEEDED(SHCreateShellItemArrayFromIDLists(static_cast<UINT>(ids.size()),
                                                  const_cast<PCIDLIST_ABSOLUTE_ARRAY>(ids.data()), &items))) {
    items->BindToHandler(nullptr, BHID_DataObject, IID_PPV_ARGS(&data));
  }
  for (auto id : ids) CoTaskMemFree(id);
  return data;
}

void StartDrag(const std::vector<std::wstring>& paths) {
  if (g_dragging_out || !(GetAsyncKeyState(VK_LBUTTON) & 0x8000)) return;
  ComPtr<IDataObject> data = DataFor(paths);
  if (!data) return;
  g_dragging_out = true;
  // Flutter holds the mouse while a button is down; the system drag needs it.
  ReleaseCapture();
  DWORD effect = 0;
  SHDoDragDrop(g_window, data.Get(), nullptr, DROPEFFECT_COPY | DROPEFFECT_LINK, &effect);
  g_dragging_out = false;
  // The drag swallowed the button release; Flutter must still hear of it.
  POINT p;
  GetCursorPos(&p);
  ScreenToClient(g_view, &p);
  PostMessage(g_view, WM_LBUTTONUP, 0, MAKELPARAM(p.x, p.y));
}

// ---- clipboard

void SetClipboard(const std::vector<std::wstring>& paths, bool cut) {
  std::wstring joined;
  for (const auto& p : paths) joined.append(p).push_back(L'\0');
  joined.push_back(L'\0');
  size_t bytes = sizeof(DROPFILES) + joined.size() * sizeof(wchar_t);
  HGLOBAL h = GlobalAlloc(GHND, bytes);
  if (!h) return;
  auto* d = static_cast<DROPFILES*>(GlobalLock(h));
  d->pFiles = sizeof(DROPFILES);
  d->fWide = TRUE;
  memcpy(d + 1, joined.data(), joined.size() * sizeof(wchar_t));
  GlobalUnlock(h);
  HGLOBAL e = GlobalAlloc(GHND, sizeof(DWORD));
  if (e) {
    *static_cast<DWORD*>(GlobalLock(e)) = cut ? DROPEFFECT_MOVE : DROPEFFECT_COPY;
    GlobalUnlock(e);
  }
  if (OpenClipboard(g_window)) {
    EmptyClipboard();
    if (SetClipboardData(CF_HDROP, h)) h = nullptr;
    if (e && SetClipboardData(RegisterClipboardFormatW(CFSTR_PREFERREDDROPEFFECT), e)) e = nullptr;
    CloseClipboard();
  }
  if (h) GlobalFree(h);
  if (e) GlobalFree(e);
}

EncodableList GetClipboard() {
  EncodableList out;
  if (!IsClipboardFormatAvailable(CF_HDROP) || !OpenClipboard(g_window)) return out;
  if (HANDLE h = GetClipboardData(CF_HDROP)) out = FromDrop(static_cast<HDROP>(h));
  CloseClipboard();
  return out;
}

// ---- thumbnails

std::vector<uint8_t> Thumbnail(const std::wstring& path, int size) {
  std::vector<uint8_t> out;
  ComPtr<IShellItemImageFactory> shell;
  if (FAILED(SHCreateItemFromParsingName(path.c_str(), nullptr, IID_PPV_ARGS(&shell)))) return out;
  HBITMAP bmp = nullptr;
  // Real pictures only; for plain icons the app draws its own.
  if (FAILED(shell->GetImage({size, size}, SIIGBF_THUMBNAILONLY | SIIGBF_BIGGERSIZEOK, &bmp))) return out;
  ComPtr<IWICImagingFactory> wic;
  ComPtr<IWICBitmap> src;
  if (SUCCEEDED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&wic))) &&
      SUCCEEDED(wic->CreateBitmapFromHBITMAP(bmp, nullptr, WICBitmapIgnoreAlpha, &src))) {
    out = PngOf(wic.Get(), src.Get());
  }
  DeleteObject(bmp);
  return out;
}

EncodableValue Encoded(const FileApp& a) {
  return EncodableValue(EncodableMap{{EncodableValue("id"), EncodableValue(Narrow(a.id))},
                                     {EncodableValue("name"), EncodableValue(Narrow(a.name))},
                                     {EncodableValue("icon"), a.icon.empty() ? EncodableValue() : EncodableValue(a.icon)}});
}

struct Reply {
  std::unique_ptr<Result> result;
  EncodableValue value;
};

// Does slow work on a thread of its own. The answer goes back through the
// window, because replies must come from its thread.
template <typename Work>
void Background(std::unique_ptr<Result> result, Work work) {
  auto* reply = new Reply{std::move(result), {}};
  HWND view = g_view;
  std::thread([reply, view, work] {
    reply->value = work();
    // Without a window left there is nobody to answer.
    PostMessage(view, kReply, 0, reinterpret_cast<LPARAM>(reply));
  }).detach();
}

// The installer's window: fixed size, centered, and drawn by Flutter up to the
// edge. The caption style stays, for the system's shadow and round corners.
void SetupWindow(int width, int height) {
  g_frameless = true;
  SetWindowLongPtr(g_window, GWL_STYLE,
                   GetWindowLongPtr(g_window, GWL_STYLE) & ~static_cast<LONG_PTR>(WS_THICKFRAME | WS_MAXIMIZEBOX));
  MONITORINFO mi{sizeof(mi)};
  GetMonitorInfo(MonitorFromWindow(g_window, MONITOR_DEFAULTTONEAREST), &mi);
  const int dpi = static_cast<int>(GetDpiForWindow(g_window));
  const int dw = mi.rcWork.right - mi.rcWork.left, dh = mi.rcWork.bottom - mi.rcWork.top;
  const int w = std::min(MulDiv(width, dpi, 96), dw), h = std::min(MulDiv(height, dpi, 96), dh);
  const int round = 2;  // DWMWCP_ROUND, on Windows 11
  DwmSetWindowAttribute(g_window, 33 /* DWMWA_WINDOW_CORNER_PREFERENCE */, &round, sizeof(round));
  const MARGINS edge{0, 0, 0, 1};
  DwmExtendFrameIntoClientArea(g_window, &edge);
  SetWindowPos(g_window, nullptr, mi.rcWork.left + (dw - w) / 2, mi.rcWork.top + (dh - h) / 2, w, h,
               SWP_FRAMECHANGED | SWP_NOZORDER | SWP_NOACTIVATE);
}

std::wstring PickFolder() {
  ComPtr<IFileOpenDialog> dialog;
  if (FAILED(CoCreateInstance(CLSID_FileOpenDialog, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&dialog)))) return L"";
  DWORD options = 0;
  dialog->GetOptions(&options);
  dialog->SetOptions(options | FOS_PICKFOLDERS | FOS_FORCEFILESYSTEM);
  ComPtr<IShellItem> item;
  PWSTR path = nullptr;
  if (FAILED(dialog->Show(g_window)) || FAILED(dialog->GetResult(&item)) ||
      FAILED(item->GetDisplayName(SIGDN_FILESYSPATH, &path))) {
    return L"";
  }
  std::wstring out(path);
  CoTaskMemFree(path);
  return out;
}

LRESULT CALLBACK ViewProc(HWND h, UINT msg, WPARAM w, LPARAM l, UINT_PTR, DWORD_PTR) {
  if (msg == kReply) {
    // Replies must come from the window's own thread.
    std::unique_ptr<Reply> r(reinterpret_cast<Reply*>(l));
    r->result->Success(r->value);
    return 0;
  }
  if (msg == kBurnProgress) {
    if (g_channel) {
      g_channel->InvokeMethod("burnProgress", std::make_unique<EncodableValue>(EncodableMap{
                                                  {EncodableValue("phase"), EncodableValue(std::string(kBurnPhases[w]))},
                                                  {EncodableValue("part"), EncodableValue(static_cast<double>(l) / 10000)}}));
    }
    return 0;
  }
  return DefSubclassProc(h, msg, w, l);
}

// One at a time: the app does not start a second.
std::atomic<bool> g_burn_stop{false};

bool BurnReport(const char* phase, double part) {
  for (WPARAM i = 0; i < std::size(kBurnPhases); i++) {
    if (strcmp(phase, kBurnPhases[i]) == 0) PostMessage(g_view, kBurnProgress, i, static_cast<LPARAM>(part * 10000));
  }
  return !g_burn_stop;
}

EncodableValue BurnResult(const std::string& r) {
  const bool known = r == "ok" || r == "busy" || r == "cancelled" || r == "different";
  return EncodableValue(EncodableMap{{EncodableValue("state"), EncodableValue(known ? r : "failed")}, {EncodableValue("why"), EncodableValue(known ? "" : r)}});
}

void HandleCall(const flutter::MethodCall<EncodableValue>& call, std::unique_ptr<Result> result) {
  static const EncodableMap kNone;
  const auto* args = call.arguments() ? std::get_if<EncodableMap>(call.arguments()) : nullptr;
  const EncodableMap& a = args ? *args : kNone;
  const std::string& name = call.method_name();

  if (name == "titleBar") {
    auto v = Find(a, "dark");
    BOOL dark = v && std::get<bool>(*v);
    DwmSetWindowAttribute(g_window, 20 /* DWMWA_USE_IMMERSIVE_DARK_MODE */, &dark, sizeof(dark));
    result->Success();
  } else if (name == "startDrag") {
    // Answer first: the drag blocks until the mouse button is released.
    result->Success();
    StartDrag(Paths(a));
  } else if (name == "getClipboard") {
    result->Success(EncodableValue(GetClipboard()));
  } else if (name == "setClipboard") {
    auto v = Find(a, "cut");
    SetClipboard(Paths(a), v && std::get<bool>(*v));
    result->Success();
  } else if (name == "thumb") {
    auto path = Find(a, "path"), size = Find(a, "size");
    if (!path || !size) return result->Error("args");
    std::wstring w = Wide(std::get<std::string>(*path));
    int n = std::get<int32_t>(*size);
    Background(std::move(result), [w, n] {
      std::vector<uint8_t> png;
      if (SUCCEEDED(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED))) {
        png = Thumbnail(w, n);
        CoUninitialize();
      }
      return png.empty() ? EncodableValue() : EncodableValue(png);
    });
  } else if (name == "appFor" || name == "appsFor") {
    auto path = Find(a, "path"), id = Find(a, "app");
    if (!path) return result->Error("args");
    const bool all = name == "appsFor";
    std::wstring w = Wide(std::get<std::string>(*path)), app = id ? Wide(std::get<std::string>(*id)) : L"";
    Background(std::move(result), [w, app, all] {
      EncodableValue out;
      if (FAILED(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED))) return out;
      if (all) {
        EncodableList list;
        for (const auto& x : AppsFor(w)) list.push_back(Encoded(x));
        out = EncodableValue(list);
      } else {
        FileApp one;
        if (AppFor(w, app, &one)) out = Encoded(one);
      }
      CoUninitialize();
      return out;
    });
  } else if (name == "openIn") {
    auto path = Find(a, "path"), id = Find(a, "app");
    if (!path || !id) return result->Error("args");
    result->Success(EncodableValue(OpenIn(g_window, Wide(std::get<std::string>(*path)), Wide(std::get<std::string>(*id)))));
  } else if (name == "pickApp") {
    FileApp one;
    result->Success(PickApp(g_window, &one) ? Encoded(one) : EncodableValue());
  } else if (name == "pdfPages") {
    auto path = Find(a, "path");
    if (!path) return result->Error("args");
    std::wstring w = Wide(std::get<std::string>(*path));
    Background(std::move(result), [w] {
      auto sizes = PdfPages(w);
      return sizes.empty() ? EncodableValue() : EncodableValue(sizes);
    });
  } else if (name == "pdfPage") {
    auto path = Find(a, "path"), page = Find(a, "page"), width = Find(a, "width");
    if (!path || !page || !width) return result->Error("args");
    std::wstring w = Wide(std::get<std::string>(*path));
    int i = std::get<int32_t>(*page), n = std::get<int32_t>(*width);
    Background(std::move(result), [w, i, n] {
      auto png = PdfPage(w, i, n);
      return png.empty() ? EncodableValue() : EncodableValue(png);
    });
  } else if (name == "shareSheet") {
    auto v = Find(a, "title");
    std::shared_ptr<Result> reply = std::move(result);
    ShowShareWindow(g_window, Paths(a), v ? Wide(std::get<std::string>(*v)) : L"", [reply](bool ok) { reply->Success(EncodableValue(ok)); });
  } else if (name == "protect" || name == "unprotect") {
    auto v = Find(a, "data");
    auto bytes = v ? std::get_if<std::vector<uint8_t>>(v) : nullptr;
    if (!bytes) return result->Error("args");
    std::vector<uint8_t> copy = *bytes;
    DATA_BLOB in = {static_cast<DWORD>(copy.size()), copy.data()}, out = {};
    BOOL ok = name == "protect"
                  ? CryptProtectData(&in, L"IngUn Explorer", nullptr, nullptr, nullptr, CRYPTPROTECT_UI_FORBIDDEN, &out)
                  : CryptUnprotectData(&in, nullptr, nullptr, nullptr, nullptr, CRYPTPROTECT_UI_FORBIDDEN, &out);
    if (!ok) return result->Error("crypt", "Windows could not process the password");
    std::vector<uint8_t> data(out.pbData, out.pbData + out.cbData);
    SecureZeroMemory(out.pbData, out.cbData);
    LocalFree(out.pbData);
    result->Success(EncodableValue(data));
  } else if (name == "setupWindow") {
    SetupWindow(Number(a, "width"), Number(a, "height"));
    result->Success();
  } else if (name == "dragWindow") {
    // Answer first: moving blocks until the mouse button is released.
    result->Success();
    ReleaseCapture();
    SendMessage(g_window, WM_NCLBUTTONDOWN, HTCAPTION, 0);
  } else if (name == "minimizeWindow") {
    ShowWindow(g_window, SW_MINIMIZE);
    result->Success();
  } else if (name == "pickFolder") {
    const std::wstring picked = PickFolder();
    result->Success(picked.empty() ? EncodableValue() : EncodableValue(Narrow(picked)));
  } else if (name == "drives") {
    Background(std::move(result), [] {
      EncodableList list;
      for (const auto& d : Drives()) {
        list.push_back(EncodableValue(EncodableMap{{EncodableValue("path"), EncodableValue(Narrow(std::wstring(1, d.letter) + L":\\"))},
                                                   {EncodableValue("external"), EncodableValue(d.external)},
                                                   {EncodableValue("empty"), EncodableValue(d.empty)},
                                                   {EncodableValue("disk"), EncodableValue(d.disk)},
                                                   {EncodableValue("remote"), EncodableValue(Narrow(d.remote))}}));
      }
      return EncodableValue(list);
    });
  } else if (name == "eject" || name == "disconnect") {
    auto path = Find(a, "path"), v = Find(a, "force");
    const std::wstring w = path ? Wide(std::get<std::string>(*path)) : L"";
    if (w.empty()) return result->Error("args");
    const wchar_t letter = w[0];
    const bool eject = name == "eject", force = v && std::get<bool>(*v);
    Background(std::move(result), [letter, eject, force] {
      const std::string r = eject ? EjectDrive(letter) : DisconnectDrive(letter, force);
      return EncodableValue(EncodableMap{{EncodableValue("state"), EncodableValue(r == "ok" || r == "busy" ? r : "failed")},
                                         {EncodableValue("why"), EncodableValue(r)}});
    });
  } else if (name == "burners") {
    Background(std::move(result), [] {
      EncodableList list;
      for (const auto& b : Burners()) {
        list.push_back(EncodableValue(EncodableMap{{EncodableValue("id"), EncodableValue(b.id)},
                                                   {EncodableValue("name"), EncodableValue(b.name)},
                                                   {EncodableValue("disc"), EncodableValue(b.disc)},
                                                   {EncodableValue("blank"), EncodableValue(b.blank)},
                                                   {EncodableValue("erasable"), EncodableValue(b.erasable)},
                                                   {EncodableValue("size"), EncodableValue(b.size)}}));
      }
      return EncodableValue(list);
    });
  } else if (name == "burnTargets") {
    Background(std::move(result), [] {
      EncodableList list;
      for (const auto& t : WriteTargets()) {
        EncodableList paths;
        for (wchar_t l : t.letters) paths.push_back(EncodableValue(Narrow(std::wstring(1, l) + L":\\")));
        list.push_back(EncodableValue(EncodableMap{{EncodableValue("device"), EncodableValue(std::to_string(t.disk))},
                                                   {EncodableValue("id"), EncodableValue(t.id)},
                                                   {EncodableValue("name"), EncodableValue(t.name)},
                                                   {EncodableValue("size"), EncodableValue(t.size)},
                                                   {EncodableValue("paths"), EncodableValue(paths)}}));
      }
      return EncodableValue(list);
    });
  } else if (name == "burnFiles" || name == "burnImage" || name == "writeImage") {
    const auto text = [&](const char* key) {
      auto v = Find(a, key);
      const auto* s = v ? std::get_if<std::string>(v) : nullptr;
      return s ? *s : std::string();
    };
    const auto flag = [&](const char* key) {
      auto v = Find(a, key);
      const auto* b = v ? std::get_if<bool>(v) : nullptr;
      return b && *b;
    };
    const std::string id = text("id"), device = text("device");
    const std::wstring path = Wide(text("path")), label = Wide(text("name")), layout = Wide(text("layout"));
    const bool erase = flag("erase"), check = flag("check"), big = flag("big");
    const std::vector<std::wstring> paths = Paths(a);
    g_burn_stop = false;
    Background(std::move(result), [=] {
      if (name == "burnFiles") return BurnResult(BurnFiles(id, paths, label, big, erase, check, BurnReport));
      if (name == "burnImage") return BurnResult(BurnImage(id, path, erase, check, BurnReport));
      return BurnResult(WriteImage(path, layout, atoi(device.c_str()), id, check, BurnReport));
    });
  } else if (name == "burnCancel") {
    g_burn_stop = true;
    result->Success();
  } else if (name == "isDefault") {
    result->Success(DefaultAvailable() || DefaultIsOn() ? EncodableValue(DefaultIsOn()) : EncodableValue());
  } else if (name == "setDefault") {
    auto v = Find(a, "on");
    result->Success(EncodableValue(SetDefault(v && std::get<bool>(*v))));
  } else if (name == "isDialog") {
    result->Success(DefaultAvailable() || DialogIsOn() ? EncodableValue(DialogIsOn()) : EncodableValue());
  } else if (name == "setDialog") {
    auto v = Find(a, "on");
    result->Success(EncodableValue(SetDialog(v && std::get<bool>(*v))));
  } else if (name == "pickRequest") {
    result->Success(EncodableValue(PickRequest()));
  } else if (name == "pickSend") {
    auto text = Find(a, "text");
    if (text) PickSend(std::get<std::string>(*text));
    result->Success();
  } else if (name == "pickClose") {
    PostMessage(g_window, WM_CLOSE, 0, 0);
    result->Success();
  } else if (name == "windowTitle") {
    auto text = Find(a, "text");
    if (text) SetWindowTextW(g_window, Wide(std::get<std::string>(*text)).c_str());
    result->Success();
  } else if (name == "fileTypeKnown") {
    // Whether Windows knows files with this ending, such as ".txt".
    auto text = Find(a, "text");
    HKEY key = nullptr;
    const bool known = text && RegOpenKeyExW(HKEY_CLASSES_ROOT, Wide(std::get<std::string>(*text)).c_str(), 0, KEY_READ, &key) == ERROR_SUCCESS;
    if (key) RegCloseKey(key);
    result->Success(EncodableValue(known));
  } else if (name == "deviceName") {
    wchar_t buf[MAX_COMPUTERNAME_LENGTH + 1];
    DWORD n = MAX_COMPUTERNAME_LENGTH + 1;
    result->Success(EncodableValue(GetComputerNameW(buf, &n) ? Narrow(buf) : "Windows"));
  } else {
    result->NotImplemented();
  }
}

// ---- CloudShare, see radio.h

std::vector<uint8_t> Bytes(const EncodableValue* v) {
  const auto* b = v ? std::get_if<std::vector<uint8_t>>(v) : nullptr;
  return b ? *b : std::vector<uint8_t>();
}

std::string Text(const EncodableMap& m, const char* key) {
  const auto* v = Find(m, key);
  const auto* s = v ? std::get_if<std::string>(v) : nullptr;
  return s ? *s : "";
}

void HandleRadio(const flutter::MethodCall<EncodableValue>& call, std::unique_ptr<Result> owned) {
  std::shared_ptr<Result> result = std::move(owned);
  static const EncodableMap none;
  const auto* args = call.arguments() ? std::get_if<EncodableMap>(call.arguments()) : nullptr;
  const EncodableMap& a = args ? *args : none;
  const std::string& name = call.method_name();
  if (name == "start") {
    const auto* v = Find(a, "visible");
    RadioStart(v && std::get<bool>(*v), [result](std::string state) { result->Success(EncodableValue(state)); });
  } else if (name == "stop") {
    RadioStop();
    result->Success();
  } else if (name == "call") {
    RadioCall(Text(a, "radio"), Bytes(Find(a, "data")), [result](bool ok, std::vector<uint8_t> data, std::string why) {
      if (ok) {
        result->Success(EncodableValue(data));
      } else {
        result->Error("radio", why);
      }
    });
  } else if (name == "host") {
    RadioHost([result](bool ok, std::string ssid, std::string pass) {
      if (!ok) return result->Success();
      result->Success(EncodableValue(EncodableMap{
          {EncodableValue("ssid"), EncodableValue(ssid)}, {EncodableValue("pass"), EncodableValue(pass)}}));
    });
  } else if (name == "join") {
    RadioJoin(Text(a, "ssid"), Text(a, "pass"), [result](bool ok) { result->Success(EncodableValue(ok)); });
  } else if (name == "leave") {
    RadioLeave();
    result->Success();
  } else {
    result->NotImplemented();
  }
}

void StartRadio(flutter::FlutterEngine* engine) {
  g_radio = std::make_unique<Channel>(engine->messenger(), "ingun/radio", &flutter::StandardMethodCodec::GetInstance());
  g_radio->SetMethodCallHandler([](const auto& call, auto result) { HandleRadio(call, std::move(result)); });
  RadioEvents events;
  events.seen = [](std::string who) {
    if (g_radio) g_radio->InvokeMethod("seen", std::make_unique<EncodableValue>(EncodableMap{{EncodableValue("radio"), EncodableValue(who)}}));
  };
  events.state = [](std::string state) {
    if (g_radio) g_radio->InvokeMethod("state", std::make_unique<EncodableValue>(EncodableMap{{EncodableValue("state"), EncodableValue(state)}}));
  };
  events.call = [](std::vector<uint8_t> data, std::function<void(std::vector<uint8_t>)> answer) {
    if (!g_radio) return;
    auto none = [answer] { answer({'{', '}'}); };
    g_radio->InvokeMethod(
        "call", std::make_unique<EncodableValue>(EncodableMap{{EncodableValue("data"), EncodableValue(data)}}),
        std::make_unique<flutter::MethodResultFunctions<EncodableValue>>(
            [answer, none](const EncodableValue* v) {
              auto b = Bytes(v);
              if (b.empty()) none(); else answer(b);
            },
            [none](const std::string&, const std::string&, const EncodableValue*) { none(); }, none));
  };
  RadioInit(events);
}

}  // namespace

bool FramelessWindow() { return g_frameless; }

void OpenPath(const std::string& path) {
  if (g_channel) g_channel->InvokeMethod("openPath", std::make_unique<EncodableValue>(EncodableMap{{EncodableValue("path"), EncodableValue(path)}}));
}

void PickAnswer(const std::string& line) {
  if (g_channel) g_channel->InvokeMethod("pickAnswer", std::make_unique<EncodableValue>(EncodableMap{{EncodableValue("line"), EncodableValue(line)}}));
}

void VolumesChanged() {
  if (g_channel) g_channel->InvokeMethod("volumesChanged", nullptr);
}

void RegisterNative(flutter::FlutterEngine* engine, HWND window, HWND view) {
  g_window = window;
  g_view = view;
  g_channel = std::make_unique<Channel>(engine->messenger(), "ingun/native", &flutter::StandardMethodCodec::GetInstance());
  g_channel->SetMethodCallHandler([](const auto& call, auto result) { HandleCall(call, std::move(result)); });
  if (!PickOn()) StartRadio(engine);
  SetWindowSubclass(view, ViewProc, kSubclass, 0);
  auto* target = new DropTarget();
  RegisterDragDrop(view, target);
  target->Release();
}

void UnregisterNative(HWND view) {
  RevokeDragDrop(view);
  RemoveWindowSubclass(view, ViewProc, kSubclass);
  RadioClose();
  g_radio = nullptr;
  g_channel = nullptr;
}
