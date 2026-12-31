#ifndef RUNNER_CLIPBOARD_H_
#define RUNNER_CLIPBOARD_H_

#include <windows.h>

#include <string>
#include <vector>

// Pictures and files on the clipboard, which Flutter itself does not read.
// No Flutter here, so that it can be tested alone.
namespace clipboard {

// True when there are files, or a picture that did not come with plain text:
// a copied table brings a picture of itself, but its text is what is meant.
bool HasMedia();

// The copied files, or the copied picture saved as a PNG in |dir|, which must
// exist. Empty when there is neither.
std::vector<std::wstring> Read(HWND owner, const std::wstring& dir);

// Puts the picture at |path| on the clipboard, upright. One that Windows
// cannot decode goes as a file.
bool WritePhoto(HWND owner, const std::wstring& path);

}  // namespace clipboard

#endif  // RUNNER_CLIPBOARD_H_
