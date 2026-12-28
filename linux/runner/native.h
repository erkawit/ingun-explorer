#ifndef RUNNER_NATIVE_H_
#define RUNNER_NATIVE_H_

#include <flutter_linux/flutter_linux.h>

// The part of lib/core/native.dart that needs GTK: windows, the clipboard,
// dragging and other programs. The rest for Linux is in lib/core/linux.
void native_attach(GtkWindow* window, FlView* view);

#endif  // RUNNER_NATIVE_H_
