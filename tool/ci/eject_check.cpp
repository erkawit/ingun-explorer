// Runs the app's own code for drives, without its window:
//   eject_check drives | eject X | disconnect X [force]
#include "../../windows/runner/eject.cpp"

#include <cstdio>

int wmain(int argc, wchar_t** argv) {
  const std::wstring what = argc > 1 ? argv[1] : L"drives";
  if (what == L"eject" && argc > 2) {
    printf("%s\n", EjectDrive(argv[2][0]).c_str());
  } else if (what == L"disconnect" && argc > 2) {
    printf("%s\n", DisconnectDrive(argv[2][0], argc > 3).c_str());
  } else {
    for (const auto& d : Drives()) {
      DEVINST node = 0;
      wchar_t id[MAX_DEVICE_ID_LEN + 1] = L"";
      if (d.disk >= 0 && FindDisk(d.disk, &node)) CM_Get_Device_IDW(node, id, MAX_DEVICE_ID_LEN, 0);
      printf("%lc external=%d empty=%d disk=%d bus=%d remote=%ls device=%ls\n", d.letter, d.external, d.empty, d.disk,
             static_cast<int>(BusOf(Open(Device(d.letter), 0))), d.remote.c_str(), id);
    }
  }
  return 0;
}
