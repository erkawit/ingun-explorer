#include "write_image.h"

#include "disk.h"

#include <shellapi.h>
#include <winnetwk.h>

#include <algorithm>
#include <atomic>
#include <cstring>
#include <memory>

namespace {

constexpr DWORD kChunk = 4 * 1024 * 1024;

std::string Utf8(const std::wstring& w) {
  const int n = WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()), nullptr, 0, nullptr, nullptr);
  std::string s(n, 0);
  WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()), s.data(), n, nullptr, nullptr);
  return s;
}

std::wstring Utf16(const std::string& s) {
  const int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0);
  std::wstring w(n, 0);
  MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), w.data(), n);
  return w;
}

std::wstring Physical(int disk) { return L"\\\\.\\PhysicalDrive" + std::to_wstring(disk); }

// Size of the disk and of its sectors.
bool Geometry(const Handle& h, int64_t* size, DWORD* sector) {
  DISK_GEOMETRY_EX g = {};
  DWORD n = 0;
  if (!h || !DeviceIoControl(h.get(), IOCTL_DISK_GET_DRIVE_GEOMETRY_EX, nullptr, 0, &g, sizeof(g), &n, nullptr)) return false;
  *size = g.DiskSize.QuadPart;
  *sector = g.Geometry.BytesPerSector;
  return *size > 0 && *sector > 0 && kChunk % *sector == 0;
}

std::string Trimmed(const char* s) {
  std::string t(s);
  t.erase(0, t.find_first_not_of(' '));
  t.erase(t.find_last_not_of(' ') + 1);
  // Makers put anything there; it travels in a command line.
  for (char& c : t) {
    if (c < ' ' || c > '~' || c == '"' || c == '\\') c = '_';
  }
  return t;
}

// Every volume on the disk, those without a letter as well.
std::vector<std::wstring> VolumesOn(int disk) {
  std::vector<std::wstring> out;
  wchar_t name[MAX_PATH] = {};
  HANDLE find = FindFirstVolumeW(name, MAX_PATH);
  if (find == INVALID_HANDLE_VALUE) return out;
  do {
    std::wstring v(name);
    // With the backslash at the end it would be the root folder.
    if (!v.empty() && v.back() == L'\\') v.pop_back();
    if (DiskOf(Open(v, 0)) == disk) out.push_back(v);
  } while (FindNextVolumeW(find, name, MAX_PATH));
  FindVolumeClose(find);
  return out;
}

struct Pages {
  explicit Pages(DWORD n) : data(static_cast<BYTE*>(VirtualAlloc(nullptr, n, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE))) {}
  ~Pages() {
    if (data) VirtualFree(data, 0, MEM_RELEASE);
  }
  Pages(const Pages&) = delete;
  Pages& operator=(const Pages&) = delete;
  BYTE* data;
};

bool Seek(const Handle& h, int64_t at) {
  LARGE_INTEGER p;
  p.QuadPart = at;
  return SetFilePointerEx(h.get(), p, nullptr, FILE_BEGIN) != 0;
}

// Reads until `want` bytes or the end.
bool Fill(const Handle& h, BYTE* to, DWORD want, DWORD* got) {
  *got = 0;
  while (*got < want) {
    DWORD n = 0;
    if (!ReadFile(h.get(), to + *got, want - *got, &n, nullptr)) return false;
    if (n == 0) break;
    *got += n;
  }
  return true;
}

}  // namespace

