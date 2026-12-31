#include "../runner/clipboard.h"

#include <objidl.h>
#include <shlobj.h>

#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <string>
#include <vector>

namespace Gdiplus {
using std::max;
using std::min;
}  // namespace Gdiplus
#include <gdiplus.h>

namespace fs = std::filesystem;
using Bytes = std::vector<uint8_t>;

namespace {

int failed = 0;
HWND window = nullptr;
fs::path dir;

void Check(bool ok, const char* what) {
  std::printf("%s %s\n", ok ? "ok  " : "FAIL", what);
  std::fflush(stdout);
  if (!ok) ++failed;
}

// Puts |items| on the clipboard in place of what was there.
void Copy(const std::vector<std::pair<UINT, Bytes>>& items) {
  for (int i = 0; i < 50 && !OpenClipboard(window); ++i) Sleep(20);
  EmptyClipboard();
  for (const auto& [format, bytes] : items) {
    HGLOBAL h = GlobalAlloc(GMEM_MOVEABLE, bytes.size());
    std::memcpy(GlobalLock(h), bytes.data(), bytes.size());
    GlobalUnlock(h);
    SetClipboardData(format, h);
  }
  CloseClipboard();
}

Bytes Held(UINT format) {
  for (int i = 0; i < 50 && !OpenClipboard(window); ++i) Sleep(20);
  Bytes out;
  if (HANDLE h = GetClipboardData(format)) {
    const auto* p = static_cast<const uint8_t*>(GlobalLock(h));
    out.assign(p, p + GlobalSize(h));
    GlobalUnlock(h);
  }
  CloseClipboard();
  return out;
}

std::vector<std::wstring> Read() {
  Sleep(5);  // names go by the millisecond
  return clipboard::Read(window, dir.wstring());
}

struct Picture {
  UINT w = 0, h = 0;
  bool png = false;
  Gdiplus::ARGB corner = 0, last = 0;
};

// The one picture just read, or an empty one.
Picture Only(const std::vector<std::wstring>& paths) {
  Picture p;
  if (paths.size() != 1) return p;
  Gdiplus::Bitmap b(paths[0].c_str());
  if (b.GetLastStatus() != Gdiplus::Ok) return p;
  GUID kind;
  b.GetRawFormat(&kind);
  p.png = kind == Gdiplus::ImageFormatPNG;
  p.w = b.GetWidth();
  p.h = b.GetHeight();
  Gdiplus::Color c;
  b.GetPixel(0, 0, &c);
  p.corner = c.GetValue();
  b.GetPixel(static_cast<INT>(p.w) - 1, static_cast<INT>(p.h) - 1, &c);
  p.last = c.GetValue();
  return p;
}

bool Near(Gdiplus::ARGB a, Gdiplus::ARGB b) {
  for (int s = 0; s < 32; s += 8) {
    if (std::abs(static_cast<int>((a >> s) & 255) - static_cast<int>((b >> s) & 255)) > 12) return false;
  }
  return true;
}

Bytes Bitmap(LONG w, LONG h, WORD bits, DWORD compression, const std::vector<DWORD>& masks, const Bytes& pixels) {
  BITMAPINFOHEADER head = {};
  head.biSize = sizeof(head);
  head.biWidth = w;
  head.biHeight = h;
  head.biPlanes = 1;
  head.biBitCount = bits;
  head.biCompression = compression;
  Bytes out(sizeof(head) + masks.size() * 4 + pixels.size());
  std::memcpy(out.data(), &head, sizeof(head));
  if (!masks.empty()) std::memcpy(out.data() + sizeof(head), masks.data(), masks.size() * 4);
  std::memcpy(out.data() + sizeof(head) + masks.size() * 4, pixels.data(), pixels.size());
  return out;
}

Bytes Files(const std::vector<std::wstring>& paths) {
  std::wstring list;
  for (const auto& p : paths) list += p + L'\0';
  list += L'\0';
  DROPFILES head = {};
  head.pFiles = sizeof(head);
  head.fWide = TRUE;
  Bytes out(sizeof(head) + list.size() * sizeof(wchar_t));
  std::memcpy(out.data(), &head, sizeof(head));
  std::memcpy(out.data() + sizeof(head), list.data(), list.size() * sizeof(wchar_t));
  return out;
}

const CLSID kPng = {0x557cf406, 0x1a04, 0x11d3, {0x9a, 0x73, 0x00, 0x00, 0xf8, 0x1e, 0xf3, 0x2e}};
const CLSID kJpeg = {0x557cf401, 0x1a04, 0x11d3, {0x9a, 0x73, 0x00, 0x00, 0xf8, 0x1e, 0xf3, 0x2e}};
constexpr Gdiplus::ARGB kRed = 0xffff0000, kGreen = 0xff00ff00, kBlue = 0xff0000ff, kGlass = 0x80ff0000;

}  // namespace

