#ifndef RUNNER_BURN_H_
#define RUNNER_BURN_H_

#include <cstdint>
#include <functional>
#include <string>
#include <vector>

// A drive that can write discs, and the disc in it.
struct Burner {
  std::string id;
  std::string name;
  std::string disc;  // such as "DVD+RW"; empty = nothing in it that can be written
  bool blank;
  bool erasable;
  int64_t size;  // bytes that fit on the whole disc
};
std::vector<Burner> Burners();

// How far it is: "prepare", "erase", "write", "finish" or "check", and 0 to 1.
// False = stop, which writing obeys and the other phases do not.
using BurnProgress = std::function<bool(const char* phase, double part)>;

// Both take minutes, and return "ok", "cancelled" or what Windows says went
// wrong. `erase` clears a disc that has something on it; without it such a disc
// is refused. `big`: one of the files is 4 GB or more.
std::string BurnFiles(const std::string& id, const std::vector<std::wstring>& paths, const std::wstring& label, bool big, bool erase,
                      bool check, BurnProgress report);
std::string BurnImage(const std::string& id, const std::wstring& image, bool erase, bool check, BurnProgress report);

#endif  // RUNNER_BURN_H_
