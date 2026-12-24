#ifndef RUNNER_WRITE_IMAGE_H_
#define RUNNER_WRITE_IMAGE_H_

#include <windows.h>

#include <cstdint>
#include <functional>
#include <string>
#include <vector>

// A USB stick, USB disk or memory card that an image may replace.
struct DiskTarget {
  int disk;                      // N of \\.\PhysicalDriveN
  std::string id;                // maker, model, serial number and size: another drive with the same N has another one
  std::string name;              // what people read
  int64_t size;
  std::vector<wchar_t> letters;  // the drives that would be lost
};
std::vector<DiskTarget> WriteTargets();

// How far it is: "write" or "check", and 0 to 1. False = stop.
using Report = std::function<bool(const char* phase, double part)>;

// Both return "ok", "cancelled", "busy" when something still uses the drive,
// or what went wrong.
//
// Asks for an administrator, whom Windows requires for this, and has a second
// copy of the app do it. Takes minutes.
// `layout`: the list of pieces from lib/core/usb_layout.dart, for an image whose
// files go on the drive; empty when the image is copied as it is.
std::string WriteImage(const std::wstring& image, const std::wstring& layout, int disk, const std::string& id, bool check, Report report);
// The writing itself, without looking at what kind of disk it is.
std::string WriteDisk(const std::wstring& image, const std::wstring& layout, int disk, int64_t size, bool check, Report report);

// The second copy: IngUnExplorer.exe --write-image <image> <disk> <id> <check> <pipe> [<layout>].
constexpr wchar_t kWriteImage[] = L"--write-image";
int WriteImageMain(int argc, wchar_t** argv);

#endif  // RUNNER_WRITE_IMAGE_H_
