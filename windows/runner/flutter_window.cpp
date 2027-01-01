#include "flutter_window.h"

#include <flutter/standard_method_codec.h>

#include <optional>
#include <string>

#include "clipboard.h"
#include "flutter/generated_plugin_registrant.h"

namespace {

std::wstring Wide(const std::string& s) {
  if (s.empty()) return {};
  std::wstring out(MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), out.data(), static_cast<int>(out.size()));
  return out;
}

std::string Narrow(const std::wstring& s) {
  if (s.empty()) return {};
  std::string out(WideCharToMultiByte(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0, nullptr, nullptr), '\0');
  WideCharToMultiByte(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), out.data(), static_cast<int>(out.size()), nullptr, nullptr);
  return out;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  // The Dart side is lib/services/native.dart.
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "chitragupta/native", &flutter::StandardMethodCodec::GetInstance());
  auto tell = [this](const char* what) { return [this, what] { if (channel_) channel_->InvokeMethod(what, nullptr); }; };
  desk_ = std::make_unique<Desk>(GetHandle(), tell("quick"), tell("write"), tell("closeQuick"));
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    const auto* text = std::get_if<std::string>(call.arguments());
    const auto* on = std::get_if<bool>(call.arguments());
    if (call.method_name() == "hasPasted") {
      result->Success(flutter::EncodableValue(clipboard::HasMedia()));
    } else if (call.method_name() == "pasted" && text) {
      flutter::EncodableList out;
      for (const auto& path : clipboard::Read(GetHandle(), Wide(*text))) out.emplace_back(Narrow(path));
      result->Success(flutter::EncodableValue(out));
    } else if (call.method_name() == "copyPhoto" && text) {
      result->Success(flutter::EncodableValue(clipboard::WritePhoto(GetHandle(), Wide(*text))));
    } else if (call.method_name() == "version") {
      result->Success(flutter::EncodableValue(std::string(FLUTTER_VERSION)));
    } else if (call.method_name() == "stay" && on) {
      result->Success(flutter::EncodableValue(desk_->Stay(*on)));
    } else if (call.method_name() == "show") {
      desk_->Show();
      result->Success();
    } else if (call.method_name() == "quickReady") {
      desk_->QuickReady();
      result->Success();
    } else if (call.method_name() == "quickDone") {
      desk_->QuickDone();
      result->Success();
    } else {
      result->NotImplemented();
    }
  });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  desk_ = nullptr;
  channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // First: closing the window may only put it near the clock.
  if (desk_ && desk_->Handle(message, wparam, lparam)) return 0;

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
