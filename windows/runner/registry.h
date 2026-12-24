#ifndef RUNNER_REGISTRY_H_
#define RUNNER_REGISTRY_H_

#include <windows.h>

#include <optional>
#include <string>

// Text values of this user's part of the registry.

inline std::optional<std::wstring> ReadText(const std::wstring& key, const wchar_t* name, HKEY root = HKEY_CURRENT_USER) {
  DWORD bytes = 0;
  if (RegGetValueW(root, key.c_str(), name, RRF_RT_REG_SZ, nullptr, nullptr, &bytes) != ERROR_SUCCESS) return std::nullopt;
  std::wstring s(bytes / sizeof(wchar_t) + 1, 0);
  bytes = static_cast<DWORD>(s.size() * sizeof(wchar_t));
  if (RegGetValueW(root, key.c_str(), name, RRF_RT_REG_SZ, nullptr, s.data(), &bytes) != ERROR_SUCCESS) return std::nullopt;
  s.resize(wcsnlen(s.data(), s.size()));
  return s;
}

inline bool WriteText(const std::wstring& key, const wchar_t* name, const std::wstring& value) {
  return RegSetKeyValueW(HKEY_CURRENT_USER, key.c_str(), name, REG_SZ, value.c_str(),
                         static_cast<DWORD>((value.size() + 1) * sizeof(wchar_t))) == ERROR_SUCCESS;
}

inline void RemoveText(const std::wstring& key, const wchar_t* name) { RegDeleteKeyValueW(HKEY_CURRENT_USER, key.c_str(), name); }

// Runs [work] for everyone who is signed in, as far as this program may. An
// uninstaller for all users runs as an administrator, who can be someone else
// than the person whose folders and dialogs have to be given back.
template <class F>
void ForEveryone(F work) {
  work();
  wchar_t sid[200];
  for (DWORD i = 0; RegEnumKeyW(HKEY_USERS, i, sid, 200) == ERROR_SUCCESS; i++) {
    // People, not the system's own accounts, nor the "_Classes" beside each.
    if (wcsncmp(sid, L"S-1-5-21-", 9) != 0 && wcsncmp(sid, L"S-1-12-1-", 9) != 0) continue;
    if (wcschr(sid, L'_')) continue;
    HKEY other = nullptr;
    if (RegOpenKeyExW(HKEY_USERS, sid, 0, KEY_ALL_ACCESS, &other) != ERROR_SUCCESS) continue;
    if (RegOverridePredefKey(HKEY_CURRENT_USER, other) == ERROR_SUCCESS) {
      work();
      RegOverridePredefKey(HKEY_CURRENT_USER, nullptr);
    }
    RegCloseKey(other);
  }
}

// Where this program is.
inline std::wstring OwnPath() {
  std::wstring s(32768, 0);
  s.resize(GetModuleFileNameW(nullptr, s.data(), static_cast<DWORD>(s.size())));
  return s;
}

#endif  // RUNNER_REGISTRY_H_
