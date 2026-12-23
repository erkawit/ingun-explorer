#include "eject.h"

#include <windows.h>
// After windows.h, which has seen winioctl.h: this second time it puts the
// values of its GUIDs into this file.
#include <initguid.h>
#include <winioctl.h>
#include <cfgmgr32.h>
#include <devpkey.h>
#include <shlobj.h>
#include <winnetwk.h>

#include <cwchar>
#include <cwctype>
#include <utility>

namespace {

class Handle {
 public:
  explicit Handle(HANDLE h) : h_(h) {}
  Handle(Handle&& o) noexcept : h_(o.h_) { o.h_ = INVALID_HANDLE_VALUE; }
  Handle(const Handle&) = delete;
  Handle& operator=(const Handle&) = delete;
  ~Handle() {
    if (h_ != INVALID_HANDLE_VALUE) CloseHandle(h_);
  }
  HANDLE get() const { return h_; }
  explicit operator bool() const { return h_ != INVALID_HANDLE_VALUE; }

 private:
  HANDLE h_;
};

Handle Open(const std::wstring& device, DWORD access) {
  return Handle(CreateFileW(device.c_str(), access, FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_EXISTING, 0, nullptr));
}

std::wstring Root(wchar_t letter) { return std::wstring(1, letter) + L":\\"; }
std::wstring Device(wchar_t letter) { return std::wstring(L"\\\\.\\") + letter + L":"; }

bool Control(const Handle& h, DWORD code, void* in = nullptr, DWORD size = 0) {
  DWORD n = 0;
  return DeviceIoControl(h.get(), code, in, size, nullptr, 0, &n, nullptr) != 0;
}

int DiskOf(const Handle& h) {
  STORAGE_DEVICE_NUMBER d = {};
  DWORD n = 0;
  return h && DeviceIoControl(h.get(), IOCTL_STORAGE_GET_DEVICE_NUMBER, nullptr, 0, &d, sizeof(d), &n, nullptr) &&
                 d.DeviceType == FILE_DEVICE_DISK
             ? static_cast<int>(d.DeviceNumber)
             : -1;
}

STORAGE_BUS_TYPE BusOf(const Handle& h) {
  STORAGE_PROPERTY_QUERY q = {};
  q.PropertyId = StorageDeviceProperty;
  q.QueryType = PropertyStandardQuery;
  STORAGE_DEVICE_DESCRIPTOR d = {};
  DWORD n = 0;
  // The serial number and the like do not fit, which does not matter here.
  return h && DeviceIoControl(h.get(), IOCTL_STORAGE_QUERY_PROPERTY, &q, sizeof(q), &d, sizeof(d), &n, nullptr) ? d.BusType
                                                                                                               : BusTypeUnknown;
}

std::string Message(DWORD code) {
  wchar_t* text = nullptr;
  FormatMessageW(FORMAT_MESSAGE_ALLOCATE_BUFFER | FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS, nullptr, code, 0,
                 reinterpret_cast<wchar_t*>(&text), 0, nullptr);
  std::wstring w = text ? text : L"";
  if (text) LocalFree(text);
  while (!w.empty() && iswspace(w.back())) w.pop_back();
  if (w.empty()) w = L"Windows error " + std::to_wstring(code);
  int n = WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()), nullptr, 0, nullptr, nullptr);
  std::string s(n, 0);
  WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()), s.data(), n, nullptr, nullptr);
  return s;
}

// Sticks, cards and discs: Windows writes out what is left, lets go of every
// letter on the disk and ejects what is in the drive. A card reader stays.
std::string EjectMedia(const std::vector<wchar_t>& letters) {
  std::vector<Handle> open;
  for (wchar_t letter : letters) {
    const bool disc = GetDriveTypeW(Root(letter).c_str()) == DRIVE_CDROM;
    Handle h = Open(Device(letter), disc ? GENERIC_READ : GENERIC_READ | GENERIC_WRITE);
    if (!h) return Message(GetLastError());
    // Virus scanners and the like let go after a moment.
    bool locked = false;
    for (int i = 0; i < 12 && !locked; i++) {
      if (i) Sleep(250);
      locked = Control(h, FSCTL_LOCK_VOLUME);
    }
    // Closing the handles gives back the locks taken so far.
    if (!locked) return GetLastError() == ERROR_ACCESS_DENIED ? "busy" : Message(GetLastError());
    open.push_back(std::move(h));
  }
  for (const auto& h : open) {
    if (!Control(h, FSCTL_DISMOUNT_VOLUME)) return Message(GetLastError());
  }
  PREVENT_MEDIA_REMOVAL allow = {FALSE};
  Control(open.front(), IOCTL_STORAGE_MEDIA_REMOVAL, &allow, sizeof(allow));
  if (!Control(open.front(), IOCTL_STORAGE_EJECT_MEDIA)) return Message(GetLastError());
  return "ok";
}

