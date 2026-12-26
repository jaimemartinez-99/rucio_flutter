#include "flutter_window.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"

void RegisterUpdateChannel(flutter::BinaryMessenger* messenger);

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::SetFullscreen(bool enabled) {
  if (enabled == (windowed_style_ != 0)) return true;
  const HWND window = GetHandle();
  if (enabled) {
    MONITORINFO monitor = {};
    monitor.cbSize = sizeof(monitor);
    placement_.length = sizeof(placement_);
    if (!GetWindowPlacement(window, &placement_) ||
        !GetMonitorInfo(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST),
                        &monitor)) {
      return false;
    }
    const LONG_PTR style = GetWindowLongPtr(window, GWL_STYLE);
    if (!style || !SetWindowLongPtr(window, GWL_STYLE,
                                    style & ~WS_OVERLAPPEDWINDOW)) {
      return false;
    }
    windowed_style_ = style;
    const RECT& rect = monitor.rcMonitor;
    if (SetWindowPos(window, HWND_TOP, rect.left, rect.top,
                     rect.right - rect.left, rect.bottom - rect.top,
                     SWP_NOOWNERZORDER | SWP_FRAMECHANGED)) {
      return true;
    }
    SetFullscreen(false);
    return false;
  }
  if (!SetWindowLongPtr(window, GWL_STYLE, windowed_style_) ||
      !SetWindowPlacement(window, &placement_) ||
      !SetWindowPos(window, nullptr, 0, 0, 0, 0,
                    SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
                        SWP_NOOWNERZORDER | SWP_FRAMECHANGED)) {
    return false;
  }
  windowed_style_ = 0;
  return true;
}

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
  RegisterUpdateChannel(flutter_controller_->engine()->messenger());
  using Value = flutter::EncodableValue;
  flutter::MethodChannel<Value> channel(
      flutter_controller_->engine()->messenger(), "com.rucio/window",
      &flutter::StandardMethodCodec::GetInstance());
  channel.SetMethodCallHandler(
      [this](const flutter::MethodCall<Value>& call,
             std::unique_ptr<flutter::MethodResult<Value>> result) {
        if (call.method_name() != "setFullscreen") {
          result->NotImplemented();
          return;
        }
        const auto* enabled = std::get_if<bool>(call.arguments());
        if (enabled && SetFullscreen(*enabled)) {
          result->Success();
        } else {
          result->Error("fullscreen", "No se pudo cambiar la ventana.");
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
