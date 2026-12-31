#include "clipboard.h"

#include <objidl.h>
#include <shellapi.h>
#include <shlobj.h>

#include <algorithm>
#include <cstdint>
#include <cstring>
#include <memory>

namespace Gdiplus {
using std::max;
using std::min;
}  // namespace Gdiplus
#include <gdiplus.h>

namespace {

// Browsers, Office and Snipping Tool all offer this. It is not one of the
// system's own formats, but the only common one that keeps transparency.
UINT PngFormat() {
  static const UINT format = RegisterClipboardFormatW(L"PNG");
  return format;
}

class Opened {
 public:
  explicit Opened(HWND owner) {
    // Another program may be holding it for a moment.
    for (int i = 0; i < 10 && !ok_; ++i) {
      if (i > 0) Sleep(20);
      ok_ = OpenClipboard(owner) != 0;
    }
  }
  ~Opened() {
    if (ok_) CloseClipboard();
  }
  Opened(const Opened&) = delete;
  Opened& operator=(const Opened&) = delete;
  bool ok() const { return ok_; }

 private:
  bool ok_ = false;
};

class Gdi {
 public:
  Gdi() {
    Gdiplus::GdiplusStartupInput input;
    ok_ = Gdiplus::GdiplusStartup(&token_, &input, nullptr) == Gdiplus::Ok;
  }
  ~Gdi() {
    if (ok_) Gdiplus::GdiplusShutdown(token_);
  }
  Gdi(const Gdi&) = delete;
  Gdi& operator=(const Gdi&) = delete;

