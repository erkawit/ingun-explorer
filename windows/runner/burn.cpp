#include "burn.h"

#include "disk.h"

#include <imapi2.h>
#include <imapi2error.h>
#include <imapi2fs.h>
#include <imapi2fserror.h>
#include <shlwapi.h>
#include <wrl/client.h>

#include <algorithm>
#include <atomic>

using Microsoft::WRL::ComPtr;

namespace {

constexpr LONG kSector = 2048;

struct Com {
  Com() : ok(SUCCEEDED(CoInitializeEx(nullptr, COINIT_MULTITHREADED))) {}
  ~Com() {
    if (ok) CoUninitialize();
  }
  bool ok;
};

class Bstr {
 public:
  explicit Bstr(const std::wstring& s) : s_(SysAllocString(s.c_str())) {}
  Bstr() = default;
  ~Bstr() { SysFreeString(s_); }
  Bstr(const Bstr&) = delete;
  Bstr& operator=(const Bstr&) = delete;
  BSTR get() const { return s_; }
  BSTR* put() { return &s_; }

 private:
  BSTR s_ = nullptr;
};

std::string Utf8(const wchar_t* w) {
  if (!w || !*w) return "";
  const int n = WideCharToMultiByte(CP_UTF8, 0, w, -1, nullptr, 0, nullptr, nullptr);
  std::string s(n, 0);
  WideCharToMultiByte(CP_UTF8, 0, w, -1, s.data(), n, nullptr, nullptr);
  s.resize(n - 1);
  while (!s.empty() && s.back() == ' ') s.pop_back();
  return s;
}

// The texts for IMAPI's own errors are kept in its libraries.
std::string Why(HRESULT hr) {
  if (hr == E_IMAPI_REQUEST_CANCELLED) return "cancelled";
  for (const wchar_t* dll : {L"imapi2.dll", L"imapi2fs.dll"}) {
    const HMODULE m = LoadLibraryExW(dll, nullptr, LOAD_LIBRARY_AS_DATAFILE | LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!m) continue;
    wchar_t text[1024] = {};
    const DWORD n = FormatMessageW(FORMAT_MESSAGE_FROM_HMODULE | FORMAT_MESSAGE_IGNORE_INSERTS, m, hr, 0, text, 1024, nullptr);
    FreeLibrary(m);
    if (!n) continue;
    std::wstring w(text, n);
    while (!w.empty() && iswspace(w.back())) w.pop_back();
    return Utf8(w.c_str());
  }
  return Message(hr);
}

const char* DiscName(IMAPI_MEDIA_PHYSICAL_TYPE t) {
  switch (t) {
    case IMAPI_MEDIA_TYPE_CDR: return "CD-R";
    case IMAPI_MEDIA_TYPE_CDRW: return "CD-RW";
    case IMAPI_MEDIA_TYPE_DVDRAM: return "DVD-RAM";
    case IMAPI_MEDIA_TYPE_DVDPLUSR: return "DVD+R";
    case IMAPI_MEDIA_TYPE_DVDPLUSRW: return "DVD+RW";
    case IMAPI_MEDIA_TYPE_DVDPLUSR_DUALLAYER: return "DVD+R DL";
    case IMAPI_MEDIA_TYPE_DVDDASHR: return "DVD-R";
    case IMAPI_MEDIA_TYPE_DVDDASHRW: return "DVD-RW";
    case IMAPI_MEDIA_TYPE_DVDDASHR_DUALLAYER: return "DVD-R DL";
    case IMAPI_MEDIA_TYPE_DVDPLUSRW_DUALLAYER: return "DVD+RW DL";
    case IMAPI_MEDIA_TYPE_BDR: return "BD-R";
    case IMAPI_MEDIA_TYPE_BDRE: return "BD-RE";
    default: return "Disc";
  }
}

bool Rewritable(IMAPI_MEDIA_PHYSICAL_TYPE t) {
  return t == IMAPI_MEDIA_TYPE_CDRW || t == IMAPI_MEDIA_TYPE_DVDRAM || t == IMAPI_MEDIA_TYPE_DVDPLUSRW || t == IMAPI_MEDIA_TYPE_DVDDASHRW ||
         t == IMAPI_MEDIA_TYPE_DVDPLUSRW_DUALLAYER || t == IMAPI_MEDIA_TYPE_BDRE;
}

HRESULT OpenRecorder(const std::wstring& id, ComPtr<IDiscRecorder2>* recorder, ComPtr<IDiscFormat2Data>* format) {
  HRESULT hr = CoCreateInstance(__uuidof(MsftDiscRecorder2), nullptr, CLSCTX_ALL, IID_PPV_ARGS(recorder->ReleaseAndGetAddressOf()));
  if (SUCCEEDED(hr)) hr = (*recorder)->InitializeDiscRecorder(Bstr(id).get());
  if (SUCCEEDED(hr)) hr = CoCreateInstance(__uuidof(MsftDiscFormat2Data), nullptr, CLSCTX_ALL, IID_PPV_ARGS(format->ReleaseAndGetAddressOf()));
  if (SUCCEEDED(hr)) hr = (*format)->put_ClientName(Bstr(L"IngUn Explorer").get());
  return hr;
}

// What is in the drive. False = nothing that can be written.
bool Disc(IDiscRecorder2* recorder, IDiscFormat2Data* format, IMAPI_MEDIA_PHYSICAL_TYPE* type, bool* blank, LONG* sectors) {
  VARIANT_BOOL yes = VARIANT_FALSE;
  if (FAILED(format->IsCurrentMediaSupported(recorder, &yes)) || !yes || FAILED(format->put_Recorder(recorder))) return false;
  if (FAILED(format->get_CurrentPhysicalMediaType(type)) || FAILED(format->get_TotalSectorsOnMedia(sectors))) return false;
  // "Heuristically" also counts a disc that begins with nothing but zeros.
  *blank = SUCCEEDED(format->get_MediaPhysicallyBlank(&yes)) && yes;
  if (!*blank) *blank = SUCCEEDED(format->get_MediaHeuristicallyBlank(&yes)) && yes;
  return true;
}

// Hears from Windows how far the writing is.
class Events : public DDiscFormat2DataEvents {
 public:
  explicit Events(BurnProgress report) : report_(std::move(report)) {}
  bool cancelled() const { return cancelled_; }

