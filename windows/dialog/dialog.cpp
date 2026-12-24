// The window that other programs open to choose a file, a folder or a place to
// save, shown by IngUn Explorer.
//
// Windows creates this object in place of its own dialog where the person has
// turned that on (see runner/dialog.cpp). It runs inside every program that
// asks for a file, so it does very little: it keeps Windows' own dialog at
// hand, passes everything on to it, and only when the dialog is to be shown
// does it start IngUnExplorer.exe --pick and wait for the answer. Whatever that
// can't do, or doesn't answer, is left to Windows' own dialog.
//
// The two talk over a pair of pipes, in lines of UTF-8 with tabs between the
// parts; runner/pick.cpp is the other end.
#define NOMINMAX
#include <windows.h>
#include <shlobj.h>
#include <shlwapi.h>
#include <shobjidl.h>

#include <algorithm>
#include <new>
#include <string>
#include <utility>
#include <vector>

namespace {

constexpr wchar_t kSettings[] = L"Software\\IngUn Explorer\\Dialog";
constexpr wchar_t kLast[] = L"Software\\IngUn Explorer\\Dialog\\Last";
// Longer than a slow computer needs to start the app for the first time.
constexpr ULONGLONG kStartLimit = 20000;

// Not in the headers of older SDKs.
constexpr DWORD_PTR kDesktopAppPolicy = 0x00020012;  // PROC_THREAD_ATTRIBUTE_DESKTOP_APP_POLICY
constexpr DWORD kBreakaway = 0x01;                   // PROCESS_CREATION_DESKTOP_APP_BREAKAWAY_ENABLE_PROCESS_TREE

long g_objects = 0;

template <class T>
void Drop(T*& p) {
  if (p) std::exchange(p, nullptr)->Release();
}

std::string Utf8(const std::wstring& w) {
  if (w.empty()) return {};
  const int n = WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()), nullptr, 0, nullptr, nullptr);
  std::string s(n, 0);
  WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()), s.data(), n, nullptr, nullptr);
  return s;
}

std::wstring Wide(const std::string& s) {
  if (s.empty()) return {};
  const int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0);
  std::wstring w(n, 0);
  MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), w.data(), n);
  return w;
}

std::wstring ReadSetting(const wchar_t* key, const wchar_t* name) {
  wchar_t s[2048];
  DWORD bytes = sizeof(s);
  return RegGetValueW(HKEY_CURRENT_USER, key, name, RRF_RT_REG_SZ, nullptr, s, &bytes) == ERROR_SUCCESS ? s : L"";
}

std::wstring PathOf(IShellItem* item) {
  wchar_t* s = nullptr;
  if (!item || FAILED(item->GetDisplayName(SIGDN_FILESYSPATH, &s))) return {};
  std::wstring out = s;
  CoTaskMemFree(s);
  return out;
}

std::wstring Leaf(const std::wstring& path) { return path.substr(path.find_last_of(L"\\/") + 1); }

HRESULT CopyOut(const std::wstring& s, LPWSTR* out) { return out ? SHStrDupW(s.c_str(), out) : E_POINTER; }

// Programs in a sandbox can't start the app, and one that is started with less
// trust than the person has would see too little.
bool Trusted() {
  HANDLE token = nullptr;
  if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token)) return false;
  DWORD contained = 0, n = 0;
  bool ok = GetTokenInformation(token, TokenIsAppContainer, &contained, sizeof(contained), &n) && !contained;
  alignas(TOKEN_MANDATORY_LABEL) BYTE label[128];
  ok = ok && GetTokenInformation(token, TokenIntegrityLevel, label, sizeof(label), &n);
  if (ok) {
    PSID sid = reinterpret_cast<TOKEN_MANDATORY_LABEL*>(label)->Label.Sid;
    ok = *GetSidSubAuthority(sid, *GetSidSubAuthorityCount(sid) - 1) >= SECURITY_MANDATORY_MEDIUM_RID;
  }
  CloseHandle(token);
  return ok;
}

// Lets the shell name a file that isn't there yet, as when saving.
class FileFacts final : public IFileSystemBindData {
 public:
  IFACEMETHODIMP QueryInterface(REFIID id, void** out) override {
    if (!out) return E_POINTER;
    if (id != IID_IUnknown && id != __uuidof(IFileSystemBindData)) {
      *out = nullptr;
      return E_NOINTERFACE;
    }
    *out = static_cast<IFileSystemBindData*>(this);
    AddRef();
    return S_OK;
  }
  IFACEMETHODIMP_(ULONG) AddRef() override { return InterlockedIncrement(&refs_); }
  IFACEMETHODIMP_(ULONG) Release() override {
    const long n = InterlockedDecrement(&refs_);
    if (!n) delete this;
    return n;
  }
  IFACEMETHODIMP SetFindData(const WIN32_FIND_DATAW*) override { return S_OK; }
  IFACEMETHODIMP GetFindData(WIN32_FIND_DATAW* out) override {
    ZeroMemory(out, sizeof(*out));
    out->dwFileAttributes = FILE_ATTRIBUTE_NORMAL;
    return S_OK;
  }

 private:
  ~FileFacts() = default;
  long refs_ = 1;
};

HRESULT ItemFor(const std::wstring& path, REFIID id, void** out) {
  HRESULT hr = SHCreateItemFromParsingName(path.c_str(), nullptr, id, out);
  if (SUCCEEDED(hr)) return hr;
  IBindCtx* context = nullptr;
  hr = CreateBindCtx(0, &context);
  if (FAILED(hr)) return hr;
  if (auto* facts = new (std::nothrow) FileFacts) {
    wchar_t key[] = L"File System Bind Data";  // STR_FILE_SYS_BIND_DATA
    context->RegisterObjectParam(key, facts);
    facts->Release();
  }
  hr = SHCreateItemFromParsingName(path.c_str(), context, id, out);
  context->Release();
  return hr;
}

