#include "desk.h"

#include <dwmapi.h>
#include <shellapi.h>

#include "resource.h"

namespace {

constexpr UINT kTray = WM_APP + 1;
constexpr UINT_PTR kTimer = 0x4348;
constexpr int kHotkey = 1;
constexpr UINT kOpen = 1, kNote = 2, kQuit = 3;
constexpr DWORD kCloak = 13;  // DWMWA_CLOAK
constexpr int kWidth = 620, kHeight = 300;

NOTIFYICONDATAW IconData(HWND window) {
  NOTIFYICONDATAW d{};
  d.cbSize = sizeof(d);
  d.hWnd = window;
  d.uID = 1;
  return d;
}

}  // namespace

UINT Desk::ShowMessage() {
  static const UINT id = ::RegisterWindowMessageW(L"ChitraguptaShow");
  return id;
}

Desk::Desk(HWND window, std::function<void()> quick, std::function<void()> write, std::function<void()> close_quick)
    : window_(window),
      on_quick_(std::move(quick)),
      on_write_(std::move(write)),
      on_close_quick_(std::move(close_quick)),
      taskbar_created_(::RegisterWindowMessageW(L"TaskbarCreated")) {}

Desk::~Desk() { Stay(false); }

bool Desk::Stay(bool on) {
  if (stay_) ::UnregisterHotKey(window_, kHotkey);
  if (on != stay_) Icon(on);
  stay_ = on;
  return !on || ::RegisterHotKey(window_, kHotkey, MOD_CONTROL | MOD_ALT | MOD_NOREPEAT, 'N');
}

void Desk::Icon(bool on) {
  auto d = IconData(window_);
  if (on) {
    d.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
    d.uCallbackMessage = kTray;
    d.hIcon = static_cast<HICON>(::LoadImageW(::GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON, ::GetSystemMetrics(SM_CXSMICON),
                                              ::GetSystemMetrics(SM_CYSMICON), LR_SHARED));
    ::lstrcpynW(d.szTip, L"Chitragupta", ARRAYSIZE(d.szTip));
  }
  ::Shell_NotifyIconW(on ? NIM_ADD : NIM_DELETE, &d);
}

// Once ever: the first time closing the window does not end the app.
void Desk::SayWhere() {
  DWORD said = 0, size = sizeof(said);
  constexpr wchar_t kKey[] = L"Software\\Chitragupta", kSaid[] = L"SaidWhere";
  ::RegGetValueW(HKEY_CURRENT_USER, kKey, kSaid, RRF_RT_REG_DWORD, nullptr, &said, &size);
  if (said) return;
  said = 1;
  ::RegSetKeyValueW(HKEY_CURRENT_USER, kKey, kSaid, REG_DWORD, &said, sizeof(said));
  auto d = IconData(window_);
  d.uFlags = NIF_INFO;
  d.dwInfoFlags = NIIF_NONE;
  ::lstrcpynW(d.szInfoTitle, L"Chitragupta is still here", ARRAYSIZE(d.szInfoTitle));
  ::lstrcpynW(d.szInfo, L"Press Ctrl+Alt+N in any program to write a note. To end the app, right-click its icon near the clock.", ARRAYSIZE(d.szInfo));
  ::Shell_NotifyIconW(NIM_MODIFY, &d);
}

void Desk::Cloak(bool on) {
  BOOL v = on;
  ::DwmSetWindowAttribute(window_, kCloak, &v, sizeof(v));
}

void Desk::Show() {
  if (!quick_) {
    ::ShowWindow(window_, ::IsIconic(window_) ? SW_RESTORE : was_large_ && !::IsWindowVisible(window_) ? SW_SHOWMAXIMIZED : SW_SHOW);
    was_large_ = false;
  }
  ::SetForegroundWindow(window_);
}

