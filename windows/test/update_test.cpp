#include <windows.h>

#include <filesystem>
#include <fstream>
#include <iostream>
#include <string>

#include "../runner/update.h"

namespace fs = std::filesystem;

static int failed = 0;
static void Check(bool ok, const char* what) {
  std::cout << (ok ? "ok    " : "FAIL  ") << what << "\n";
  if (!ok) failed++;
}
static void Put(const fs::path& p, const std::string& s) {
  fs::create_directories(p.parent_path());
  std::ofstream(p, std::ios::binary) << s;
}
static std::string Get(const fs::path& p) {
  std::ifstream f(p, std::ios::binary);
  return std::string(std::istreambuf_iterator<char>(f), {});
}

int main() {
  const fs::path root = fs::temp_directory_path() / L"chitragupta update ચિત્ર", from = root / L"new", to = root / L"app";
  fs::remove_all(root);
  auto old = [&] {
    fs::remove_all(root);
    Put(to / L"chitragupta.exe", "old");
    Put(to / L"data" / L"app.so", "old");
    Put(to / L"data" / L"gone.txt", "old");
    Put(to / L"my own.txt", "mine");
    Put(from / L"chitragupta.exe", "new");
    Put(from / L"data" / L"app.so", "new");
    Put(from / L"added.dll", "new");
  };
  old();
  Check(update::Replace(from.wstring(), to.wstring(), 1), "replaces");
  Check(Get(to / L"chitragupta.exe") == "new" && Get(to / L"data" / L"app.so") == "new" && Get(to / L"added.dll") == "new", "every file is the new one");
  Check(!fs::exists(to / L"data" / L"gone.txt"), "what the new version dropped is gone");
  Check(Get(to / L"my own.txt") == "mine", "other files are left alone");
  Check(!fs::exists(to / L".old-version"), "nothing is left behind");

  old();
  HANDLE held = ::CreateFileW((to / L"data" / L"app.so").c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING, 0, nullptr);
  Check(!update::Replace(from.wstring(), to.wstring(), 1), "a file in use stops it");
  ::CloseHandle(held);
  Check(Get(to / L"chitragupta.exe") == "old" && Get(to / L"data" / L"app.so") == "old" && Get(to / L"data" / L"gone.txt") == "old", "and the old version is whole");
  Check(!fs::exists(to / L"added.dll") && !fs::exists(to / L".old-version"), "with nothing half done");
  Check(!update::Replace((root / L"none").wstring(), to.wstring(), 1) && Get(to / L"chitragupta.exe") == "old", "nothing to copy changes nothing");
  fs::remove_all(root);
  std::cout << (failed ? "FAILED\n" : "All passed\n");
  return failed;
}
