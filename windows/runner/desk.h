#ifndef RUNNER_DESK_H_
#define RUNNER_DESK_H_

#include <windows.h>

#include <functional>

// The app's place on the desktop: its icon near the clock, Ctrl+Alt+N from any
// program, and the small window that opens. No Flutter in here.
class Desk {
 public:
  // The name main.cpp calls a running app by.
  static UINT ShowMessage();

  // |quick| asks the app to draw the small window; |write| to start a note in
  // its own window, which is already in front; |close_quick| to end the small one.
  Desk(HWND window, std::function<void()> quick, std::function<void()> write, std::function<void()> close_quick);
  ~Desk();

  // False when another program has the shortcut. The icon is there all the same.
  bool Stay(bool on);

  void Show();
  void QuickReady();
  void QuickDone();

  // True when the message has been dealt with.
  bool Handle(UINT message, WPARAM wparam, LPARAM lparam);

 private:
  void Quick();
  void Icon(bool on);
  void Menu();
  void Cloak(bool on);
  void SayWhere();

  HWND window_;
  std::function<void()> on_quick_, on_write_, on_close_quick_;
  UINT taskbar_created_;
  bool stay_ = false;
  bool quick_ = false;
  bool was_visible_ = false;
  bool was_small_ = false;  // minimised
  bool was_large_ = false;  // maximised
  WINDOWPLACEMENT placement_{};
  HWND before_ = nullptr;  // the program in use when the shortcut was pressed
};

#endif  // RUNNER_DESK_H_
