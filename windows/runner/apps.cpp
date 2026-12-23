#include "apps.h"

#include <shellapi.h>
#include <shlobj.h>
#include <shlwapi.h>
#include <shobjidl.h>
#include <wrl/client.h>

#include <algorithm>

using Microsoft::WRL::ComPtr;

namespace {

constexpr int kIcon = 64;

std::wstring Take(PWSTR s) {
  std::wstring out = s ? s : L"";
  CoTaskMemFree(s);
  return out;
}

bool Same(const std::wstring& a, const std::wstring& b) { return _wcsicmp(a.c_str(), b.c_str()) == 0; }

std::wstring Extension(const std::wstring& path) { return PathFindExtensionW(path.c_str()); }

bool IsProgram(const std::wstring& id) {
  return !PathIsRelativeW(id.c_str()) && Same(Extension(id), L".exe") && PathFileExistsW(id.c_str()) && !PathIsDirectoryW(id.c_str());
}

std::wstring Ask(ASSOCSTR what, const std::wstring& ext) {
  // Without this flag Windows answers with its own "choose a program" window.
  constexpr ASSOCF kFlags = ASSOCF_INIT_IGNOREUNKNOWN;
  DWORD n = 0;
  if (ext.empty() || FAILED(AssocQueryStringW(kFlags, what, ext.c_str(), nullptr, nullptr, &n)) || n == 0) return L"";
  std::wstring s(n, 0);
  if (FAILED(AssocQueryStringW(kFlags, what, ext.c_str(), nullptr, s.data(), &n))) return L"";
  s.resize(wcsnlen(s.data(), s.size()));
  return s;
}

std::vector<uint8_t> IconAt(const std::wstring& file, int index) {
  ComPtr<IWICImagingFactory> wic;
  if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&wic)))) return {};
  if (!file.empty() && file[0] == L'@') {
    // Store programs name a picture inside their package.
    wchar_t png[MAX_PATH * 2];
    ComPtr<IWICBitmapDecoder> decoder;
    ComPtr<IWICBitmapFrameDecode> frame;
    if (FAILED(SHLoadIndirectString(file.c_str(), png, ARRAYSIZE(png), nullptr)) ||
        FAILED(wic->CreateDecoderFromFilename(png, nullptr, GENERIC_READ, WICDecodeMetadataCacheOnDemand, &decoder)) ||
        FAILED(decoder->GetFrame(0, &frame))) {
      return {};
    }
    return PngOf(wic.Get(), frame.Get());
  }
  HICON icon = nullptr;
  if (FAILED(SHDefExtractIconW(file.c_str(), index, 0, &icon, nullptr, kIcon)) || !icon) return {};
  ComPtr<IWICBitmap> bitmap;
  std::vector<uint8_t> out;
  if (SUCCEEDED(wic->CreateBitmapFromHICON(icon, &bitmap))) out = PngOf(wic.Get(), bitmap.Get());
  DestroyIcon(icon);
  return out;
}

struct Handler {
  ComPtr<IAssocHandler> handler;
  std::wstring id, name;
  bool recommended;
};

std::vector<Handler> Handlers(const std::wstring& ext) {
  std::vector<Handler> out;
  ComPtr<IEnumAssocHandlers> all;
  if (ext.empty() || FAILED(SHAssocEnumHandlers(ext.c_str(), ASSOC_FILTER_NONE, &all))) return out;
  ComPtr<IAssocHandler> h;
  while (all->Next(1, h.ReleaseAndGetAddressOf(), nullptr) == S_OK) {
    PWSTR id = nullptr, name = nullptr;
    h->GetName(&id);
    h->GetUIName(&name);
    Handler x{h, Take(id), Take(name), h->IsRecommended() == S_OK};
    if (x.id.empty() || x.name.empty()) continue;
    if (std::any_of(out.begin(), out.end(), [&](const Handler& o) { return Same(o.id, x.id) || o.name == x.name; })) continue;
    out.push_back(std::move(x));
  }
  std::stable_partition(out.begin(), out.end(), [](const Handler& x) { return x.recommended; });
  return out;
}

FileApp Describe(const Handler& h) {
  FileApp a{h.id, h.name, {}};
  PWSTR file = nullptr;
  int index = 0;
  if (SUCCEEDED(h.handler->GetIconLocation(&file, &index))) a.icon = IconAt(Take(file), index);
  return a;
}

FileApp DescribeProgram(const std::wstring& exe) {
  FileApp a{exe, L"", IconAt(exe, 0)};
  ComPtr<IShellItem2> item;
  // System.FileDescription, the name a program gives itself.
  constexpr PROPERTYKEY kDescription = {{0x0CEF7D53, 0xFA64, 0x11D1, {0xA2, 0x03, 0x00, 0x00, 0xF8, 0x1F, 0xED, 0xEE}}, 3};
  PWSTR text = nullptr;
  if (SUCCEEDED(SHCreateItemFromParsingName(exe.c_str(), nullptr, IID_PPV_ARGS(&item))) &&
      SUCCEEDED(item->GetString(kDescription, &text))) {
    a.name = Take(text);
  }
  if (a.name.empty()) {
    a.name = PathFindFileNameW(exe.c_str());
    a.name.resize(a.name.size() - 4);
  }
  return a;
}