  STDMETHODIMP QueryInterface(REFIID id, void** out) override {
    if (id == IID_IUnknown || id == IID_IDispatch || id == __uuidof(DDiscFormat2DataEvents)) {
      *out = static_cast<DDiscFormat2DataEvents*>(this);
      AddRef();
      return S_OK;
    }
    *out = nullptr;
    return E_NOINTERFACE;
  }
  // Lives on the stack of Burn(), which also outlives the connection.
  STDMETHODIMP_(ULONG) AddRef() override { return ++refs_; }
  STDMETHODIMP_(ULONG) Release() override { return --refs_; }
  STDMETHODIMP GetTypeInfoCount(UINT* n) override {
    *n = 0;
    return S_OK;
  }
  STDMETHODIMP GetTypeInfo(UINT, LCID, ITypeInfo**) override { return E_NOTIMPL; }
  STDMETHODIMP GetIDsOfNames(REFIID, LPOLESTR*, UINT, LCID, DISPID*) override { return E_NOTIMPL; }
  STDMETHODIMP Invoke(DISPID id, REFIID, LCID, WORD, DISPPARAMS* p, VARIANT*, EXCEPINFO*, UINT*) override {
    if (id != DISPID_DDISCFORMAT2DATAEVENTS_UPDATE || !p || p->cArgs != 2) return DISP_E_MEMBERNOTFOUND;
    // Arguments come last first.
    return Update(p->rgvarg[1].pdispVal, p->rgvarg[0].pdispVal);
  }

  STDMETHODIMP Update(IDispatch* object, IDispatch* progress) override {
    ComPtr<IDiscFormat2DataEventArgs> a;
    IMAPI_FORMAT2_DATA_WRITE_ACTION action;
    if (!progress || FAILED(progress->QueryInterface(IID_PPV_ARGS(&a))) || FAILED(a->get_CurrentAction(&action))) return S_OK;
    bool go = true;
    switch (action) {
      case IMAPI_FORMAT2_DATA_WRITE_ACTION_WRITING_DATA: {
        LONG start = 0, count = 0, last = 0;
        a->get_StartLba(&start);
        a->get_SectorCount(&count);
        a->get_LastWrittenLba(&last);
        go = report_("write", count > 0 ? std::clamp(static_cast<double>(last - start) / count, 0.0, 1.0) : 0);
        break;
      }
      case IMAPI_FORMAT2_DATA_WRITE_ACTION_FINALIZATION: report_("finish", 0); break;
      case IMAPI_FORMAT2_DATA_WRITE_ACTION_VERIFYING: {
        LONG spent = 0, all = 0;
        a->get_ElapsedTime(&spent);
        a->get_TotalTime(&all);
        report_("check", all > 0 ? std::clamp(static_cast<double>(spent) / all, 0.0, 1.0) : 0);
        break;
      }
      case IMAPI_FORMAT2_DATA_WRITE_ACTION_COMPLETED: break;
      default: go = report_("prepare", 0);
    }
    if (!go && !cancelled_) {
      cancelled_ = true;
      ComPtr<IDiscFormat2Data> format;
      if (object && SUCCEEDED(object->QueryInterface(IID_PPV_ARGS(&format)))) format->CancelWrite();
    }
    return S_OK;
  }

