#include <winsock2.h>
#include <ws2ipdef.h>
#include "local_profile.h"
#include "flutter_window.h"

#include <iphlpapi.h>
#include <shlobj.h>
#include <shellapi.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "flutter/standard_method_codec.h"
#include "utils.h"
#include "sync_storage.h"
#include "shell_reminder.h"

namespace {

constexpr UINT kSyncNetworkChanged = WM_APP + 74;

void CALLBACK OnSyncInterfaceChanged(void* context, PMIB_IPINTERFACE_ROW,
                                     MIB_NOTIFICATION_TYPE) {
  PostMessageW(static_cast<HWND>(context), kSyncNetworkChanged, 0, 0);
}

class EducationHostAdapter : public studyflow::EducationHostApi {
 public:
  studyflow::ErrorOr<studyflow::EducationCapability> ReadCapability() override {
    return studyflow::EducationCapability(
        studyflow::EducationBackend::kWindowsWebView2,
        studyflow::EducationAvailability::kNotConfigured);
  }
};

class LocalStorageHostAdapter : public studyflow::LocalStorageHostApi {
 public:
  studyflow::ErrorOr<std::string> ReadSupportDirectory() override {
    PWSTR directory = nullptr;
    const HRESULT result = SHGetKnownFolderPath(
        FOLDERID_LocalAppData, KF_FLAG_DEFAULT, nullptr, &directory);
    if (FAILED(result)) {
      return studyflow::FlutterError("storage-directory",
                                    "Local AppData is unavailable.");
    }
    std::wstring app_directory(directory);
    CoTaskMemFree(directory);
    app_directory += L"\\";
    app_directory += kStudyFlowProfile;
    return Utf8FromUtf16(app_directory.c_str());
  }
};

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             bool background, bool minimized)
    : project_(project), open_hidden_(background), open_minimized_(minimized) {}

FlutterWindow::~FlutterWindow() {}