// Where a shortcut leads, or nothing.
std::wstring Target(const std::wstring& path) {
  if (path.size() < 5 || _wcsicmp(path.c_str() + path.size() - 4, L".lnk") != 0) return {};
  IShellLinkW* link = nullptr;
  IPersistFile* file = nullptr;
  wchar_t to[MAX_PATH] = L"";
  if (SUCCEEDED(CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&link)))) {
    if (SUCCEEDED(link->QueryInterface(IID_PPV_ARGS(&file))) && SUCCEEDED(file->Load(path.c_str(), STGM_READ))) {
      if (link->GetPath(to, MAX_PATH, nullptr, 0) != S_OK) to[0] = 0;
    }
  }
  Drop(file);
  Drop(link);
  return to[0] && GetFileAttributesW(to) != INVALID_FILE_ATTRIBUTES ? to : L"";
}

// IngUnExplorer.exe --pick, and the pipes to it.
class Helper {
 public:
  ~Helper() {
    // The other end closes its window when its pipe breaks.
    for (HANDLE* h : {&in_, &out_, &process_}) {
      if (*h) CloseHandle(*h);
    }
  }

  bool Start(const std::wstring& exe, const std::string& request) {
    SECURITY_ATTRIBUTES inherit = {sizeof(inherit), nullptr, TRUE};
    HANDLE theirs[2] = {};  // what it reads, what it writes
    bool ok = CreatePipe(&theirs[0], &out_, &inherit, static_cast<DWORD>(request.size() + 4096)) &&
              CreatePipe(&in_, &theirs[1], &inherit, 65536) && SetHandleInformation(out_, HANDLE_FLAG_INHERIT, 0) &&
              SetHandleInformation(in_, HANDLE_FLAG_INHERIT, 0);
    ok = ok && Launch(exe, theirs) && Send(request);
    for (HANDLE h : theirs) {
      if (h) CloseHandle(h);
    }
    return ok;
  }

  bool Send(const std::string& s) {
    DWORD n = 0;
    return WriteFile(out_, s.data(), static_cast<DWORD>(s.size()), &n, nullptr) && n == s.size();
  }

  // Takes one line if there is one; false in [open] once there won't be more.
  bool Line(std::string& line, bool& open) {
    open = true;
    for (;;) {
      const size_t end = text_.find('\n');
      if (end != std::string::npos) {
        line = text_.substr(0, end);
        text_.erase(0, end + 1);
        return true;
      }
      DWORD waiting = 0;
      if (!PeekNamedPipe(in_, nullptr, 0, nullptr, &waiting, nullptr)) {
        open = false;
        return false;
      }
      if (!waiting) return false;
      char buffer[4096];
      DWORD n = 0;
      if (!ReadFile(in_, buffer, std::min<DWORD>(waiting, sizeof(buffer)), &n, nullptr)) return false;
      text_.append(buffer, n);
    }
  }

  HANDLE process() const { return process_; }
  void Kill() { TerminateProcess(process_, 1); }

 private:
  bool Launch(const std::wstring& exe, HANDLE* theirs) {
    SIZE_T size = 0;
    InitializeProcThreadAttributeList(nullptr, 2, 0, &size);
    std::vector<BYTE> room(size);
    auto* list = reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(room.data());
    if (!InitializeProcThreadAttributeList(list, 2, 0, &size)) return false;
    // Only the two pipes, none of the program's own files.
    bool ok = UpdateProcThreadAttribute(list, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST, theirs, 2 * sizeof(HANDLE), nullptr, nullptr);
    // A program from the Store would otherwise share its private folders. Not
    // known to every Windows, and not needed there.
    DWORD policy = kBreakaway;
    UpdateProcThreadAttribute(list, 0, kDesktopAppPolicy, &policy, sizeof(policy), nullptr, nullptr);
    STARTUPINFOEXW start = {};
    start.StartupInfo.cb = sizeof(start);
    start.lpAttributeList = list;
    std::wstring line = L"\"" + exe + L"\" --pick " + std::to_wstring(reinterpret_cast<ULONG_PTR>(theirs[0])) + L" " +
                        std::to_wstring(reinterpret_cast<ULONG_PTR>(theirs[1]));
    PROCESS_INFORMATION info = {};
    ok = ok && CreateProcessW(exe.c_str(), line.data(), nullptr, nullptr, TRUE, EXTENDED_STARTUPINFO_PRESENT, nullptr,
                              exe.substr(0, exe.rfind(L'\\')).c_str(), &start.StartupInfo, &info);
    DeleteProcThreadAttributeList(list);
    if (!ok) return false;
    CloseHandle(info.hThread);
    process_ = info.hProcess;
    AllowSetForegroundWindow(info.dwProcessId);
    return true;
  }

  HANDLE in_ = nullptr, out_ = nullptr, process_ = nullptr;
  std::string text_;
};

std::vector<std::string> Split(const std::string& s) {
  std::vector<std::string> out;
  size_t from = 0;
  for (size_t at; (at = s.find('\t', from)) != std::string::npos; from = at + 1) out.push_back(s.substr(from, at - from));
  out.push_back(s.substr(from));
  return out;
}

// A button, list or box that the program adds to the dialog.
struct Control {
  struct Item {
    DWORD id;
    std::wstring label;
    CDCONTROLSTATEF state;
  };
  DWORD id;
  const char* kind;
  std::wstring label, text;
  bool checked = false;
  DWORD selected = 0;
  CDCONTROLSTATEF state = CDCS_ENABLEDVISIBLE;
  std::vector<Item> items = {};
};