std::vector<DiskTarget> WriteTargets() {
  std::vector<DiskTarget> out;
  wchar_t windows[MAX_PATH] = {};
  GetWindowsDirectoryW(windows, MAX_PATH);
  const int system = DiskOf(Open(Device(windows[0]), 0));
  // Without knowing which disk Windows runs from, none is safe.
  if (system < 0) return out;
  for (int i = 0; i < 64; i++) {
    if (i == system) continue;
    // No access rights asked, so this needs no administrator.
    Handle h = Open(Physical(i), 0);
    if (!h) continue;
    STORAGE_PROPERTY_QUERY q = {};
    q.PropertyId = StorageDeviceProperty;
    q.QueryType = PropertyStandardQuery;
    alignas(STORAGE_DEVICE_DESCRIPTOR) char buffer[2048] = {};
    DWORD n = 0;
    if (!DeviceIoControl(h.get(), IOCTL_STORAGE_QUERY_PROPERTY, &q, sizeof(q), buffer, sizeof(buffer) - 1, &n, nullptr)) continue;
    const auto* d = reinterpret_cast<const STORAGE_DEVICE_DESCRIPTOR*>(buffer);
    // Tablets keep Windows on a soldered card, which says it cannot be removed.
    const bool card = (d->BusType == BusTypeSd || d->BusType == BusTypeMmc) && d->RemovableMedia;
#ifdef INGUN_CHECK
    // Only in the program that tests this: a virtual disk stands in for a stick.
    if (d->BusType != BusTypeUsb && !card && d->BusType != BusTypeFileBackedVirtual) continue;
#else
    if (d->BusType != BusTypeUsb && !card) continue;
#endif
    int64_t size = 0;
    DWORD sector = 0;
    // A card reader without a card has no size.
    if (!Geometry(h, &size, &sector)) continue;
    const auto text = [&](DWORD at) { return at > 0 && at < sizeof(buffer) ? Trimmed(buffer + at) : std::string(); };
    DiskTarget t = {i, "", "", size, {}};
    const std::string maker = text(d->VendorIdOffset), model = text(d->ProductIdOffset);
    t.name = maker.empty() ? model : model.empty() ? maker : maker + " " + model;
    t.id = t.name + "|" + text(d->SerialNumberOffset) + "|" + std::to_string(size);
    const DWORD mask = GetLogicalDrives();
    for (int l = 0; l < 26; l++) {
      const wchar_t letter = static_cast<wchar_t>(L'A' + l);
      if (!(mask & (1u << l))) continue;
      const UINT type = GetDriveTypeW(Root(letter).c_str());
      if ((type == DRIVE_REMOVABLE || type == DRIVE_FIXED) && DiskOf(Open(Device(letter), 0)) == i) t.letters.push_back(letter);
    }
    out.push_back(std::move(t));
  }
  return out;
}

