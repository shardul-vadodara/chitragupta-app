#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <shellapi.h>

#include "desk.h"
#include "flutter_window.h"
#include "update.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // A downloaded version putting itself in place of the last one.
  int count = 0;
  if (wchar_t** words = ::CommandLineToArgvW(::GetCommandLineW(), &count)) {
    if (count == 4 && std::wstring(words[1]) == L"--replace") {
      return update::Finish(::wcstoul(words[2], nullptr, 10), words[3]);
    }
    ::LocalFree(words);
  }

  // The app may be out of sight near the clock: show it, not a second one.
  ::CreateMutexW(nullptr, FALSE, L"Local\\app.chitragupta.chitragupta");
  if (::GetLastError() == ERROR_ALREADY_EXISTS) {
    if (HWND running = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"Chitragupta")) {
      DWORD process = 0;
      ::GetWindowThreadProcessId(running, &process);
      ::AllowSetForegroundWindow(process);
      ::PostMessageW(running, Desk::ShowMessage(), 0, 0);
    }
    return EXIT_SUCCESS;
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1180, 780);
  if (!window.Create(L"Chitragupta", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
