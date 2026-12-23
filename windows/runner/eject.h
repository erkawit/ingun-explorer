#ifndef RUNNER_EJECT_H_
#define RUNNER_EJECT_H_

#include <string>
#include <vector>

// What a drive letter stands for, as far as unplugging it goes.
struct DriveInfo {
  wchar_t letter;
  bool external;        // USB sticks and disks, memory cards, discs and disc images
  bool empty;           // a card reader or a drive without anything in it
  int disk;             // letters on the same disk share this number; -1 = unknown
  std::wstring remote;  // \\server\share of a network drive
};
std::vector<DriveInfo> Drives();

// Both can take seconds. "ok", "busy" when something still uses the drive, or
// what Windows says went wrong.
std::string EjectDrive(wchar_t letter);
// Also forgets the drive, so Windows does not connect it again at sign-in.
// `force` cuts off files that are open.
std::string DisconnectDrive(wchar_t letter, bool force);

#endif  // RUNNER_EJECT_H_
