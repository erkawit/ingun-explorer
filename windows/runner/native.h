#ifndef RUNNER_NATIVE_H_
#define RUNNER_NATIVE_H_

#include <flutter/flutter_engine.h>
#include <windows.h>

// The Windows half of lib/core/native.dart: drag and drop with other
// programs, the file clipboard, thumbnails, password protection and the
// title bar colour. `window` is the frame, `view` the Flutter surface.
void RegisterNative(flutter::FlutterEngine* engine, HWND window, HWND view);
void UnregisterNative(HWND view);

// True once the window has become the installer's, which has no frame.
bool FramelessWindow();

#endif  // RUNNER_NATIVE_H_
