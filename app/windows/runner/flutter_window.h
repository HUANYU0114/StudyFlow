#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/method_channel.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>

#include <memory>

#include "ai_image_input.h"
#include "education_browser.h"
#include "platform_host.g.h"
#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project, bool background = false,
                         bool minimized = false);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  void HandleTrayEvent(LPARAM event);

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<studyflow::EducationHostApi> education_host_;
  std::unique_ptr<EducationBrowser> education_browser_;
  std::unique_ptr<studyflow::LocalStorageHostApi> storage_host_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> sync_platform_;
  std::unique_ptr<AiImageInput> ai_image_input_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> widget_platform_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> release_links_;
  std::unique_ptr<class ShellReminder> shell_reminder_;
  bool open_hidden_ = false;
  bool open_minimized_ = false;
  bool exit_requested_ = false;
  HANDLE network_notification_ = nullptr;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