 private:
  ULONG_PTR token_ = 0;
  bool ok_ = false;
};

// {557CF406-1A04-11D3-9A73-0000F81EF32E}
constexpr CLSID kPngEncoder = {0x557cf406, 0x1a04, 0x11d3, {0x9a, 0x73, 0x00, 0x00, 0xf8, 0x1e, 0xf3, 0x2e}};

std::vector<uint8_t> Bytes(UINT format) {
  HANDLE h = GetClipboardData(format);
  if (!h) return {};
  const auto* p = static_cast<const uint8_t*>(GlobalLock(h));
  if (!p) return {};
  std::vector<uint8_t> out(p, p + GlobalSize(h));
  GlobalUnlock(h);
  return out;
}

HGLOBAL Global(const void* data, size_t size) {
  HGLOBAL h = GlobalAlloc(GMEM_MOVEABLE, size);
  if (!h) return nullptr;
  if (void* p = GlobalLock(h)) {
    std::memcpy(p, data, size);
    GlobalUnlock(h);
    return h;
  }
  GlobalFree(h);
  return nullptr;
}

// Hands |h| to the clipboard, which then owns it.
bool Put(UINT format, HGLOBAL h) {
  if (!h) return false;
  if (SetClipboardData(format, h)) return true;
  GlobalFree(h);
  return false;
}

bool Save(const std::wstring& path, const std::vector<uint8_t>& bytes) {
  HANDLE f = CreateFileW(path.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (f == INVALID_HANDLE_VALUE) return false;
  DWORD wrote = 0;
  const bool ok = WriteFile(f, bytes.data(), static_cast<DWORD>(bytes.size()), &wrote, nullptr) && wrote == bytes.size();
  CloseHandle(f);
  if (!ok) DeleteFileW(path.c_str());
  return ok;
}

// What the clipboard holds is a .bmp file without the 14 bytes at its front.
std::vector<uint8_t> BmpFile(const std::vector<uint8_t>& dib) {
  BITMAPINFOHEADER h;
  if (dib.size() < sizeof(h)) return {};
  std::memcpy(&h, dib.data(), sizeof(h));
  if (h.biSize < sizeof(h) || h.biSize > dib.size()) return {};
  size_t colours = 0;
  if (h.biBitCount <= 8) {
    colours = (h.biClrUsed ? h.biClrUsed : size_t{1} << h.biBitCount) * sizeof(RGBQUAD);
  } else {
    colours = size_t{h.biClrUsed} * sizeof(RGBQUAD);
    // Longer headers have the masks inside them.
    if (h.biCompression == BI_BITFIELDS && h.biSize == sizeof(h)) colours += 3 * sizeof(DWORD);
  }
  const size_t start = h.biSize + colours;
  if (start >= dib.size()) return {};
  BITMAPFILEHEADER f = {};
  f.bfType = 0x4d42;  // "BM"
  f.bfSize = static_cast<DWORD>(sizeof(f) + dib.size());
  f.bfOffBits = static_cast<DWORD>(sizeof(f) + start);
  std::vector<uint8_t> out(sizeof(f) + dib.size());
  std::memcpy(out.data(), &f, sizeof(f));
  std::memcpy(out.data() + sizeof(f), dib.data(), dib.size());
  return out;
}

bool SaveAsPng(const std::vector<uint8_t>& image, const std::wstring& path) {
  Gdi gdi;
  IStream* s = nullptr;
  HGLOBAL h = Global(image.data(), image.size());
  if (!h) return false;
  if (CreateStreamOnHGlobal(h, TRUE, &s) != S_OK) {
    GlobalFree(h);
    return false;
  }
  bool ok = false;
  {
    std::unique_ptr<Gdiplus::Bitmap> b(Gdiplus::Bitmap::FromStream(s));
    ok = b && b->GetLastStatus() == Gdiplus::Ok && b->Save(path.c_str(), &kPngEncoder, nullptr) == Gdiplus::Ok;
  }
  s->Release();
  return ok;
}

// Cameras store the picture as the sensor lay, and note which way is up.
void Upright(Gdiplus::Bitmap* b) {
  const UINT size = b->GetPropertyItemSize(PropertyTagOrientation);
  if (size == 0) return;
  std::vector<uint8_t> buffer(size);
  auto* item = reinterpret_cast<Gdiplus::PropertyItem*>(buffer.data());
  if (b->GetPropertyItem(PropertyTagOrientation, size, item) != Gdiplus::Ok || item->type != PropertyTagTypeShort || item->length < 2) return;
  Gdiplus::RotateFlipType turn = Gdiplus::RotateNoneFlipNone;
  switch (*static_cast<const uint16_t*>(item->value)) {
    case 2: turn = Gdiplus::RotateNoneFlipX; break;
    case 3: turn = Gdiplus::Rotate180FlipNone; break;
    case 4: turn = Gdiplus::Rotate180FlipX; break;
    case 5: turn = Gdiplus::Rotate90FlipX; break;
    case 6: turn = Gdiplus::Rotate90FlipNone; break;
    case 7: turn = Gdiplus::Rotate270FlipX; break;
    case 8: turn = Gdiplus::Rotate270FlipNone; break;
    default: return;
  }
  b->RotateFlip(turn);
  b->RemovePropertyItem(PropertyTagOrientation);
}

HGLOBAL PngOf(Gdiplus::Bitmap* b) {
  IStream* s = nullptr;
  if (CreateStreamOnHGlobal(nullptr, FALSE, &s) != S_OK) return nullptr;
  HGLOBAL h = nullptr, out = nullptr;
  STATSTG stat = {};
  if (b->Save(s, &kPngEncoder, nullptr) == Gdiplus::Ok && GetHGlobalFromStream(s, &h) == S_OK && s->Stat(&stat, STATFLAG_NONAME) == S_OK) {
    // Copied, as the stream's own memory is longer than what was written.
    if (const void* p = GlobalLock(h)) {
      out = Global(p, static_cast<size_t>(stat.cbSize.QuadPart));
      GlobalUnlock(h);
    }
  }
  s->Release();
  if (h) GlobalFree(h);
  return out;
}

// 24 bits, on white: programs that read this format ignore transparency.
HGLOBAL DibOf(Gdiplus::Bitmap* b) {
  const int w = static_cast<int>(b->GetWidth()), h = static_cast<int>(b->GetHeight());
  Gdiplus::Bitmap flat(w, h, PixelFormat24bppRGB);
  {
    Gdiplus::Graphics g(&flat);
    g.Clear(Gdiplus::Color(255, 255, 255, 255));
    if (g.DrawImage(b, Gdiplus::Rect(0, 0, w, h), 0, 0, w, h, Gdiplus::UnitPixel) != Gdiplus::Ok) return nullptr;
  }
  Gdiplus::BitmapData bits;
  Gdiplus::Rect all(0, 0, w, h);
  if (flat.LockBits(&all, Gdiplus::ImageLockModeRead, PixelFormat24bppRGB, &bits) != Gdiplus::Ok) return nullptr;
  const size_t row = (size_t(w) * 3 + 3) & ~size_t{3};
  BITMAPINFOHEADER head = {};
  head.biSize = sizeof(head);
  head.biWidth = w;
  head.biHeight = h;  // bottom row first
  head.biPlanes = 1;
  head.biBitCount = 24;
  head.biCompression = BI_RGB;
  head.biSizeImage = static_cast<DWORD>(row * h);
  HGLOBAL out = GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT, sizeof(head) + row * h);
  if (out) {
    if (auto* p = static_cast<uint8_t*>(GlobalLock(out))) {
      std::memcpy(p, &head, sizeof(head));
      for (int y = 0; y < h; ++y) {
        std::memcpy(p + sizeof(head) + row * (h - 1 - y), static_cast<const uint8_t*>(bits.Scan0) + static_cast<ptrdiff_t>(bits.Stride) * y, size_t(w) * 3);
      }
      GlobalUnlock(out);
    }
  }
  flat.UnlockBits(&bits);
  return out;
}

HGLOBAL FileList(const std::wstring& path) {
  std::vector<uint8_t> data(sizeof(DROPFILES) + (path.size() + 2) * sizeof(wchar_t));
  DROPFILES head = {};
  head.pFiles = sizeof(head);
  head.fWide = TRUE;
  std::memcpy(data.data(), &head, sizeof(head));
  std::memcpy(data.data() + sizeof(head), path.data(), path.size() * sizeof(wchar_t));
  return Global(data.data(), data.size());
}

std::wstring NameIn(const std::wstring& dir) {
  SYSTEMTIME t;
  GetLocalTime(&t);
  wchar_t name[64];
  swprintf_s(name, 64, L"\\Pasted %04d-%02d-%02d %02d%02d%02d%03d.png", t.wYear, t.wMonth, t.wDay, t.wHour, t.wMinute, t.wSecond, t.wMilliseconds);
  return dir + name;
}

}  // namespace