class Dialog final : public IFileOpenDialog, public IFileSaveDialog, public IFileDialog2, public IFileDialogCustomize, public IOleWindow {
 public:
  Dialog(IFileDialog* real, bool save) : real_(real), save_(save) {
    real_->AddRef();
    InterlockedIncrement(&g_objects);
  }

  // IUnknown
  IFACEMETHODIMP QueryInterface(REFIID id, void** out) override {
    if (!out) return E_POINTER;
    *out = nullptr;
    if (id == IID_IUnknown || id == __uuidof(IModalWindow) || id == __uuidof(IFileDialog)) {
      *out = Self();
    } else if (id == __uuidof(IFileOpenDialog) && !save_) {
      *out = static_cast<IFileOpenDialog*>(this);
    } else if (id == __uuidof(IFileSaveDialog) && save_) {
      *out = static_cast<IFileSaveDialog*>(this);
    } else if (id == __uuidof(IFileDialog2)) {
      *out = static_cast<IFileDialog2*>(this);
    } else if (id == __uuidof(IFileDialogCustomize)) {
      *out = static_cast<IFileDialogCustomize*>(this);
    } else if (id == __uuidof(IOleWindow)) {
      *out = static_cast<IOleWindow*>(this);
    } else if (id == IID_IMarshal || id == __uuidof(IFileOpenDialog) || id == __uuidof(IFileSaveDialog)) {
      return E_NOINTERFACE;
    } else {
      // Parts of the dialog that are not described anywhere: only Windows' own
      // has them.
      const HRESULT hr = real_->QueryInterface(id, out);
      if (SUCCEEDED(hr) && id != IID_IObjectWithSite) native_ = true;
      return hr;
    }
    AddRef();
    return S_OK;
  }
  IFACEMETHODIMP_(ULONG) AddRef() override { return InterlockedIncrement(&refs_); }
  IFACEMETHODIMP_(ULONG) Release() override {
    const long n = InterlockedDecrement(&refs_);
    if (!n) delete this;
    return n;
  }

  // IModalWindow
  IFACEMETHODIMP Show(HWND owner) override {
    AddRef();
    results_.clear();
    ours_ = false;
    HRESULT hr = S_FALSE;
    try {
      hr = ShowOurs(owner);
    } catch (...) {
    }
    showing_ = false;
    helper_ = nullptr;
    window_ = nullptr;
    // S_FALSE: not shown, or the person wants Windows' own.
    if (hr == S_FALSE) hr = real_->Show(owner);
    Release();
    return hr;
  }

  // IFileDialog
  IFACEMETHODIMP SetFileTypes(UINT n, const COMDLG_FILTERSPEC* types) override {
    const HRESULT hr = real_->SetFileTypes(n, types);
    if (SUCCEEDED(hr)) {
      types_.clear();
      for (UINT i = 0; i < n; i++) types_.emplace_back(types[i].pszName ? types[i].pszName : L"", types[i].pszSpec ? types[i].pszSpec : L"");
    }
    return hr;
  }
  IFACEMETHODIMP SetFileTypeIndex(UINT i) override {
    if (i) type_ = i;
    return real_->SetFileTypeIndex(i);
  }
  IFACEMETHODIMP GetFileTypeIndex(UINT* i) override {
    if (!Mine()) return real_->GetFileTypeIndex(i);
    if (!i) return E_POINTER;
    *i = type_;
    return S_OK;
  }
  IFACEMETHODIMP Advise(IFileDialogEvents* sink, DWORD* cookie) override {
    const HRESULT hr = real_->Advise(sink, cookie);
    if (SUCCEEDED(hr) && sink && cookie) {
      sink->AddRef();
      sinks_.emplace_back(*cookie, sink);
    }
    return hr;
  }
  IFACEMETHODIMP Unadvise(DWORD cookie) override {
    for (auto i = sinks_.begin(); i != sinks_.end(); ++i) {
      if (i->first != cookie) continue;
      IFileDialogEvents* sink = i->second;
      sinks_.erase(i);
      sink->Release();
      break;
    }
    return real_->Unadvise(cookie);
  }
  IFACEMETHODIMP SetOptions(FILEOPENDIALOGOPTIONS o) override { return real_->SetOptions(o); }
  IFACEMETHODIMP GetOptions(FILEOPENDIALOGOPTIONS* o) override { return real_->GetOptions(o); }
  IFACEMETHODIMP SetDefaultFolder(IShellItem* f) override {
    default_folder_ = PathOf(f);
    return real_->SetDefaultFolder(f);
  }
  IFACEMETHODIMP SetFolder(IShellItem* f) override {
    folder_ = PathOf(f);
    folder_set_ = f != nullptr;
    return real_->SetFolder(f);
  }
  IFACEMETHODIMP GetFolder(IShellItem** f) override {
    if (!Mine() || folder_.empty()) return real_->GetFolder(f);
    return f ? ItemFor(folder_, IID_PPV_ARGS(f)) : E_POINTER;
  }
  IFACEMETHODIMP GetCurrentSelection(IShellItem** item) override {
    if (!Mine()) return real_->GetCurrentSelection(item);
    return First(item);
  }
  IFACEMETHODIMP SetFileName(LPCWSTR s) override {
    name_ = s ? s : L"";
    return real_->SetFileName(s);
  }
  IFACEMETHODIMP GetFileName(LPWSTR* s) override {
    if (!Mine()) return real_->GetFileName(s);
    return CopyOut(results_.empty() ? name_ : Leaf(results_[0]), s);
  }
  IFACEMETHODIMP SetTitle(LPCWSTR s) override {
    title_ = s ? s : L"";
    return real_->SetTitle(s);
  }
  IFACEMETHODIMP SetOkButtonLabel(LPCWSTR s) override {
    ok_ = s ? s : L"";
    return real_->SetOkButtonLabel(s);
  }
  IFACEMETHODIMP SetFileNameLabel(LPCWSTR s) override {
    label_ = s ? s : L"";
    return real_->SetFileNameLabel(s);
  }
  IFACEMETHODIMP GetResult(IShellItem** item) override {
    if (!Mine()) return real_->GetResult(item);
    return First(item);
  }
  IFACEMETHODIMP AddPlace(IShellItem* f, FDAP where) override {
    if (auto path = PathOf(f); !path.empty()) places_.push_back(path);
    return real_->AddPlace(f, where);
  }
  IFACEMETHODIMP SetDefaultExtension(LPCWSTR s) override {
    extension_ = s ? s : L"";
    return real_->SetDefaultExtension(s);
  }
  IFACEMETHODIMP Close(HRESULT hr) override {
    if (!showing_) return real_->Close(hr);
    closed_ = true;
    close_ = hr;
    return S_OK;
  }
  IFACEMETHODIMP SetClientGuid(REFGUID id) override {
    wchar_t s[40];
    if (StringFromGUID2(id, s, 40)) client_ = s;
    return real_->SetClientGuid(id);
  }
  IFACEMETHODIMP ClearClientData() override {
    RegDeleteKeyValueW(HKEY_CURRENT_USER, kLast, Client().c_str());
    return real_->ClearClientData();
  }
  IFACEMETHODIMP SetFilter(IShellItemFilter* f) override {
    if (f) native_ = true;
    return real_->SetFilter(f);
  }

