#ifndef RUNNER_NATIVE_H_
#define RUNNER_NATIVE_H_

#include <flutter/flutter_engine.h>
#include <windows.h>

#include <string>

// The Windows half of lib/core/native.dart: drag and drop with other
// programs, the file clipboard, thumbnails, password protection and the
// title bar colour. `window` is the frame, `view` the Flutter surface.
void RegisterNative(flutter::FlutterEngine* engine, HWND window, HWND view);
void UnregisterNative(HWND view);

// Asks the app for a new tab with this folder; empty for the start page.
void OpenPath(const std::string& path);

// What the program that is choosing files answered, see pick.h.
void PickAnswer(const std::string& line);

// A drive came or went.
void VolumesChanged();

// True once the window has become the installer's, which has no frame.
bool FramelessWindow();

#endif  // RUNNER_NATIVE_H_