// The program Windows would use, and which of the handlers it is.
bool Usual(const std::wstring& ext, const std::vector<Handler>& handlers, FileApp* out, const Handler** which) {
  *which = nullptr;
  const std::wstring name = Ask(ASSOCSTR_FRIENDLYAPPNAME, ext), exe = Ask(ASSOCSTR_EXECUTABLE, ext);
  // "%1" is a file that runs by itself, such as a .bat.
  if (name.empty() || exe.rfind(L"%", 0) == 0 || Same(PathFindFileNameW(exe.c_str()), L"OpenWith.exe")) return false;
  for (const auto& h : handlers) {
    if (h.name == name || (!exe.empty() && Same(h.id, exe))) {
      *which = &h;
      break;
    }
  }
  *out = {L"", name, *which ? Describe(**which).icon : std::vector<uint8_t>()};
  if (out->icon.empty() && !exe.empty()) out->icon = IconAt(exe, 0);
  return true;
}

}  // namespace

std::vector<uint8_t> PngOf(IWICImagingFactory* wic, IWICBitmapSource* picture) {
  std::vector<uint8_t> out;
  ComPtr<IStream> stream;
  ComPtr<IWICBitmapEncoder> enc;
  ComPtr<IWICBitmapFrameEncode> frame;
  if (SUCCEEDED(CreateStreamOnHGlobal(nullptr, TRUE, &stream)) &&
      SUCCEEDED(wic->CreateEncoder(GUID_ContainerFormatPng, nullptr, &enc)) &&
      SUCCEEDED(enc->Initialize(stream.Get(), WICBitmapEncoderNoCache)) &&
      SUCCEEDED(enc->CreateNewFrame(&frame, nullptr)) && SUCCEEDED(frame->Initialize(nullptr)) &&
      SUCCEEDED(frame->WriteSource(picture, nullptr)) && SUCCEEDED(frame->Commit()) && SUCCEEDED(enc->Commit())) {
    HGLOBAL h = nullptr;
    STATSTG st = {};
    if (SUCCEEDED(GetHGlobalFromStream(stream.Get(), &h)) && SUCCEEDED(stream->Stat(&st, STATFLAG_NONAME))) {
      if (auto* p = static_cast<uint8_t*>(GlobalLock(h))) {
        out.assign(p, p + st.cbSize.QuadPart);
        GlobalUnlock(h);
      }
    }
  }
  return out;
}

bool AppFor(const std::wstring& path, const std::wstring& id, FileApp* out) {
  const auto handlers = Handlers(Extension(path));
  if (id.empty()) {
    const Handler* which;
    return Usual(Extension(path), handlers, out, &which);
  }
  for (const auto& h : handlers) {
    if (!Same(h.id, id)) continue;
    *out = Describe(h);
    return true;
  }
  if (!IsProgram(id)) return false;
  *out = DescribeProgram(id);
  return true;
}

std::vector<FileApp> AppsFor(const std::wstring& path) {
  const std::wstring ext = Extension(path);
  const auto handlers = Handlers(ext);
  std::vector<FileApp> out;
  FileApp usual;
  const Handler* which;
  if (Usual(ext, handlers, &usual, &which)) out.push_back(std::move(usual));
  for (const auto& h : handlers) {
    if (&h != which) out.push_back(Describe(h));
  }
  return out;
}

bool OpenIn(HWND window, const std::wstring& path, const std::wstring& id) {
  for (const auto& h : Handlers(Extension(path))) {
    if (!Same(h.id, id)) continue;
    ComPtr<IShellItem> item;
    ComPtr<IDataObject> data;
    return SUCCEEDED(SHCreateItemFromParsingName(path.c_str(), nullptr, IID_PPV_ARGS(&item))) &&
           SUCCEEDED(item->BindToHandler(nullptr, BHID_DataObject, IID_PPV_ARGS(&data))) && SUCCEEDED(h.handler->Invoke(data.Get()));
  }
  if (!IsProgram(id)) return false;
  // File names cannot hold a quotation mark.
  const std::wstring args = L"\"" + path + L"\"", dir = path.substr(0, path.find_last_of(L'\\'));
  return reinterpret_cast<INT_PTR>(ShellExecuteW(window, nullptr, id.c_str(), args.c_str(), dir.c_str(), SW_SHOWNORMAL)) > 32;
}

bool PickApp(HWND window, FileApp* out) {
  ComPtr<IFileOpenDialog> dialog;
  if (FAILED(CoCreateInstance(CLSID_FileOpenDialog, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&dialog)))) return false;
  DWORD options = 0;
  dialog->GetOptions(&options);
  dialog->SetOptions(options | FOS_FORCEFILESYSTEM | FOS_FILEMUSTEXIST);
  const COMDLG_FILTERSPEC programs = {L"*.exe", L"*.exe"};
  dialog->SetFileTypes(1, &programs);
  ComPtr<IShellItem> start, item;
  if (SUCCEEDED(SHGetKnownFolderItem(FOLDERID_ProgramFiles, KF_FLAG_DEFAULT, nullptr, IID_PPV_ARGS(&start)))) dialog->SetDefaultFolder(start.Get());
  PWSTR path = nullptr;
  if (FAILED(dialog->Show(window)) || FAILED(dialog->GetResult(&item)) || FAILED(item->GetDisplayName(SIGDN_FILESYSPATH, &path))) return false;
  const std::wstring exe = Take(path);
  if (!IsProgram(exe)) return false;
  *out = DescribeProgram(exe);
  return true;
}