  // IFileOpenDialog
  IFACEMETHODIMP GetResults(IShellItemArray** out) override {
    if (!Mine()) return Open([&](IFileOpenDialog* d) { return d->GetResults(out); });
    return Array(out);
  }
  IFACEMETHODIMP GetSelectedItems(IShellItemArray** out) override {
    if (!Mine()) return Open([&](IFileOpenDialog* d) { return d->GetSelectedItems(out); });
    return Array(out);
  }

  // IFileSaveDialog
  IFACEMETHODIMP SetSaveAsItem(IShellItem* item) override {
    if (auto path = PathOf(item); !path.empty()) {
      name_ = Leaf(path);
      folder_ = path.substr(0, path.size() - name_.size());
      folder_set_ = true;
    }
    return Save([&](IFileSaveDialog* d) { return d->SetSaveAsItem(item); });
  }
  IFACEMETHODIMP SetProperties(IPropertyStore* s) override {
    return Save([&](IFileSaveDialog* d) { return d->SetProperties(s); });
  }
  IFACEMETHODIMP SetCollectedProperties(IPropertyDescriptionList* l, BOOL more) override {
    // Boxes for the author, tags and so on, which the program then asks for.
    if (l) native_ = true;
    return Save([&](IFileSaveDialog* d) { return d->SetCollectedProperties(l, more); });
  }
  IFACEMETHODIMP GetProperties(IPropertyStore** s) override {
    return Save([&](IFileSaveDialog* d) { return d->GetProperties(s); });
  }
  IFACEMETHODIMP ApplyProperties(IShellItem* i, IPropertyStore* s, HWND h, IFileOperationProgressSink* p) override {
    return Save([&](IFileSaveDialog* d) { return d->ApplyProperties(i, s, h, p); });
  }

  // IFileDialog2
  IFACEMETHODIMP SetCancelButtonLabel(LPCWSTR s) override {
    cancel_ = s ? s : L"";
    return More([&](IFileDialog2* d) { return d->SetCancelButtonLabel(s); });
  }
  IFACEMETHODIMP SetNavigationRoot(IShellItem* i) override {
    if (i) native_ = true;
    return More([&](IFileDialog2* d) { return d->SetNavigationRoot(i); });
  }