void FlutterWindow::HandleTrayEvent(LPARAM event) {
  if (event == WM_LBUTTONDBLCLK || event == NIN_SELECT || event == NIN_KEYSELECT) {
    ShowWindow(GetHandle(), SW_RESTORE);
    SetForegroundWindow(GetHandle());
    return;
  }
  if ((event != WM_CONTEXTMENU && event != WM_RBUTTONUP) || !widget_platform_) return;
  HMENU menu = CreatePopupMenu();
  if (!menu) return;
  AppendMenuW(menu, MF_STRING, 1, L"\u6253\u5f00\u5b66\u5e8f");
  AppendMenuW(menu, MF_STRING, 2, L"\u684c\u9762\u7ec4\u4ef6\u8bbe\u7f6e");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, 3, L"\u5b8c\u5168\u9000\u51fa\u5b66\u5e8f");
  POINT point{};
  GetCursorPos(&point);
  SetForegroundWindow(GetHandle());
  const UINT action = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON,
      point.x, point.y, 0, GetHandle(), nullptr);
  DestroyMenu(menu);
  PostMessageW(GetHandle(), WM_NULL, 0, 0);
  if (action == 1 || action == 2) {
    ShowWindow(GetHandle(), SW_RESTORE);
    SetForegroundWindow(GetHandle());
    if (action == 2) widget_platform_->InvokeMethod("openSettings", nullptr);
  } else if (action == 3) {
    widget_platform_->InvokeMethod("requestExit", nullptr);
  }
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
  education_host_ = std::make_unique<EducationHostAdapter>();
  storage_host_ = std::make_unique<LocalStorageHostAdapter>();
  auto* messenger = flutter_controller_->engine()->messenger();
  release_links_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "app.studyflow.mobile/release-links",
      &flutter::StandardMethodCodec::GetInstance());
  release_links_->SetMethodCallHandler([this](const auto& call, auto reply) {
    if (call.method_name() != "open") {
      reply->NotImplemented();
      return;
    }
    const auto* url = call.arguments() ? std::get_if<std::string>(call.arguments()) : nullptr;
    const std::string releases = "https://github.com/HUANYU0114/StudyFlow/releases";
    const bool allowed = url && (*url == releases || url->rfind(releases + "/tag/", 0) == 0 ||
        url->rfind(releases + "/download/", 0) == 0);
    reply->Success(flutter::EncodableValue(allowed && reinterpret_cast<INT_PTR>(
        ShellExecuteA(GetHandle(), "open", url->c_str(), nullptr, nullptr, SW_SHOWNORMAL)) > 32));
  });
  sync_platform_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "app.studyflow.mobile/sync-platform",
      &flutter::StandardMethodCodec::GetInstance());
  NotifyIpInterfaceChange(AF_UNSPEC, OnSyncInterfaceChanged, GetHandle(),
                          FALSE, &network_notification_);
  ai_image_input_ = std::make_unique<AiImageInput>(GetHandle(), messenger);
  shell_reminder_ = std::make_unique<ShellReminder>(
      GetHandle(), messenger, [this](LPARAM event) { HandleTrayEvent(event); });
  widget_platform_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "app.studyflow.desktop/widget",
      &flutter::StandardMethodCodec::GetInstance());
  widget_platform_->SetMethodCallHandler([this](const auto& call, auto reply) {
    if (call.method_name() == "show") {
      ShowWindow(GetHandle(), SW_RESTORE);
      SetForegroundWindow(GetHandle());
    } else if (call.method_name() == "exit") {
      exit_requested_ = true;
      PostMessageW(GetHandle(), WM_CLOSE, 0, 0);
    } else if (call.method_name() == "startup") {
      const auto* options = call.arguments()
          ? std::get_if<flutter::EncodableMap>(call.arguments()) : nullptr;
      if (!options) { reply->Error("argument"); return; }
      const auto enabled = options->find(flutter::EncodableValue("enabled"));
      const auto minimized = options->find(flutter::EncodableValue("minimized"));
      const auto* flag = enabled == options->end()
          ? nullptr : std::get_if<bool>(&enabled->second);
      const auto* background = minimized == options->end()
          ? nullptr : std::get_if<bool>(&minimized->second);
      if (!flag || !background) { reply->Error("argument"); return; }
      HKEY key = nullptr;
      constexpr wchar_t run_key[] = L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
      LSTATUS status = *flag
          ? RegCreateKeyExW(HKEY_CURRENT_USER, run_key, 0, nullptr, 0,
                           KEY_SET_VALUE, nullptr, &key, nullptr)
          : RegOpenKeyExW(HKEY_CURRENT_USER, run_key, 0, KEY_SET_VALUE, &key);
      if (!*flag && status == ERROR_FILE_NOT_FOUND) { reply->Success(); return; }
      if (status != ERROR_SUCCESS) {
        reply->Error("registry", std::to_string(status)); return;
      }
      if (*flag) {
        wchar_t image[32768] = {};
        const DWORD size = GetModuleFileNameW(nullptr, image, 32768);
        const std::wstring value = L"\"" + std::wstring(image, size) + L"\"" +
            (*background ? L" --login-minimized" : L"");
        status = size > 0 && size < 32768
            ? RegSetValueExW(key, kStudyFlowStartupValue, 0, REG_SZ,
                reinterpret_cast<const BYTE*>(value.c_str()),
                static_cast<DWORD>((value.size() + 1) * sizeof(wchar_t)))
            : ERROR_INVALID_DATA;
      } else {
        status = RegDeleteValueW(key, kStudyFlowStartupValue);
      }
      RegCloseKey(key);
      if (status != ERROR_SUCCESS && status != ERROR_FILE_NOT_FOUND) {
        reply->Error("registry", std::to_string(status)); return;
      }
    } else {
      reply->NotImplemented(); return;
    }
    reply->Success();
  });
  SetUpSyncStorage(messenger, true);
  studyflow::EducationHostApi::SetUp(messenger, education_host_.get());
  studyflow::LocalStorageHostApi::SetUp(messenger, storage_host_.get());
  education_browser_ = std::make_unique<EducationBrowser>(GetHandle(), messenger);
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  if (!shell_reminder_->KeepTrayIcon(true)) open_hidden_ = false;
  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    if (open_hidden_) return;
    if (open_minimized_) {
      ShowWindow(GetHandle(), SW_SHOWMINNOACTIVE);
    } else {
      this->Show();
    }
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  release_links_.reset();
  if (network_notification_) {
    CancelMibChangeNotify2(network_notification_);
    network_notification_ = nullptr;
  }
  ai_image_input_.reset();
  shell_reminder_.reset();
  sync_platform_.reset();
  widget_platform_.reset();
  if (flutter_controller_) {
    auto* messenger = flutter_controller_->engine()->messenger();
    SetUpSyncStorage(messenger, false);
    studyflow::EducationHostApi::SetUp(messenger, nullptr);
    studyflow::LocalStorageHostApi::SetUp(messenger, nullptr);
    education_browser_.reset();
    education_host_.reset();
    storage_host_.reset();
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  static const UINT restore_widget_host = RegisterWindowMessageW(L"StudyFlow.Widget.RestoreHost.v1");
  if (message == restore_widget_host && restore_widget_host != 0) {
    ShowWindow(hwnd, SW_RESTORE);
    SetForegroundWindow(hwnd);
    if (wparam && widget_platform_) {
      widget_platform_->InvokeMethod("openSettings", nullptr);
    }
    return 0;
  }
  if (message == WM_CLOSE && !exit_requested_) {
    if (shell_reminder_ && shell_reminder_->KeepTrayIcon(true)) {
      ShowWindow(hwnd, SW_HIDE);
    }
    return 0;
  }
  if (shell_reminder_ && shell_reminder_->Handle(message, wparam, lparam)) return 0;
  if (message == WM_TIMECHANGE && widget_platform_) {
    widget_platform_->InvokeMethod("clockChanged", nullptr);
  }
  if (message == WM_DROPFILES && ai_image_input_) {
    ai_image_input_->Drop(reinterpret_cast<HDROP>(wparam));
    return 0;
  }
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
    case kSyncNetworkChanged:
      if (sync_platform_) {
        sync_platform_->InvokeMethod(
            "networkChanged",
            std::make_unique<flutter::EncodableValue>(true));
      }
      return 0;
    case WM_GETMINMAXINFO: {
      const UINT window_dpi = GetDpiForWindow(hwnd);
      const int dpi = window_dpi == 0 ? USER_DEFAULT_SCREEN_DPI
                                      : static_cast<int>(window_dpi);
      auto* limits = reinterpret_cast<MINMAXINFO*>(lparam);
      limits->ptMinTrackSize.x = MulDiv(480, dpi, USER_DEFAULT_SCREEN_DPI);
      limits->ptMinTrackSize.y = MulDiv(510, dpi, USER_DEFAULT_SCREEN_DPI);
      return 0;
    }
    case WM_FONTCHANGE:
      if (flutter_controller_) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
