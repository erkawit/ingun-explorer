#ifndef RUNNER_APPS_H_
#define RUNNER_APPS_H_

#include <windows.h>
#include <wincodec.h>

#include <cstdint>
#include <string>
#include <vector>

// Programs that open a kind of file, for the "open with" menu. An empty id is
// the program Windows itself would use; any other is what Windows calls the
// program, usually the path of its .exe.
struct FileApp {
  std::wstring id, name;
  std::vector<uint8_t> icon;  // PNG, may be empty
};

// Only the ending of `path` counts, so the file need not exist. False if the
// program is gone or Windows has no choice of its own.
bool AppFor(const std::wstring& path, const std::wstring& id, FileApp* out);
std::vector<FileApp> AppsFor(const std::wstring& path);
bool OpenIn(HWND window, const std::wstring& path, const std::wstring& id);
bool PickApp(HWND window, FileApp* out);

std::vector<uint8_t> PngOf(IWICImagingFactory* wic, IWICBitmapSource* picture);

#endif  // RUNNER_APPS_H_