  // IFileDialogCustomize
  IFACEMETHODIMP EnableOpenDropDown(DWORD id) override {
    native_ = true;
    return Custom([&](IFileDialogCustomize* d) { return d->EnableOpenDropDown(id); });
  }
  IFACEMETHODIMP AddMenu(DWORD id, LPCWSTR label) override {
    native_ = true;
    return Custom([&](IFileDialogCustomize* d) { return d->AddMenu(id, label); });
  }
  IFACEMETHODIMP AddPushButton(DWORD id, LPCWSTR label) override {
    return Add({id, "button", Text(label), L""}, [&](IFileDialogCustomize* d) { return d->AddPushButton(id, label); });
  }
  IFACEMETHODIMP AddComboBox(DWORD id) override {
    return Add({id, "list", L"", L""}, [&](IFileDialogCustomize* d) { return d->AddComboBox(id); });
  }
  IFACEMETHODIMP AddRadioButtonList(DWORD id) override {
    return Add({id, "list", L"", L""}, [&](IFileDialogCustomize* d) { return d->AddRadioButtonList(id); });
  }
  IFACEMETHODIMP AddCheckButton(DWORD id, LPCWSTR label, BOOL on) override {
    return Add({id, "check", Text(label), L"", on != FALSE}, [&](IFileDialogCustomize* d) { return d->AddCheckButton(id, label, on); });
  }
  IFACEMETHODIMP AddEditBox(DWORD id, LPCWSTR text) override {
    return Add({id, "edit", L"", Text(text)}, [&](IFileDialogCustomize* d) { return d->AddEditBox(id, text); });
  }
  IFACEMETHODIMP AddSeparator(DWORD id) override {
    return Add({id, "line", L"", L""}, [&](IFileDialogCustomize* d) { return d->AddSeparator(id); });
  }
  IFACEMETHODIMP AddText(DWORD id, LPCWSTR text) override {
    return Add({id, "text", Text(text), L""}, [&](IFileDialogCustomize* d) { return d->AddText(id, text); });
  }
  IFACEMETHODIMP SetControlLabel(DWORD id, LPCWSTR label) override {
    return Change(id, [&](Control& c) { c.label = Text(label); }, [&](IFileDialogCustomize* d) { return d->SetControlLabel(id, label); });
  }
  IFACEMETHODIMP GetControlState(DWORD id, CDCONTROLSTATEF* out) override {
    return Look(id, out, [&](const Control& c) { *out = c.state; }, [&](IFileDialogCustomize* d) { return d->GetControlState(id, out); });
  }
  IFACEMETHODIMP SetControlState(DWORD id, CDCONTROLSTATEF state) override {
    return Change(id, [&](Control& c) { c.state = state; }, [&](IFileDialogCustomize* d) { return d->SetControlState(id, state); });
  }
  IFACEMETHODIMP GetEditBoxText(DWORD id, WCHAR** out) override {
    HRESULT copied = S_OK;
    const HRESULT hr = Look(id, out, [&](const Control& c) { copied = CopyOut(c.text, out); }, [&](IFileDialogCustomize* d) { return d->GetEditBoxText(id, out); });
    return SUCCEEDED(hr) ? copied : hr;
  }
  IFACEMETHODIMP SetEditBoxText(DWORD id, LPCWSTR text) override {
    return Change(id, [&](Control& c) { c.text = Text(text); }, [&](IFileDialogCustomize* d) { return d->SetEditBoxText(id, text); });
  }
  IFACEMETHODIMP GetCheckButtonState(DWORD id, BOOL* out) override {
    return Look(id, out, [&](const Control& c) { *out = c.checked; }, [&](IFileDialogCustomize* d) { return d->GetCheckButtonState(id, out); });
  }
  IFACEMETHODIMP SetCheckButtonState(DWORD id, BOOL on) override {
    return Change(id, [&](Control& c) { c.checked = on != FALSE; }, [&](IFileDialogCustomize* d) { return d->SetCheckButtonState(id, on); });
  }
  IFACEMETHODIMP AddControlItem(DWORD id, DWORD item, LPCWSTR label) override {
    return Change(id, [&](Control& c) { c.items.push_back({item, Text(label), CDCS_ENABLEDVISIBLE}); }, [&](IFileDialogCustomize* d) { return d->AddControlItem(id, item, label); });
  }
  IFACEMETHODIMP RemoveControlItem(DWORD id, DWORD item) override {
    return Change(id, [&](Control& c) { c.items.erase(std::remove_if(c.items.begin(), c.items.end(), [&](const Control::Item& i) { return i.id == item; }), c.items.end()); },
                  [&](IFileDialogCustomize* d) { return d->RemoveControlItem(id, item); });
  }
  IFACEMETHODIMP RemoveAllControlItems(DWORD id) override {
    // Windows' own refuses this for some; ours can do it for all.
    return Change(id, [&](Control& c) { c.items.clear(); }, [&](IFileDialogCustomize* d) { return d->RemoveAllControlItems(id); });
  }
  IFACEMETHODIMP GetControlItemState(DWORD id, DWORD item, CDCONTROLSTATEF* out) override {
    return Look(id, out, [&](const Control& c) { for (const auto& i : c.items) if (i.id == item) *out = i.state; },
                [&](IFileDialogCustomize* d) { return d->GetControlItemState(id, item, out); });
  }
  IFACEMETHODIMP SetControlItemState(DWORD id, DWORD item, CDCONTROLSTATEF state) override {
    return Change(id, [&](Control& c) { for (auto& i : c.items) if (i.id == item) i.state = state; },
                  [&](IFileDialogCustomize* d) { return d->SetControlItemState(id, item, state); });
  }
  IFACEMETHODIMP GetSelectedControlItem(DWORD id, DWORD* out) override {
    return Look(id, out, [&](const Control& c) { *out = c.selected; }, [&](IFileDialogCustomize* d) { return d->GetSelectedControlItem(id, out); });
  }
  IFACEMETHODIMP SetSelectedControlItem(DWORD id, DWORD item) override {
    return Change(id, [&](Control& c) { c.selected = item; }, [&](IFileDialogCustomize* d) { return d->SetSelectedControlItem(id, item); });
  }
  IFACEMETHODIMP StartVisualGroup(DWORD id, LPCWSTR label) override {
    return Add({id, "text", Text(label), L""}, [&](IFileDialogCustomize* d) { return d->StartVisualGroup(id, label); });
  }
  IFACEMETHODIMP EndVisualGroup() override {
    return Custom([&](IFileDialogCustomize* d) { return d->EndVisualGroup(); });
  }
  IFACEMETHODIMP MakeProminent(DWORD id) override {
    return Custom([&](IFileDialogCustomize* d) { return d->MakeProminent(id); });
  }
  IFACEMETHODIMP SetControlItemText(DWORD id, DWORD item, LPCWSTR label) override {
    return Change(id, [&](Control& c) { for (auto& i : c.items) if (i.id == item) i.label = Text(label); },
                  [&](IFileDialogCustomize* d) { return d->SetControlItemText(id, item, label); });
  }

  // IOleWindow
  IFACEMETHODIMP GetWindow(HWND* h) override {
    if (!h) return E_POINTER;
    if (showing_) {
      *h = window_;
      return window_ ? S_OK : E_FAIL;
    }
    IOleWindow* w = nullptr;
    HRESULT hr = real_->QueryInterface(IID_PPV_ARGS(&w));
    if (SUCCEEDED(hr)) hr = w->GetWindow(h);
    Drop(w);
    return hr;
  }
  IFACEMETHODIMP ContextSensitiveHelp(BOOL) override { return E_NOTIMPL; }

