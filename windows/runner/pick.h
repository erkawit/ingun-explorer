#ifndef RUNNER_PICK_H_
#define RUNNER_PICK_H_

#include <windows.h>

#include <string>

// The window in which another program chooses or saves files. ../dialog/dialog.cpp
// starts this program with --pick and two pipes: the request comes in on one,
// what was chosen goes out on the other. lib/pick has the contents.
//
// An older dialog.cpp can still be loaded in a program that has been running
// since before an update, so lines may be added to what they say to each
// other, but not changed.

constexpr wchar_t kPick[] = L"--pick";

// Posted to the window with a line from the other program: a std::string* to delete.
constexpr UINT kPickLine = WM_APP + 81;

// Reads the request; false if there is none.
bool PickStart(int argc, wchar_t** argv);
bool PickOn();
const std::string& PickRequest();

// Puts the window, still hidden, in front of the other program's.
void PickPlace(HWND window);
// It is on screen.
void PickReady(HWND window);
void PickSend(const std::string& text);
// It is about to close.
void PickEnd(HWND window);

#endif  // RUNNER_PICK_H_
