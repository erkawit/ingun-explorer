// Runs the app's own code for discs and images, without its window:
//   burn_check burners | targets | iso OUT LABEL BIG PATH... | write IMAGE DISK CHECK [stop]
//   | layout IMAGE DISK LIST
#include "../../windows/runner/burn.cpp"
#define Utf8 Utf8Of
#include "../../windows/runner/write_image.cpp"
#undef Utf8

#include <cstdio>

int wmain(int argc, wchar_t** argv) {
  const std::wstring what = argc > 1 ? argv[1] : L"targets";
  // WriteImage starts this program again, as it does with the app.
  if (what == kWriteImage) return WriteImageMain(argc, argv);
  if (what == L"burners") {
    const auto all = Burners();
    printf("%d\n", static_cast<int>(all.size()));
    for (const auto& b : all) printf("%s disc=%s blank=%d erasable=%d\n", b.name.c_str(), b.disc.c_str(), b.blank, b.erasable);
  } else if (what == L"iso" && argc > 5) {
    Com com;
    ComPtr<IStream> in, out;
    HRESULT hr = Contents(std::vector<std::wstring>(argv + 5, argv + argc), argv[3], argv[4][0] == L'1', IMAPI_MEDIA_TYPE_DVDPLUSR, 2295104, &in);
    if (SUCCEEDED(hr)) hr = SHCreateStreamOnFileEx(argv[2], STGM_WRITE | STGM_CREATE, FILE_ATTRIBUTE_NORMAL, TRUE, nullptr, &out);
    STATSTG info = {};
    if (SUCCEEDED(hr)) hr = in->Stat(&info, STATFLAG_NONAME);
    if (SUCCEEDED(hr)) hr = in->CopyTo(out.Get(), info.cbSize, nullptr, nullptr);
    printf("%s\n", SUCCEEDED(hr) ? "ok" : Why(hr).c_str());
  } else if ((what == L"write" || what == L"layout") && argc > 4) {
    const bool list = what == L"layout";
    std::string id;
    for (const auto& t : WriteTargets()) {
      if (t.disk == _wtoi(argv[3])) id = t.id;
    }
    std::string phases;
    const std::string r = WriteImage(argv[2], list ? argv[4] : L"", _wtoi(argv[3]), id, list || argv[4][0] == L'1', [&](const char* phase, double part) {
      if (phases.empty() || phases.back() != phase[0]) phases += phase[0];
      return argc <= 5 || part < 0.3;
    });
    printf("%s %s\n", r.c_str(), phases.c_str());
  } else {
    for (const auto& t : WriteTargets()) {
      printf("%d size=%lld id=%s letters=%ls\n", t.disk, t.size, t.id.c_str(), std::wstring(t.letters.begin(), t.letters.end()).c_str());
    }
  }
  return 0;
}