 private:
  ~Dialog() {
    for (auto& s : sinks_) s.second->Release();
    real_->Release();
    InterlockedDecrement(&g_objects);
  }

  IFileDialog* Self() { return static_cast<IFileOpenDialog*>(this); }
  bool Mine() const { return showing_ || ours_; }

  template <class T, class F>
  HRESULT As(F call) {
    T* d = nullptr;
    HRESULT hr = real_->QueryInterface(IID_PPV_ARGS(&d));
    if (SUCCEEDED(hr)) hr = call(d);
    Drop(d);
    return hr;
  }
  template <class F>
  HRESULT Open(F call) { return As<IFileOpenDialog>(call); }
  template <class F>
  HRESULT Save(F call) { return As<IFileSaveDialog>(call); }
  template <class F>
  HRESULT More(F call) { return As<IFileDialog2>(call); }

  static std::wstring Text(LPCWSTR s) { return s ? s : L""; }

  // What the program adds goes to Windows' own dialog as well, in case that is
  // the one to be shown. While ours is, only ours counts.
  template <class F>
  HRESULT Custom(F call) { return showing_ ? S_OK : As<IFileDialogCustomize>(call); }

  Control* Find(DWORD id) {
    for (Control& c : controls_) {
      if (c.id == id) return &c;
    }
    return nullptr;
  }

  template <class F>
  HRESULT Add(Control c, F call) {
    // The lists of the dialog are drawn up before it is shown.
    if (showing_) return E_UNEXPECTED;
    const HRESULT hr = Custom(call);
    if (SUCCEEDED(hr)) controls_.push_back(std::move(c));
    return hr;
  }

  template <class G, class F>
  HRESULT Change(DWORD id, G change, F call) {
    const HRESULT hr = Custom(call);
    Control* c = Find(id);
    if (!c) return showing_ ? E_INVALIDARG : hr;
    if (SUCCEEDED(hr)) change(*c);
    if (showing_ && helper_) helper_->Send(Describe(*c));
    return hr;
  }

  template <class T, class G, class F>
  HRESULT Look(DWORD id, T* out, G look, F call) {
    if (!out) return E_POINTER;
    if (!Mine()) return As<IFileDialogCustomize>(call);
    const Control* c = Find(id);
    if (!c) return E_INVALIDARG;
    look(*c);
    return S_OK;
  }

  static std::string Line(const char* key, std::initializer_list<std::wstring> parts) {
    std::string out = key;
    for (std::wstring s : parts) {
      for (wchar_t& c : s) {
        if (c < 32) c = L' ';
      }
      out += '\t' + Utf8(s);
    }
    return out + '\n';
  }

  static std::string Describe(const Control& c) {
    std::string out = Line("control", {std::to_wstring(c.id), Wide(c.kind), std::to_wstring(c.state), c.label, c.text, c.checked ? L"1" : L"0", std::to_wstring(c.selected)});
    out.pop_back();
    for (const auto& i : c.items) {
      const std::string item = Line("", {std::to_wstring(i.id), std::to_wstring(i.state), i.label});
      out.append(item, 0, item.size() - 1);
    }
    return out + '\n';
  }

  template <class F>
  void TellControls(F call) {
    Tell([&](IFileDialogEvents* s) {
      IFileDialogControlEvents* events = nullptr;
      if (SUCCEEDED(s->QueryInterface(IID_PPV_ARGS(&events)))) call(events);
      Drop(events);
    });
  }

  // The person used one of the program's own controls.
  void Used(const std::vector<std::string>& part) {
    const DWORD id = strtoul(part[1].c_str(), nullptr, 10);
    const std::string value = part.size() > 2 ? part[2] : "";
    Control* c = Find(id);
    if (!c) return;
    if (part[0] == "button") {
      TellControls([&](IFileDialogControlEvents* e) { e->OnButtonClicked(this, id); });
    } else if (part[0] == "check") {
      c->checked = value == "1";
      const BOOL on = c->checked;
      TellControls([&](IFileDialogControlEvents* e) { e->OnCheckButtonToggled(this, id, on); });
    } else if (part[0] == "item") {
      const DWORD item = c->selected = strtoul(value.c_str(), nullptr, 10);
      TellControls([&](IFileDialogControlEvents* e) { e->OnItemSelected(this, id, item); });
    } else {
      c->text = Wide(value);
    }
  }

  HRESULT First(IShellItem** item) {
    if (!item) return E_POINTER;
    *item = nullptr;
    return results_.empty() ? E_UNEXPECTED : ItemFor(results_[0], IID_PPV_ARGS(item));
  }

  HRESULT Array(IShellItemArray** out) {
    if (!out) return E_POINTER;
    *out = nullptr;
    if (results_.empty()) return E_UNEXPECTED;
    std::vector<PIDLIST_ABSOLUTE> ids;
    HRESULT hr = S_OK;
    for (const auto& path : results_) {
      IShellItem* item = nullptr;
      PIDLIST_ABSOLUTE id = nullptr;
      hr = ItemFor(path, IID_PPV_ARGS(&item));
      if (SUCCEEDED(hr)) hr = SHGetIDListFromObject(item, &id);
      Drop(item);
      if (FAILED(hr)) break;
      ids.push_back(id);
    }
    if (SUCCEEDED(hr)) hr = SHCreateShellItemArrayFromIDLists(static_cast<UINT>(ids.size()), const_cast<LPCITEMIDLIST*>(ids.data()), out);
    for (auto id : ids) CoTaskMemFree(id);
    return hr;
  }

  // Whose last folder to remember: the program's, or the one it names itself.
  std::wstring Client() const {
    if (!client_.empty()) return client_;
    wchar_t s[MAX_PATH] = L"";
    GetModuleFileNameW(nullptr, s, MAX_PATH);
    return Leaf(s);
  }