 private:
  BurnProgress report_;
  std::atomic<ULONG> refs_{1};
  std::atomic<bool> cancelled_{false};
};

// The contents of a disc with these files and folders at its root.
HRESULT Contents(const std::vector<std::wstring>& paths, const std::wstring& label, bool big, IMAPI_MEDIA_PHYSICAL_TYPE type, LONG sectors,
                 IStream** out) {
  ComPtr<IFileSystemImage> image;
  HRESULT hr = CoCreateInstance(__uuidof(MsftFileSystemImage), nullptr, CLSCTX_ALL, IID_PPV_ARGS(&image));
  if (SUCCEEDED(hr)) hr = image->ChooseImageDefaultsForMediaType(type);
  // The older formats end at 4 GB for each file.
  if (SUCCEEDED(hr)) {
    hr = image->put_FileSystemsToCreate(static_cast<FsiFileSystems>(
        big ? FsiFileSystemUDF : FsiFileSystemISO9660 | FsiFileSystemJoliet | FsiFileSystemUDF));
  }
  if (SUCCEEDED(hr)) hr = image->put_FreeMediaBlocks(sectors);
  if (FAILED(hr)) return hr;
  // Some letters are not allowed there; a disc without the name is still good.
  if (label.empty() || FAILED(image->put_VolumeName(Bstr(label).get()))) image->put_VolumeName(Bstr(L"DISC").get());
  ComPtr<IFsiDirectoryItem> root;
  hr = image->get_Root(&root);
  for (size_t i = 0; SUCCEEDED(hr) && i < paths.size(); i++) {
    const std::wstring& p = paths[i];
    const DWORD kind = GetFileAttributesW(p.c_str());
    if (kind == INVALID_FILE_ATTRIBUTES) return HRESULT_FROM_WIN32(GetLastError());
    if (kind & FILE_ATTRIBUTE_DIRECTORY) {
      hr = root->AddTree(Bstr(p).get(), VARIANT_TRUE);
    } else {
      ComPtr<IStream> data;
      hr = SHCreateStreamOnFileEx(p.c_str(), STGM_READ | STGM_SHARE_DENY_WRITE, FILE_ATTRIBUTE_NORMAL, FALSE, nullptr, &data);
      if (SUCCEEDED(hr)) hr = root->AddFile(Bstr(PathFindFileNameW(p.c_str())).get(), data.Get());
    }
  }
  ComPtr<IFileSystemImageResult> result;
  if (SUCCEEDED(hr)) hr = image->CreateResultImage(&result);
  if (SUCCEEDED(hr)) hr = result->get_ImageStream(out);
  return hr;
}

using Source = std::function<HRESULT(IMAPI_MEDIA_PHYSICAL_TYPE type, LONG sectors, IStream** out)>;

std::string Burn(const std::string& id, bool erase, bool check, const BurnProgress& report, const Source& source) {
  Com com;
  if (!com.ok) return Message(ERROR_NOT_SUPPORTED);
  if (!report("prepare", 0)) return "cancelled";
  ComPtr<IDiscRecorder2> recorder;
  ComPtr<IDiscFormat2Data> format;
  // The identifier is plain ASCII.
  HRESULT hr = OpenRecorder(std::wstring(id.begin(), id.end()), &recorder, &format);
  if (FAILED(hr)) return Why(hr);
  IMAPI_MEDIA_PHYSICAL_TYPE type = IMAPI_MEDIA_TYPE_UNKNOWN;
  bool blank = false;
  LONG sectors = 0;
  if (!Disc(recorder.Get(), format.Get(), &type, &blank, &sectors)) return Why(E_IMAPI_RECORDER_MEDIA_NO_MEDIA);
  if (!blank && (!erase || !Rewritable(type))) return Why(E_IMAPI_DF2DATA_MEDIA_NOT_BLANK);

  // First of all, so that a file which cannot be read costs no disc.
  ComPtr<IStream> data;
  hr = source(type, sectors, &data);
  if (FAILED(hr)) return Why(hr);
  STATSTG info = {};
  hr = data->Stat(&info, STATFLAG_NONAME);
  if (FAILED(hr)) return Why(hr);
  if (info.cbSize.QuadPart > static_cast<ULONGLONG>(sectors) * kSector) return Message(ERROR_DISK_FULL);

  if (!blank) {
    if (!report("erase", 0)) return "cancelled";
    ComPtr<IDiscFormat2Erase> eraser;
    VARIANT_BOOL yes = VARIANT_FALSE;
    hr = CoCreateInstance(__uuidof(MsftDiscFormat2Erase), nullptr, CLSCTX_ALL, IID_PPV_ARGS(&eraser));
    // Discs that can simply be written over have no need for it.
    if (SUCCEEDED(hr) && SUCCEEDED(eraser->IsCurrentMediaSupported(recorder.Get(), &yes)) && yes) {
      hr = eraser->put_Recorder(recorder.Get());
      if (SUCCEEDED(hr)) hr = eraser->put_ClientName(Bstr(L"IngUn Explorer").get());
      if (SUCCEEDED(hr)) hr = eraser->put_FullErase(VARIANT_FALSE);
      if (SUCCEEDED(hr)) hr = eraser->EraseMedia();
      if (FAILED(hr)) return Why(hr);
    }
    hr = format->put_Recorder(recorder.Get());
    if (SUCCEEDED(hr)) hr = format->put_ForceOverwrite(VARIANT_TRUE);
    if (FAILED(hr)) return Why(hr);
  }
  // Closed, so that every drive and player reads it.
  hr = format->put_ForceMediaToBeClosed(VARIANT_TRUE);
  if (FAILED(hr)) return Why(hr);
  ComPtr<IBurnVerification> verify;
  if (SUCCEEDED(format.As(&verify))) verify->put_BurnVerificationLevel(check ? IMAPI_BURN_VERIFICATION_FULL : IMAPI_BURN_VERIFICATION_NONE);

  Events events(report);
  ComPtr<IConnectionPointContainer> points;
  ComPtr<IConnectionPoint> point;
  DWORD cookie = 0;
  if (SUCCEEDED(format.As(&points)) && SUCCEEDED(points->FindConnectionPoint(__uuidof(DDiscFormat2DataEvents), &point))) {
    point->Advise(&events, &cookie);
  }
  hr = format->Write(data.Get());
  if (cookie) point->Unadvise(cookie);
  if (events.cancelled()) return "cancelled";
  if (FAILED(hr)) return Why(hr);
  // Also makes Windows read the disc anew when it goes back in.
  recorder->EjectMedia();
  return "ok";
}

}  // namespace