std::string WriteDisk(const std::wstring& image, int disk, int64_t size, bool check, Report report) {
  Handle from(CreateFileW(image.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING, FILE_FLAG_SEQUENTIAL_SCAN, nullptr));
  if (!from) return Message(GetLastError());
  LARGE_INTEGER length = {};
  if (!GetFileSizeEx(from.get(), &length)) return Message(GetLastError());
  if (length.QuadPart <= 0) return Message(ERROR_BAD_LENGTH);
  Handle to(CreateFileW(Physical(disk).c_str(), GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_EXISTING,
                        FILE_FLAG_NO_BUFFERING | FILE_FLAG_WRITE_THROUGH, nullptr));
  if (!to) return Message(GetLastError());
  int64_t real = 0;
  DWORD sector = 0;
  if (!Geometry(to, &real, &sector) || real != size) return Message(ERROR_DEV_NOT_EXIST);
  if (length.QuadPart > real) return Message(ERROR_DISK_FULL);

  // Windows only lets go of the disk's volumes while they are locked, and
  // takes them back when these handles close.
  std::vector<Handle> volumes;
  for (const auto& v : VolumesOn(disk)) {
    Handle h = Open(v, GENERIC_READ | GENERIC_WRITE);
    if (!h) return Message(GetLastError());
    bool locked = false;
    for (int i = 0; i < 20 && !locked; i++) {
      if (i) Sleep(250);
      locked = Control(h, FSCTL_LOCK_VOLUME);
    }
    if (!locked) return GetLastError() == ERROR_ACCESS_DENIED ? "busy" : Message(GetLastError());
    volumes.push_back(std::move(h));
  }
  for (const auto& h : volumes) {
    if (!Control(h, FSCTL_DISMOUNT_VOLUME)) return Message(GetLastError());
  }

  Pages buffer(kChunk), first(kChunk), back(kChunk);
  if (!buffer.data || !first.data || !back.data) return Message(ERROR_NOT_ENOUGH_MEMORY);
  const auto padded = [sector](DWORD n) { return (n + sector - 1) / sector * sector; };
  const auto write = [&](int64_t at, const BYTE* data, DWORD n) {
    DWORD done = 0;
    return Seek(to, at) && WriteFile(to.get(), data, n, &done, nullptr) && done == n;
  };
  // The start holds the list of partitions. It is cleared first and written
  // last, so Windows sees no half-written drive, and one that was cut short is
  // plainly empty.
  DWORD head = 0;
  if (!Fill(from, first.data, kChunk, &head)) return Message(GetLastError());
  if (!write(0, buffer.data, padded(head))) return Message(GetLastError());
  int64_t at = head;
  while (at < length.QuadPart) {
    if (!report("write", static_cast<double>(at) / length.QuadPart)) return "cancelled";
    DWORD n = 0;
    if (!Fill(from, buffer.data, kChunk, &n)) return Message(GetLastError());
    if (n == 0) return Message(ERROR_HANDLE_EOF);
    memset(buffer.data + n, 0, kChunk - n);
    if (!write(at, buffer.data, padded(n))) return Message(GetLastError());
    at += n;
  }
  if (!write(0, first.data, padded(head))) return Message(GetLastError());
  FlushFileBuffers(to.get());

  if (check) {
    if (!Seek(from, 0) || !Seek(to, 0)) return Message(GetLastError());
    for (at = 0; at < length.QuadPart;) {
      if (!report("check", static_cast<double>(at) / length.QuadPart)) return "cancelled";
      DWORD n = 0, m = 0;
      if (!Fill(from, buffer.data, kChunk, &n)) return Message(GetLastError());
      if (n == 0) return Message(ERROR_HANDLE_EOF);
      if (!Fill(to, back.data, padded(n), &m)) return Message(GetLastError());
      if (m < n || memcmp(buffer.data, back.data, n) != 0) return "different";
      at += n;
    }
  }
  report(check ? "check" : "write", 1);
  // Has Windows read the new list of partitions.
  Control(to, IOCTL_DISK_UPDATE_PROPERTIES);
  return "ok";
}

