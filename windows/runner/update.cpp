#include "update.h"

#include <filesystem>
#include <vector>

namespace update {

namespace fs = std::filesystem;

namespace {

// A virus scanner may hold a file for a moment.
bool Move(const fs::path& from, const fs::path& to, int tries) {
  for (int i = 0;; i++) {
    std::error_code e;
    fs::rename(from, to, e);
    if (!e) return true;
    if (i + 1 >= tries) return false;
    ::Sleep(250);
  }
}

}  // namespace

bool Replace(const std::wstring& from, const std::wstring& to, int tries) {
  const fs::path source(from), target(to), old = target / L".old-version";
  std::error_code e;
  std::vector<fs::path> names;
  for (fs::directory_iterator it(source, e), end; !e && it != end; it.increment(e)) names.push_back(it->path().filename());
  if (e || names.empty()) return false;
  fs::remove_all(old, e);
  if (!fs::create_directories(old, e)) return false;

  std::vector<fs::path> touched;
  bool ok = true;
  for (const auto& name : names) {
    if (fs::exists(target / name, e) && !Move(target / name, old / name, tries)) {
      ok = false;
      break;
    }
    touched.push_back(name);
    fs::copy(source / name, target / name, fs::copy_options::recursive, e);
    if (e) {
      ok = false;
      break;
    }
  }
  if (!ok) {
    for (const auto& name : touched) {
      fs::remove_all(target / name, e);
      if (fs::exists(old / name, e)) Move(old / name, target / name, tries);
    }
    // Only when emptied: what could not be put back must not be lost.
    fs::remove(old, e);
    return false;
  }
  fs::remove_all(old, e);
  return true;
}

int Finish(DWORD process, const std::wstring& to) {
  if (HANDLE h = ::OpenProcess(SYNCHRONIZE, FALSE, process)) {
    const DWORD waited = ::WaitForSingleObject(h, 60000);
    ::CloseHandle(h);
    if (waited != WAIT_OBJECT_0) return EXIT_FAILURE;
  }
  std::wstring self(32768, L'\0');
  self.resize(::GetModuleFileNameW(nullptr, self.data(), static_cast<DWORD>(self.size())));
  const bool ok = Replace(fs::path(self).parent_path().wstring(), to);
  if (!ok) {
    ::MessageBoxW(nullptr, L"The update could not be put in place. Your present version still works.", L"Chitragupta", MB_ICONWARNING | MB_OK);
  }
  const std::wstring exe = (fs::path(to) / L"chitragupta.exe").wstring();
  std::wstring command = L"\"" + exe + L"\"";
  STARTUPINFOW start{};
  start.cb = sizeof(start);
  PROCESS_INFORMATION info{};
  if (!::CreateProcessW(exe.c_str(), command.data(), nullptr, nullptr, FALSE, 0, nullptr, to.c_str(), &start, &info)) return EXIT_FAILURE;
  ::AllowSetForegroundWindow(info.dwProcessId);
  ::CloseHandle(info.hThread);
  ::CloseHandle(info.hProcess);
  return ok ? EXIT_SUCCESS : EXIT_FAILURE;
}

}  // namespace update