  std::string Request(HWND owner, bool block, DWORD options) {
    std::string out;
    auto add = [&](const char* key, std::initializer_list<std::wstring> parts) { out += Line(key, parts); };
    // Some programs put the whole path in the name.
    std::wstring name = name_, folder = folder_set_ ? folder_ : L"";
    if (name.size() > 2 && (name[1] == L':' || name.compare(0, 2, L"\\\\") == 0)) {
      const std::wstring leaf = Leaf(name);
      folder = name.substr(0, name.size() - leaf.size());
      name = leaf;
    }
    if (folder.empty() && !folder_set_) folder = ReadSetting(kLast, Client().c_str());
    if (folder.empty()) folder = default_folder_;
    wchar_t program[MAX_PATH] = L"";
    GetModuleFileNameW(nullptr, program, MAX_PATH);
    add("mode", {options & FOS_PICKFOLDERS ? L"folder" : save_ ? L"save" : L"open"});
    add("owner", {std::to_wstring(reinterpret_cast<ULONG_PTR>(owner))});
    // Whether the program can't be used meanwhile, until the window closes.
    add("block", {block ? L"1" : L"0"});
    add("program", {program});
    add("options", {std::to_wstring(options)});
    add("title", {title_});
    add("ok", {ok_});
    add("cancel", {cancel_});
    add("label", {label_});
    add("folder", {folder});
    add("name", {name});
    add("extension", {extension_});
    add("type", {std::to_wstring(type_)});
    for (const auto& t : types_) add("filter", {t.first, t.second});
    for (const auto& p : places_) add("place", {p});
    for (const auto& c : controls_) out += Describe(c);
    return out + "\n";
  }

  template <class F>
  void Tell(F call) {
    // A sink may remove itself while it is called.
    auto sinks = sinks_;
    for (auto& s : sinks) s.second->AddRef();
    for (auto& s : sinks) call(s.second);
    for (auto& s : sinks) s.second->Release();
  }

  // Whether the program takes what was chosen.
  bool Accepted() {
    bool ok = true;
    Tell([&](IFileDialogEvents* s) { s->OnSelectionChange(Self()); });
    Tell([&](IFileDialogEvents* s) {
      const HRESULT hr = s->OnFileOk(Self());
      if (hr != S_OK && hr != E_NOTIMPL) ok = false;
    });
    return ok;
  }

  HRESULT ShowOurs(HWND owner) {
    DWORD options = 0;
    real_->GetOptions(&options);
    // FOS_ALLNONSTORAGEITEMS: printers, settings and other things without a path.
    if (native_ || (options & FOS_ALLNONSTORAGEITEMS) || !Trusted()) return S_FALSE;
    const std::wstring exe = ReadSetting(kSettings, L"Exe");
    if (exe.empty() || GetFileAttributesW(exe.c_str()) == INVALID_FILE_ATTRIBUTES) return S_FALSE;
    if (owner) owner = GetAncestor(owner, GA_ROOT);

    const bool block = owner && IsWindowEnabled(owner);
    Helper helper;
    if (!helper.Start(exe, Request(owner, block, options))) return S_FALSE;
    showing_ = true;
    helper_ = &helper;
    closed_ = false;
    if (block) EnableWindow(owner, FALSE);
    const HRESULT hr = Listen(helper, options);
    showing_ = false;
    helper_ = nullptr;
    if (block) {
      EnableWindow(owner, TRUE);
      if (hr != S_FALSE) SetForegroundWindow(owner);
    }
    ours_ = hr == S_OK && !results_.empty();
    return hr;
  }

  HRESULT Listen(Helper& helper, DWORD options) {
    const HRESULT cancelled = HRESULT_FROM_WIN32(ERROR_CANCELLED);
    const ULONGLONG started = GetTickCount64();
    std::vector<std::wstring> chosen;
    for (;;) {
      std::string line;
      bool open = true;
      while (helper.Line(line, open)) {
        const auto part = Split(line);
        if (part[0] == "ready" && part.size() > 1) {
          window_ = reinterpret_cast<HWND>(static_cast<ULONG_PTR>(_strtoui64(part[1].c_str(), nullptr, 10)));
        } else if (part[0] == "folder" && part.size() > 1) {
          folder_ = Wide(part[1]);
          Tell([&](IFileDialogEvents* s) { s->OnFolderChange(Self()); });
        } else if (part[0] == "type" && part.size() > 1) {
          type_ = strtoul(part[1].c_str(), nullptr, 10);
          Tell([&](IFileDialogEvents* s) { s->OnTypeChange(Self()); });
        } else if (part[0] == "file" && part.size() > 1) {
          chosen.push_back(Wide(part[1]));
        } else if (part[0] == "ok" && !chosen.empty()) {
          std::string answer = "stay\n";
          if (!save_ && !(options & (FOS_NODEREFERENCELINKS | FOS_PICKFOLDERS))) {
            for (auto& path : chosen) {
              const std::wstring to = Target(path);
              if (!to.empty()) path = to;
            }
          }
          if (!(options & FOS_PICKFOLDERS) && chosen.size() == 1 && PathIsDirectoryW(chosen[0].c_str())) {
            // A shortcut to a folder leads into it.
            answer = "go\t" + Utf8(chosen[0]) + "\n";
          } else {
            results_ = chosen;
            if (Accepted()) {
              Remember(options);
              helper.Send("close\n");
              return S_OK;
            }
            results_.clear();
          }
          chosen.clear();
          helper.Send(answer);
        } else if ((part[0] == "button" || part[0] == "check" || part[0] == "item" || part[0] == "edit") && part.size() > 1) {
          Used(part);
        } else if (part[0] == "cancel") {
          return cancelled;
        } else if (part[0] == "windows") {
          return S_FALSE;
        }
        if (closed_) return close_;
      }
      if (closed_) return close_;
      if (!open) return S_FALSE;  // It broke down.
      if (!window_ && GetTickCount64() - started > kStartLimit) {
        helper.Kill();
        return S_FALSE;
      }
      // The program's other windows keep drawing in the meantime.
      HANDLE process = helper.process();
      if (MsgWaitForMultipleObjectsEx(1, &process, 25, QS_ALLINPUT, MWMO_INPUTAVAILABLE) == WAIT_OBJECT_0) Sleep(5);
      MSG msg;
      while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
        if (msg.message == WM_QUIT) {
          PostQuitMessage(static_cast<int>(msg.wParam));
          return cancelled;
        }
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
      }
    }
  }

  void Remember(DWORD options) {
    const std::wstring& path = results_[0];
    if (!(options & FOS_DONTADDTORECENT) && !(options & FOS_PICKFOLDERS) && !save_) SHAddToRecentDocs(SHARD_PATHW, path.c_str());
    const std::wstring folder = options & FOS_PICKFOLDERS ? path : path.substr(0, path.size() - Leaf(path).size());
    RegSetKeyValueW(HKEY_CURRENT_USER, kLast, Client().c_str(), REG_SZ, folder.c_str(), static_cast<DWORD>((folder.size() + 1) * sizeof(wchar_t)));
  }

  long refs_ = 1;
  IFileDialog* real_;
  const bool save_;
  bool native_ = false, showing_ = false, ours_ = false, closed_ = false, folder_set_ = false;
  HRESULT close_ = S_OK;
  HWND window_ = nullptr;
  UINT type_ = 1;
  std::vector<std::pair<std::wstring, std::wstring>> types_;
  std::vector<std::pair<DWORD, IFileDialogEvents*>> sinks_;
  std::vector<std::wstring> places_, results_;
  std::vector<Control> controls_;
  Helper* helper_ = nullptr;
  std::wstring default_folder_, folder_, name_, title_, ok_, cancel_, label_, extension_, client_;
};