std::string WriteImage(const std::wstring& image, int disk, const std::string& id, bool check, Report report) {
  static std::atomic<int> count{0};
  const std::wstring pipe =
      L"\\\\.\\pipe\\ingun-write-" + std::to_wstring(GetCurrentProcessId()) + L"-" + std::to_wstring(GetTickCount64()) + L"-" + std::to_wstring(count++);
  // The second copy tells through this how far it is. When this side closes,
  // it stops.
  Handle in(CreateNamedPipeW(pipe.c_str(), PIPE_ACCESS_INBOUND | FILE_FLAG_FIRST_PIPE_INSTANCE | FILE_FLAG_OVERLAPPED,
                             PIPE_TYPE_MESSAGE | PIPE_READMODE_MESSAGE | PIPE_WAIT | PIPE_REJECT_REMOTE_CLIENTS, 1, 0, 4096, 0, nullptr));
  if (!in) return Message(GetLastError());
  Handle event(CreateEventW(nullptr, TRUE, FALSE, nullptr));

  wchar_t exe[MAX_PATH * 4] = {};
  GetModuleFileNameW(nullptr, exe, MAX_PATH * 4);
  // An administrator does not see the network drives of this window, so those
  // go by the server's name.
  std::wstring file = image;
  if (file.size() > 2 && file[1] == L':') {
    wchar_t remote[1024] = {};
    DWORD size = 1024;
    if (WNetGetConnectionW(file.substr(0, 2).c_str(), remote, &size) == NO_ERROR) file = remote + file.substr(2);
  }
  // File names cannot hold quotes, and a file's path does not end in a backslash.
  const std::wstring args = std::wstring(kWriteImage) + L" \"" + file + L"\" " + std::to_wstring(disk) + L" \"" + Utf16(id) + L"\" " +
                            (check ? L"1" : L"0") + L" " + pipe;
  SHELLEXECUTEINFOW x = {};
  x.cbSize = sizeof(x);
  x.fMask = SEE_MASK_NOCLOSEPROCESS | SEE_MASK_NOASYNC | SEE_MASK_FLAG_NO_UI;
  x.lpVerb = L"runas";
  x.lpFile = exe;
  x.lpParameters = args.c_str();
  x.nShow = SW_HIDE;
  if (!ShellExecuteExW(&x)) return GetLastError() == ERROR_CANCELLED ? "cancelled" : Message(GetLastError());
  const HANDLE process = x.hProcess;

  // Waits for the pipe, but no longer than the second copy lives.
  const auto wait = [&](OVERLAPPED* o, DWORD* n) {
    HANDLE both[] = {event.get(), process};
    if (WaitForMultipleObjects(process ? 2 : 1, both, FALSE, INFINITE) != WAIT_OBJECT_0) {
      // Its last words may still have arrived.
      if (WaitForSingleObject(event.get(), 200) != WAIT_OBJECT_0) {
        CancelIoEx(in.get(), o);
        GetOverlappedResult(in.get(), o, n, TRUE);
        return false;
      }
    }
    return GetOverlappedResult(in.get(), o, n, FALSE) != 0;
  };
  OVERLAPPED o = {};
  o.hEvent = event.get();
  DWORD n = 0;
  bool ok = ConnectNamedPipe(in.get(), &o) != 0 || GetLastError() == ERROR_PIPE_CONNECTED || (GetLastError() == ERROR_IO_PENDING && wait(&o, &n));
  std::string result;
  while (ok && result.empty()) {
    char line[4096] = {};
    ResetEvent(event.get());
    o = {};
    o.hEvent = event.get();
    ok = ReadFile(in.get(), line, sizeof(line) - 1, nullptr, &o) || GetLastError() == ERROR_IO_PENDING;
    ok = ok && wait(&o, &n);
    if (!ok) break;
    // "w 0.25", "c 0.5" or "= ok"
    if (line[0] == '=') {
      result = line + 2;
    } else if (!report(line[0] == 'c' ? "check" : "write", atof(line + 2))) {
      result = "cancelled";
    }
  }
  if (result.empty()) result = Message(ERROR_PROCESS_ABORTED);
  if (result == "cancelled") {
    // The drive is free again once the second copy is gone.
    DisconnectNamedPipe(in.get());
    if (process) WaitForSingleObject(process, 30000);
  }
  if (process) CloseHandle(process);
  return result;
}

int WriteImageMain(int argc, wchar_t** argv) {
  if (argc != 7) return EXIT_FAILURE;
  const std::wstring image = argv[2], pipe = argv[6];
  if (pipe.rfind(L"\\\\.\\pipe\\ingun-write-", 0) != 0) return EXIT_FAILURE;
  // The other side may only know who this is, not act as it.
  Handle out(CreateFileW(pipe.c_str(), GENERIC_WRITE, 0, nullptr, OPEN_EXISTING, SECURITY_SQOS_PRESENT | SECURITY_IDENTIFICATION, nullptr));
  if (!out) return EXIT_FAILURE;
  const auto say = [&](const std::string& line) {
    DWORD n = 0;
    return WriteFile(out.get(), line.data(), static_cast<DWORD>(line.size()), &n, nullptr) != 0;
  };
  // Looks again, now that it counts: sticks can have been swapped while
  // Windows was asking.
  const int disk = _wtoi(argv[3]);
  const std::string id = Utf8(argv[4]);
  std::string result = Message(ERROR_DEV_NOT_EXIST);
  for (const auto& t : WriteTargets()) {
    if (t.disk != disk || t.id != id) continue;
    // Clearing the drive would take the image with it.
    if (std::count(t.letters.begin(), t.letters.end(), towupper(image[0]))) continue;
    ULONGLONG last = 0;
    result = WriteDisk(image, disk, t.size, argv[5][0] == L'1', [&](const char* phase, double part) {
      const ULONGLONG now = GetTickCount64();
      if (part < 1 && now - last < 150) return true;
      last = now;
      return say(std::string(1, phase[0]) + " " + std::to_string(part));
    });
  }
  say("= " + result);
  return result == "ok" ? EXIT_SUCCESS : EXIT_FAILURE;
}
