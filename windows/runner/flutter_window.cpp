#include "flutter_window.h"

#include <dwmapi.h>
#include <windows.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"

#pragma comment(lib, "dwmapi.lib")

namespace {
// DWM 属性号：19 用于 Win10 1903-1909，20 用于 Win10 2004+ 与 Win11。
// 两个都设一遍，旧系统忽略不认识的那个。
constexpr DWORD kImmersiveDarkModeLegacy = 19;
constexpr DWORD kImmersiveDarkMode = 20;
constexpr DWORD kBorderColor = 34;
constexpr DWORD kCaptionColor = 35;
constexpr DWORD kTextColor = 36;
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
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // 先把标题栏置成深色，避免启动瞬间闪一下白条（Dart 侧主题就绪后会再校正）。
  ApplyCaptionTheme(true, 0x14151A);

  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "aricove/window",
          &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "setCaptionTheme") {
          bool dark = true;
          uint32_t rgb = 0x14151A;
          const auto* args =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (args != nullptr) {
            const auto dark_it =
                args->find(flutter::EncodableValue("dark"));
            if (dark_it != args->end()) {
              if (const auto* value = std::get_if<bool>(&dark_it->second)) {
                dark = *value;
              }
            }
            const auto color_it =
                args->find(flutter::EncodableValue("color"));
            if (color_it != args->end()) {
              if (const auto* value =
                      std::get_if<int32_t>(&color_it->second)) {
                rgb = static_cast<uint32_t>(*value);
              }
            }
          }
          ApplyCaptionTheme(dark, rgb);
          result->Success();
          return;
        }
        result->NotImplemented();
      });

  return true;
}

void FlutterWindow::ApplyCaptionTheme(bool dark, uint32_t rgb) {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr) {
    return;
  }
  BOOL use_dark = dark ? TRUE : FALSE;
  ::DwmSetWindowAttribute(hwnd, kImmersiveDarkModeLegacy, &use_dark,
                          sizeof(use_dark));
  ::DwmSetWindowAttribute(hwnd, kImmersiveDarkMode, &use_dark,
                          sizeof(use_dark));
  COLORREF caption = RGB((rgb >> 16) & 0xFF, (rgb >> 8) & 0xFF, rgb & 0xFF);
  ::DwmSetWindowAttribute(hwnd, kCaptionColor, &caption, sizeof(caption));
  COLORREF border = caption;
  ::DwmSetWindowAttribute(hwnd, kBorderColor, &border, sizeof(border));
  COLORREF text = dark ? RGB(0xF1, 0xF2, 0xF6) : RGB(0x1A, 0x1B, 0x1F);
  ::DwmSetWindowAttribute(hwnd, kTextColor, &text, sizeof(text));
  // 让 DWM 立刻重画非客户区（否则要等下一次尺寸变化才看到效果）。
  ::SetWindowPos(hwnd, nullptr, 0, 0, 0, 0,
                 SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
                     SWP_NOACTIVATE);
}

void FlutterWindow::OnDestroy() {
  window_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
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
