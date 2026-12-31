#include "flutter_window.h"

#include <flutter/standard_method_codec.h>
#include <shellapi.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "utils.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             const std::vector<std::wstring>& files)
    : project_(project) {
  Receive(files);
}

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

  files_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "reproductor/archivos",
      &flutter::StandardMethodCodec::GetInstance());
  files_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() != "pendientes") {
      return result->NotImplemented();
    }
    asked_ = true;
    result->Success(flutter::EncodableValue(std::move(waiting_)));
    waiting_.clear();
  });
  DragAcceptFiles(GetHandle(), TRUE);

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::Receive(const std::vector<std::wstring>& files) {
  flutter::EncodableList paths;
  for (const std::wstring& file : files) {
    paths.push_back(flutter::EncodableValue(Utf8FromUtf16(file.c_str())));
  }
  if (!asked_) {
    waiting_.insert(waiting_.end(), paths.begin(), paths.end());
  } else if (files_ && !paths.empty()) {
    files_->InvokeMethod("recibidos",
                         std::make_unique<flutter::EncodableValue>(paths));
  }
}

void FlutterWindow::OnDestroy() {
  files_ = nullptr;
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
    case WM_DROPFILES: {
      HDROP drop = reinterpret_cast<HDROP>(wparam);
      std::vector<std::wstring> files;
      const UINT count = DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
      for (UINT i = 0; i < count; i++) {
        std::wstring path(DragQueryFileW(drop, i, nullptr, 0) + 1, L'\0');
        DragQueryFileW(drop, i, path.data(), static_cast<UINT>(path.size()));
        files.push_back(std::move(path));
      }
      DragFinish(drop);
      Receive(files);
      return 0;
    }
    case WM_COPYDATA: {
      const auto data = reinterpret_cast<const COPYDATASTRUCT*>(lparam);
      if (data->dwData != kOpenFile) break;
      Receive({std::wstring(static_cast<const wchar_t*>(data->lpData),
                            data->cbData / sizeof(wchar_t))});
      return TRUE;
    }
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