bool FindDisk(int disk, DEVINST* out) {
  ULONG size = 0;
  GUID kind = GUID_DEVINTERFACE_DISK;
  if (CM_Get_Device_Interface_List_SizeW(&size, &kind, nullptr, CM_GET_DEVICE_INTERFACE_LIST_PRESENT) != CR_SUCCESS || !size) return false;
  std::vector<wchar_t> list(size);
  if (CM_Get_Device_Interface_ListW(&kind, nullptr, list.data(), size, CM_GET_DEVICE_INTERFACE_LIST_PRESENT) != CR_SUCCESS) return false;
  for (const wchar_t* p = list.data(); *p; p += wcslen(p) + 1) {
    if (DiskOf(Open(p, 0)) != disk) continue;
    wchar_t id[MAX_DEVICE_ID_LEN + 1] = {};
    ULONG bytes = sizeof(id);
    DEVPROPTYPE type = 0;
    return CM_Get_Device_Interface_PropertyW(p, &DEVPKEY_Device_InstanceId, &type, reinterpret_cast<PBYTE>(id), &bytes, 0) == CR_SUCCESS &&
           CM_Locate_DevNodeW(out, id, CM_LOCATE_DEVNODE_NORMAL) == CR_SUCCESS;
  }
  return false;
}

// Disks: the same as "Safely remove hardware". It needs no administrator.
std::string EjectDevice(int disk) {
  DEVINST node = 0, up = 0;
  if (!FindDisk(disk, &node) || CM_Get_Parent(&up, node, 0) != CR_SUCCESS) return Message(ERROR_DEV_NOT_EXIST);
  // A device with several functions has one more level. Never go further: a
  // hub or a dock would take everything on it along.
  wchar_t id[MAX_DEVICE_ID_LEN + 1] = {};
  if (CM_Get_Device_IDW(up, id, MAX_DEVICE_ID_LEN, 0) == CR_SUCCESS && wcsstr(id, L"&MI_")) {
    DEVINST whole = 0;
    if (CM_Get_Parent(&whole, up, 0) == CR_SUCCESS) up = whole;
  }
  for (int i = 0; i < 4; i++) {
    if (i) Sleep(500);
    PNP_VETO_TYPE veto = PNP_VetoTypeUnknown;
    wchar_t name[MAX_PATH] = {};
    // With room for the name Windows shows no message of its own.
    const CONFIGRET r = CM_Request_Device_EjectW(up, &veto, name, MAX_PATH, 0);
    if (r == CR_SUCCESS && veto == PNP_VetoTypeUnknown) return "ok";
    if (r != CR_SUCCESS && r != CR_REMOVE_VETOED) return Message(CM_MapCrToWin32Err(r, ERROR_GEN_FAILURE));
  }
  return "busy";
}

}  // namespace

std::vector<DriveInfo> Drives() {
  std::vector<DriveInfo> out;
  wchar_t windows[MAX_PATH] = {};
  GetWindowsDirectoryW(windows, MAX_PATH);
  const int system = DiskOf(Open(Device(windows[0]), 0));
  const DWORD mask = GetLogicalDrives();
  for (int i = 0; i < 26; i++) {
    if (!(mask & (1u << i))) continue;
    DriveInfo d = {static_cast<wchar_t>(L'A' + i), false, false, -1, L""};
    const UINT type = GetDriveTypeW(Root(d.letter).c_str());
    if (type == DRIVE_REMOTE) {
      wchar_t name[1024] = {};
      DWORD n = 1024;
      const wchar_t local[] = {d.letter, L':', 0};
      if (WNetGetConnectionW(local, name, &n) == NO_ERROR) d.remote = name;
    } else if (type == DRIVE_CDROM) {
      d.external = true;
    } else if (type == DRIVE_REMOVABLE || type == DRIVE_FIXED) {
      // No access rights asked, so this neither needs an administrator nor
      // wakes a sleeping disk.
      Handle h = Open(Device(d.letter), 0);
      d.disk = DiskOf(h);
      const auto bus = BusOf(h);
      d.external = type == DRIVE_REMOVABLE || bus == BusTypeUsb || bus == BusType1394;
      if (d.disk >= 0 && d.disk == system) d.external = false;
      if (type == DRIVE_REMOVABLE) {
        Handle r = Open(Device(d.letter), FILE_READ_ATTRIBUTES);
        d.empty = r && !Control(r, IOCTL_STORAGE_CHECK_VERIFY2) && (GetLastError() == ERROR_NOT_READY || GetLastError() == ERROR_NO_MEDIA_IN_DRIVE);
      }
    }
    out.push_back(d);
  }
  return out;
}

std::string EjectDrive(wchar_t letter) {
  const auto drives = Drives();
  const DriveInfo* drive = nullptr;
  for (const auto& d : drives) {
    if (d.letter == letter) drive = &d;
  }
  if (!drive || !drive->external) return Message(ERROR_NOT_SUPPORTED);
  if (GetDriveTypeW(Root(letter).c_str()) == DRIVE_FIXED) return EjectDevice(drive->disk);
  std::vector<wchar_t> letters = {letter};
  for (const auto& d : drives) {
    if (d.letter != letter && drive->disk >= 0 && d.disk == drive->disk) letters.push_back(d.letter);
  }
  const std::string r = EjectMedia(letters);
  if (r == "ok") {
    for (wchar_t l : letters) SHChangeNotify(SHCNE_MEDIAREMOVED, SHCNF_PATHW, Root(l).c_str(), nullptr);
  }
  return r;
}

std::string DisconnectDrive(wchar_t letter, bool force) {
  const wchar_t local[] = {letter, L':', 0};
  const DWORD r = WNetCancelConnection2W(local, CONNECT_UPDATE_PROFILE, force);
  if (r == ERROR_OPEN_FILES || r == ERROR_DEVICE_IN_USE) return "busy";
  if (r != NO_ERROR) return Message(r);
  SHChangeNotify(SHCNE_DRIVEREMOVED, SHCNF_PATHW, Root(letter).c_str(), nullptr);
  return "ok";
}
