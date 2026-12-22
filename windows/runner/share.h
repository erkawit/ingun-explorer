#ifndef RUNNER_SHARE_H_
#define RUNNER_SHARE_H_

#include <windows.h>

#include <functional>
#include <string>
#include <vector>

// Opens the Windows share window over `window` with these files. `done` runs
// on the calling thread, with false when it could not be shown.
void ShowShareWindow(HWND window, std::vector<std::wstring> paths, std::wstring title, std::function<void(bool)> done);

#endif  // RUNNER_SHARE_H_
