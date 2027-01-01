#ifndef RUNNER_UPDATE_H_
#define RUNNER_UPDATE_H_

#include <windows.h>

#include <string>

// Puts a downloaded version in place of this one. The new version's own
// chitragupta.exe does it, run from where it was unpacked, once the old one
// has closed: Windows does not let a program replace its own files.
namespace update {

// Copies everything in |from| over what has the same name in |to|, and leaves
// the rest of |to| alone. If any of it fails, |to| is put back as it was.
bool Replace(const std::wstring& from, const std::wstring& to, int tries = 40);

// chitragupta.exe --replace <process to wait for> <folder>
int Finish(DWORD process, const std::wstring& to);

}  // namespace update

#endif  // RUNNER_UPDATE_H_