// Windows' own dialogs, straight from where they live: asking COM for them
// would lead back here.
HRESULT WindowsFactory(REFCLSID clsid, IClassFactory** out) {
  wchar_t path[MAX_PATH];
  const UINT n = GetSystemDirectoryW(path, MAX_PATH);
  if (!n || n > MAX_PATH - 20) return E_FAIL;
  wcscat_s(path, L"\\comdlg32.dll");
  HMODULE library = LoadLibraryW(path);
  if (!library) return HRESULT_FROM_WIN32(GetLastError());
  using Get = HRESULT(STDAPICALLTYPE*)(REFCLSID, REFIID, void**);
  const auto get = reinterpret_cast<Get>(reinterpret_cast<void*>(GetProcAddress(library, "DllGetClassObject")));
  return get ? get(clsid, IID_PPV_ARGS(out)) : E_FAIL;
}

class Factory final : public IClassFactory {
 public:
  explicit Factory(REFCLSID clsid) : clsid_(clsid) { InterlockedIncrement(&g_objects); }
  IFACEMETHODIMP QueryInterface(REFIID id, void** out) override {
    if (!out) return E_POINTER;
    *out = id == IID_IUnknown || id == IID_IClassFactory ? static_cast<IClassFactory*>(this) : nullptr;
    if (!*out) return E_NOINTERFACE;
    AddRef();
    return S_OK;
  }
  IFACEMETHODIMP_(ULONG) AddRef() override { return InterlockedIncrement(&refs_); }
  IFACEMETHODIMP_(ULONG) Release() override {
    const long n = InterlockedDecrement(&refs_);
    if (!n) delete this;
    return n;
  }
  IFACEMETHODIMP CreateInstance(IUnknown* outer, REFIID id, void** out) override {
    if (!out) return E_POINTER;
    *out = nullptr;
    IClassFactory* factory = nullptr;
    HRESULT hr = WindowsFactory(clsid_, &factory);
    if (FAILED(hr)) return hr;
    IFileDialog* real = nullptr;
    if (outer || FAILED(factory->CreateInstance(nullptr, IID_PPV_ARGS(&real)))) {
      hr = factory->CreateInstance(outer, id, out);
    } else if (auto* dialog = new (std::nothrow) Dialog(real, clsid_ == CLSID_FileSaveDialog)) {
      hr = dialog->QueryInterface(id, out);
      dialog->Release();
    } else {
      hr = real->QueryInterface(id, out);
    }
    Drop(real);
    factory->Release();
    return hr;
  }
  IFACEMETHODIMP LockServer(BOOL lock) override {
    lock ? InterlockedIncrement(&g_objects) : InterlockedDecrement(&g_objects);
    return S_OK;
  }

 private:
  ~Factory() { InterlockedDecrement(&g_objects); }
  long refs_ = 1;
  const CLSID clsid_;
};

}  // namespace

STDAPI DllGetClassObject(REFCLSID clsid, REFIID id, void** out) {
  if (!out) return E_POINTER;
  *out = nullptr;
  if (clsid != CLSID_FileOpenDialog && clsid != CLSID_FileSaveDialog) return CLASS_E_CLASSNOTAVAILABLE;
  auto* factory = new (std::nothrow) Factory(clsid);
  if (!factory) return E_OUTOFMEMORY;
  const HRESULT hr = factory->QueryInterface(id, out);
  factory->Release();
  return hr;
}

STDAPI DllCanUnloadNow() { return g_objects ? S_FALSE : S_OK; }

BOOL APIENTRY DllMain(HMODULE module, DWORD reason, void*) {
  if (reason == DLL_PROCESS_ATTACH) DisableThreadLibraryCalls(module);
  return TRUE;
}
