#ifndef RUNNER_DEFAULT_H_
#define RUNNER_DEFAULT_H_

#include <string>

// Lets this program open folders, drives and Win+E in place of File Explorer,
// for the current user only.
//
// Offered only to an installed copy: its uninstaller puts everything back. Without that, removing the program would leave folders
// that do not open.
bool DefaultAvailable();
bool DefaultIsOn();
bool SetDefault(bool on);

// For the uninstaller: gives folders and file dialogs back to Windows, for
// everyone who is signed in.
void GiveBack();

// Hands a folder to a window that is already open; false if there is none.
bool HandToOpenWindow(const std::string& path);

// WM_COPYDATA with this number carries a path in UTF-8, or nothing for a new tab.
constexpr unsigned long kOpenPath = 0x496E6755;
// Marks the windows that take one.
constexpr wchar_t kTakesPaths[] = L"IngUnTakesPaths";

#endif  // RUNNER_DEFAULT_H_
