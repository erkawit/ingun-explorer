#ifndef RUNNER_DISK_H_
#define RUNNER_DISK_H_

// Small helpers for drives, shared by eject.cpp, write_image.cpp and burn.cpp.

#include <windows.h>
#include <winioctl.h>

#include <cwctype>
#include <string>
#include <utility>

class Handle {
 public:
  explicit Handle(HANDLE h) : h_(h) {}
  Handle(Handle&& o) noexcept : h_(o.h_) { o.h_ = INVALID_HANDLE_VALUE; }
  Handle(const Handle&) = delete;
  Handle& operator=(const Handle&) = delete;
  Handle& operator=(Handle&& o) noexcept {
    std::swap(h_, o.h_);
    return *this;
  }
  ~Handle() {
    if (h_ != INVALID_HANDLE_VALUE) CloseHandle(h_);
  }
  HANDLE get() const { return h_; }
  explicit operator bool() const { return h_ != INVALID_HANDLE_VALUE; }

 private:
  HANDLE h_;
};

inline Handle Open(const std::wstring& device, DWORD access) {
  return Handle(CreateFileW(device.c_str(), access, FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_EXISTING, 0, nullptr));
}

inline std::wstring Root(wchar_t letter) { return std::wstring(1, letter) + L":\\"; }
inline std::wstring Device(wchar_t letter) { return std::wstring(L"\\\\.\\") + letter + L":"; }

inline bool Control(const Handle& h, DWORD code, void* in = nullptr, DWORD size = 0) {
  DWORD n = 0;
  return DeviceIoControl(h.get(), code, in, size, nullptr, 0, &n, nullptr) != 0;
}

inline int DiskOf(const Handle& h) {
  STORAGE_DEVICE_NUMBER d = {};
  DWORD n = 0;
  return h && DeviceIoControl(h.get(), IOCTL_STORAGE_GET_DEVICE_NUMBER, nullptr, 0, &d, sizeof(d), &n, nullptr) &&
                 d.DeviceType == FILE_DEVICE_DISK
             ? static_cast<int>(d.DeviceNumber)
             : -1;
}

inline STORAGE_BUS_TYPE BusOf(const Handle& h) {
  STORAGE_PROPERTY_QUERY q = {};
  q.PropertyId = StorageDeviceProperty;
  q.QueryType = PropertyStandardQuery;
  STORAGE_DEVICE_DESCRIPTOR d = {};
  DWORD n = 0;
  // The serial number and the like do not fit, which does not matter here.
  return h && DeviceIoControl(h.get(), IOCTL_STORAGE_QUERY_PROPERTY, &q, sizeof(q), &d, sizeof(d), &n, nullptr) ? d.BusType
                                                                                                               : BusTypeUnknown;
}

inline std::string Message(DWORD code) {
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

#endif  // RUNNER_DISK_H_