void Desk::Quick() {
  if (quick_) {
    ::SetForegroundWindow(window_);
    return;
  }
  before_ = ::GetForegroundWindow();
  if (before_ == window_ && ::IsWindowVisible(window_) && !::IsIconic(window_)) {
    on_write_();
    return;
  }
  quick_ = true;
  placement_.length = sizeof(placement_);
  ::GetWindowPlacement(window_, &placement_);
  was_visible_ = ::IsWindowVisible(window_);
  was_small_ = ::IsIconic(window_);
  was_large_ = was_large_ || ::IsZoomed(window_) || (was_small_ && (placement_.flags & WPF_RESTORETOMAXIMIZED));

  // Out of sight until the app has drawn the small page in it.
  Cloak(true);
  ::ShowWindow(window_, SW_SHOWNORMAL);
  MONITORINFO m{};
  m.cbSize = sizeof(m);
  ::GetMonitorInfoW(::MonitorFromWindow(before_ ? before_ : window_, MONITOR_DEFAULTTOPRIMARY), &m);
  const RECT& a = m.rcWork;
  // Twice: moving to a screen of another scale changes the size to use.
  for (int i = 0; i < 2; i++) {
    const int dpi = static_cast<int>(::GetDpiForWindow(window_)), w = ::MulDiv(kWidth, dpi, 96), h = ::MulDiv(kHeight, dpi, 96);
    ::SetWindowPos(window_, HWND_TOPMOST, a.left + (a.right - a.left - w) / 2, a.top + (a.bottom - a.top - h) / 3, w, h, SWP_SHOWWINDOW);
  }
  ::SetForegroundWindow(window_);
  ::SetTimer(window_, kTimer, 1500, nullptr);  // seen in any case
  on_quick_();
}

void Desk::QuickReady() {
  if (!quick_) return;
  ::KillTimer(window_, kTimer);
  Cloak(false);
  ::SetForegroundWindow(window_);
}

void Desk::QuickDone() {
  if (!quick_) return;
  ::KillTimer(window_, kTimer);
  const bool in_front = ::GetForegroundWindow() == window_;
  Cloak(true);
  const bool keep = was_visible_ && !was_small_;
  placement_.showCmd = keep ? (was_large_ ? SW_SHOWMAXIMIZED : SW_SHOWNOACTIVATE) : was_visible_ ? SW_SHOWMINNOACTIVE : SW_HIDE;
  if (was_small_ && was_large_) placement_.flags |= WPF_RESTORETOMAXIMIZED;
  ::SetWindowPos(window_, HWND_NOTOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
  ::SetWindowPlacement(window_, &placement_);
  if (was_visible_) was_large_ = false;  // otherwise kept for when it is next shown
  quick_ = false;
  if (before_ && ::IsWindow(before_) && before_ != window_) {
    if (keep) ::SetWindowPos(window_, before_, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    if (in_front) ::SetForegroundWindow(before_);
  }
  Cloak(false);
}

void Desk::Menu() {
  HMENU menu = ::CreatePopupMenu();
  ::AppendMenuW(menu, MF_STRING, kOpen, L"Open");
  ::AppendMenuW(menu, MF_STRING, kNote, L"Quick note\tCtrl+Alt+N");
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING, kQuit, L"Quit");
  ::SetMenuDefaultItem(menu, kOpen, FALSE);
  POINT p;
  ::GetCursorPos(&p);
  ::SetForegroundWindow(window_);  // or the menu would not close by itself
  const UINT chosen = ::TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, p.x, p.y, 0, window_, nullptr);
  ::DestroyMenu(menu);
  if (chosen == kOpen) Show();
  if (chosen == kNote) Quick();
  if (chosen == kQuit) {
    Stay(false);
    if (quick_) on_close_quick_();
    ::PostMessageW(window_, WM_CLOSE, 0, 0);
  }
}

bool Desk::Handle(UINT message, WPARAM wparam, LPARAM lparam) {
  if (message == ShowMessage()) {
    Show();
    return true;
  }
  if (message == taskbar_created_) {
    if (stay_) Icon(true);
    return true;
  }
  switch (message) {
    case WM_CLOSE:
      if (quick_ && stay_) {
        on_close_quick_();
        return true;
      }
      if (!stay_) return false;
      ::ShowWindow(window_, SW_HIDE);
      SayWhere();
      return true;
    case WM_HOTKEY:
      if (wparam != kHotkey) return false;
      Quick();
      return true;
    case WM_TIMER:
      if (wparam != kTimer) return false;
      QuickReady();
      return true;
    case kTray:
      if (LOWORD(lparam) == WM_LBUTTONUP) Show();
      if (LOWORD(lparam) == WM_RBUTTONUP) Menu();
      return true;
  }
  return false;
}