namespace clipboard {

bool HasMedia() {
  if (IsClipboardFormatAvailable(CF_HDROP)) return true;
  return !IsClipboardFormatAvailable(CF_UNICODETEXT) && (IsClipboardFormatAvailable(PngFormat()) || IsClipboardFormatAvailable(CF_DIB));
}

std::vector<std::wstring> Read(HWND owner, const std::wstring& dir) {
  std::vector<std::wstring> out;
  std::vector<uint8_t> png, dib;
  {
    Opened c(owner);
    if (!c.ok()) return out;
    if (auto drop = static_cast<HDROP>(GetClipboardData(CF_HDROP))) {
      const UINT count = DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
      for (UINT i = 0; i < count; ++i) {
        std::wstring path(DragQueryFileW(drop, i, nullptr, 0), L'\0');
        DragQueryFileW(drop, i, path.data(), static_cast<UINT>(path.size() + 1));
        const DWORD kind = GetFileAttributesW(path.c_str());
        if (kind != INVALID_FILE_ATTRIBUTES && !(kind & FILE_ATTRIBUTE_DIRECTORY)) out.push_back(path);
      }
      return out;
    }
    png = Bytes(PngFormat());
    // Not CF_DIBV5: when Windows has to make it from CF_DIB, it can come out damaged.
    if (png.empty()) dib = Bytes(CF_DIB);
  }
  // Slow work only after the clipboard is let go.
  const std::wstring path = NameIn(dir);
  if (!png.empty() ? Save(path, png) : SaveAsPng(BmpFile(dib), path)) out.push_back(path);
  return out;
}

bool WritePhoto(HWND owner, const std::wstring& path) {
  HGLOBAL png = nullptr, dib = nullptr;
  Gdi gdi;
  {
    std::unique_ptr<Gdiplus::Bitmap> b(Gdiplus::Bitmap::FromFile(path.c_str()));
    if (b && b->GetLastStatus() == Gdiplus::Ok) {
      Upright(b.get());
      png = PngOf(b.get());
      dib = DibOf(b.get());
    }
  }
  Opened c(owner);
  if (!c.ok() || !EmptyClipboard()) {
    if (png) GlobalFree(png);
    if (dib) GlobalFree(dib);
    return false;
  }
  if (!png && !dib) return Put(CF_HDROP, FileList(path));
  const bool a = Put(PngFormat(), png), b = Put(CF_DIB, dib);
  return a || b;
}

}  // namespace clipboard
