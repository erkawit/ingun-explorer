#ifndef RUNNER_REGISTRY_H_
#define RUNNER_REGISTRY_H_

#include <windows.h>

#include <optional>
#include <string>

// Text values of this user's part of the registry.

inline std::optional<std::wstring> ReadText(const std::wstring& key, const wchar_t* name) {
  DWORD bytes = 0;
  if (RegGetValueW(HKEY_CURRENT_USER, key.c_str(), name, RRF_RT_REG_SZ, nullptr, nullptr, &bytes) != ERROR_SUCCESS) return std::nullopt;
  std::wstring s(bytes / sizeof(wchar_t) + 1, 0);
  bytes = static_cast<DWORD>(s.size() * sizeof(wchar_t));
  if (RegGetValueW(HKEY_CURRENT_USER, key.c_str(), name, RRF_RT_REG_SZ, nullptr, s.data(), &bytes) != ERROR_SUCCESS) return std::nullopt;
  s.resize(wcsnlen(s.data(), s.size()));
  return s;
}

inline bool WriteText(const std::wstring& key, const wchar_t* name, const std::wstring& value) {
  return RegSetKeyValueW(HKEY_CURRENT_USER, key.c_str(), name, REG_SZ, value.c_str(),
                         static_cast<DWORD>((value.size() + 1) * sizeof(wchar_t))) == ERROR_SUCCESS;
}

inline void RemoveText(const std::wstring& key, const wchar_t* name) { RegDeleteKeyValueW(HKEY_CURRENT_USER, key.c_str(), name); }

// Where this program is.
inline std::wstring OwnPath() {
  std::wstring s(32768, 0);
  s.resize(GetModuleFileNameW(nullptr, s.data(), static_cast<DWORD>(s.size())));
  return s;
}

#endif  // RUNNER_REGISTRY_H_