int main() {
  ULONG_PTR token;
  Gdiplus::GdiplusStartupInput input;
  Gdiplus::GdiplusStartup(&token, &input, nullptr);
  window = CreateWindowW(L"STATIC", L"", 0, 0, 0, 1, 1, nullptr, nullptr, nullptr, nullptr);
  dir = fs::temp_directory_path() / (L"clipboard test " + std::to_wstring(GetTickCount64()));
  fs::create_directories(dir);
  const UINT png = RegisterClipboardFormatW(L"PNG");

  const fs::path glass = dir / L"glass.png", turned = dir / L"turned.jpg", words = dir / L"\u0a9a\u0abf\u0aa4\u0acd\u0ab0.txt";
  {
    Gdiplus::Bitmap b(8, 8, PixelFormat32bppARGB);
    for (int x = 0; x < 8; ++x) {
      for (int y = 0; y < 8; ++y) b.SetPixel(x, y, Gdiplus::Color(kGlass));
    }
    b.Save(glass.c_str(), &kPng, nullptr);
    // Stored lying down: its lower left is the upper left once turned.
    Gdiplus::Bitmap t(64, 48, PixelFormat24bppRGB);
    for (int x = 0; x < 64; ++x) {
      for (int y = 0; y < 48; ++y) t.SetPixel(x, y, Gdiplus::Color(x < 32 && y >= 24 ? kRed : kBlue));
    }
    uint16_t way = 6;
    Gdiplus::PropertyItem item = {PropertyTagOrientation, 2, PropertyTagTypeShort, &way};
    t.SetPropertyItem(&item);
    t.Save(turned.c_str(), &kJpeg, nullptr);
    FILE* f = nullptr;
    _wfopen_s(&f, words.c_str(), L"wb");
    if (f) {
      std::fputs("words", f);
      std::fclose(f);
    }
  }

  Copy({});
  Check(!clipboard::HasMedia() && Read().empty(), "nothing copied");

  Copy({{CF_UNICODETEXT, {'a', 0, 0, 0}}});
  Check(!clipboard::HasMedia(), "text is not media");

  // Rows run from the bottom up and are padded to four bytes.
  const Bytes three = Bitmap(3, 2, 24, BI_RGB, {}, {0, 255, 0, 0, 255, 0, 255, 0, 0, 0, 0, 0, 0, 0, 255, 0, 255, 0, 0, 255, 0, 0, 0, 0});
  Copy({{CF_DIB, three}});
  Picture p = Only(Read());
  Check(clipboard::HasMedia() && p.png && p.w == 3 && p.h == 2 && p.corner == kRed && p.last == kBlue, "a bitmap is saved as PNG");

  Copy({{CF_DIB, Bitmap(2, -1, 32, BI_BITFIELDS, {0xff0000, 0xff00, 0xff}, {0, 255, 0, 0, 255, 0, 0, 0})}});
  p = Only(Read());
  Check(p.w == 2 && p.h == 1 && (p.corner | 0xff000000) == kGreen && (p.last | 0xff000000) == kBlue, "a bitmap with colour masks");

  Copy({{CF_DIB, Bytes(20)}});
  Check(Read().empty(), "a damaged bitmap is left");

  Copy({{CF_DIB, three}, {CF_UNICODETEXT, {'a', 0, 0, 0}}});
  Check(!clipboard::HasMedia(), "cells copied from a sheet stay text");

  Copy({{CF_HDROP, Files({glass.wstring(), words.wstring(), dir.wstring(), (dir / L"gone.jpg").wstring()})}});
  const auto files = Read();
  Check(clipboard::HasMedia() && files.size() == 2 && files[0] == glass.wstring() && files[1] == words.wstring(), "copied files, without folders and missing ones");

  Check(clipboard::WritePhoto(window, glass.wstring()), "a photo is copied out");
  p = Only(Read());
  Check(p.w == 8 && Near(p.corner, kGlass), "and comes back with its transparency");

  Copy({{png, Held(png)}, {CF_DIB, three}});
  Check(Only(Read()).w == 8, "PNG is chosen over a bitmap");

  Check(clipboard::WritePhoto(window, turned.wstring()), "a camera photo is copied out");
  p = Only(Read());
  Check(p.w == 48 && p.h == 64 && Near(p.corner, kRed) && Near(p.last, kBlue), "the right way up");
  Copy({{CF_DIB, Held(CF_DIB)}});
  p = Only(Read());
  Check(p.w == 48 && p.h == 64 && Near(p.corner, kRed) && Near(p.last, kBlue), "for programs that read only bitmaps too");

  Check(clipboard::WritePhoto(window, words.wstring()), "what is not a picture is copied as a file");
  const auto same = Read();
  Check(same.size() == 1 && same[0] == words.wstring(), "and comes back as that file");

  Copy({});
  Gdiplus::GdiplusShutdown(token);
  std::error_code ignored;
  fs::remove_all(dir, ignored);
  std::printf("%d failed\n", failed);
  return failed == 0 ? 0 : 1;
}
