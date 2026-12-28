#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <ole2.h>
#include <shellapi.h>

#include <algorithm>

#include "default.h"
#include "dialog_switch.h"
#include "flutter_window.h"
#include "pick.h"
#include "utils.h"
#include "write_image.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Started by this app as an administrator, to write a drive.
  int argc = 0;
  wchar_t** argv = ::CommandLineToArgvW(::GetCommandLineW(), &argc);
  if (argv && argc > 1 && wcscmp(argv[1], kWriteImage) == 0) {
    return WriteImageMain(argc, argv);
  }
  // Started by another program that wants a file (dialog/dialog.cpp).
  const bool pick = argv && argc > 1 && wcscmp(argv[1], kPick) == 0;
  if (pick && !PickStart(argc, argv)) return EXIT_FAILURE;
  ::LocalFree(argv);

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();
  if (command_line_arguments.size() == 1) {
    std::string& only = command_line_arguments[0];
    // For scripts and tests.
    if (only == "--default-off" || only == "--default-on") {
      return SetDefault(only == "--default-on") ? EXIT_SUCCESS : EXIT_FAILURE;
    }
    if (only == "--give-back") {
      GiveBack();
      return EXIT_SUCCESS;
    }
    if (only == "--dialog-off" || only == "--dialog-on") {
      return SetDialog(only == "--dialog-on") ? EXIT_SUCCESS : EXIT_FAILURE;
    }
    if (only == "--dialog-check") return CheckDialog() ? EXIT_SUCCESS : EXIT_FAILURE;
    // "C:\" in quotes arrives as C:" because \" means a quote.
    if (!only.empty() && only.back() == '"') only.back() = '\\';
    // Win+E or a folder: a new tab, where a window is open already.
    const bool home = only == "--home";
    if ((home || only.rfind("--", 0) != 0) && HandToOpenWindow(home ? "" : only)) {
      return EXIT_SUCCESS;
    }
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!pick && !::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  if (!pick) RefreshDialog();

  // Initialize COM, so that it is available for use in the library and/or
  // plugins. OleInitialize adds drag and drop on top of COM.
  ::OleInitialize(nullptr);

  flutter::DartProject project(L"data");

  const bool setup = std::find(command_line_arguments.begin(), command_line_arguments.end(), "--setup") != command_line_arguments.end();
  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(60, 40);
  Win32Window::Size size(1280, 800);
  // Small laptop screens: fit between the edges of the desktop. Create()
  // scales these sizes, so measure in the same unscaled units.
  RECT work;
  if (SystemParametersInfo(SPI_GETWORKAREA, 0, &work, 0)) {
    const double scale = GetDpiForSystem() / 96.0;
    const auto w = static_cast<unsigned int>((work.right - work.left) / scale);
    const auto h = static_cast<unsigned int>((work.bottom - work.top) / scale);
    if (w < size.width + origin.x || h < size.height + origin.y) {
      origin = Win32Window::Point(10, 10);
      size.width = std::min(size.width, w - 20);
      size.height = std::min(size.height, h - 20);
    }
  }
  // Fills the screen from its first picture on; the size above is for when it is
  // made smaller. The window for other programs has to find its screen first.
  if (!window.Create(L"IngUn Explorer", origin, size, !setup && !pick)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::OleUninitialize();
  return EXIT_SUCCESS;
}