std::vector<Burner> Burners() {
  std::vector<Burner> out;
  Com com;
  if (!com.ok) return out;
  ComPtr<IDiscMaster2> master;
  LONG n = 0;
  if (FAILED(CoCreateInstance(__uuidof(MsftDiscMaster2), nullptr, CLSCTX_ALL, IID_PPV_ARGS(&master))) || FAILED(master->get_Count(&n))) return out;
  for (LONG i = 0; i < n; i++) {
    Bstr id, maker, model;
    if (FAILED(master->get_Item(i, id.put())) || !id.get()) continue;
    ComPtr<IDiscRecorder2> recorder;
    ComPtr<IDiscFormat2Data> format;
    VARIANT_BOOL yes = VARIANT_FALSE;
    // Drives that only read are listed too.
    if (FAILED(OpenRecorder(id.get(), &recorder, &format)) || FAILED(format->IsRecorderSupported(recorder.Get(), &yes)) || !yes) continue;
    recorder->get_VendorId(maker.put());
    recorder->get_ProductId(model.put());
    Burner b = {Utf8(id.get()), Utf8(maker.get()) + " " + Utf8(model.get()), "", false, false, 0};
    SAFEARRAY* paths = nullptr;
    if (SUCCEEDED(recorder->get_VolumePathNames(&paths)) && paths) {
      LONG at = 0;
      VARIANT v;
      VariantInit(&v);
      if (SafeArrayGetElement(paths, &at, &v) == S_OK && v.vt == VT_BSTR) b.name += " (" + Utf8(v.bstrVal) + ")";
      VariantClear(&v);
      SafeArrayDestroy(paths);
    }
    IMAPI_MEDIA_PHYSICAL_TYPE type = IMAPI_MEDIA_TYPE_UNKNOWN;
    LONG sectors = 0;
    if (Disc(recorder.Get(), format.Get(), &type, &b.blank, &sectors)) {
      b.disc = DiscName(type);
      b.erasable = Rewritable(type);
      b.size = static_cast<int64_t>(sectors) * kSector;
    }
    out.push_back(std::move(b));
  }
  return out;
}

std::string BurnFiles(const std::string& id, const std::vector<std::wstring>& paths, const std::wstring& label, bool big, bool erase,
                      bool check, BurnProgress report) {
  return Burn(id, erase, check, report, [&](IMAPI_MEDIA_PHYSICAL_TYPE type, LONG sectors, IStream** out) {
    return Contents(paths, label, big, type, sectors, out);
  });
}

std::string BurnImage(const std::string& id, const std::wstring& image, bool erase, bool check, BurnProgress report) {
  return Burn(id, erase, check, report, [&](IMAPI_MEDIA_PHYSICAL_TYPE, LONG, IStream** out) {
    return SHCreateStreamOnFileEx(image.c_str(), STGM_READ | STGM_SHARE_DENY_WRITE, FILE_ATTRIBUTE_NORMAL, FALSE, nullptr, out);
  });
}
