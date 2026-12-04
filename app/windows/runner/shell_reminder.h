#ifndef RUNNER_SHELL_REMINDER_H_
#define RUNNER_SHELL_REMINDER_H_

#include <windows.h>
#include <flutter/method_channel.h>
#include <flutter/encodable_value.h>

#include <functional>
#include <memory>
#include <string>

class ShellReminder {
 public:
  ShellReminder(HWND window, flutter::BinaryMessenger* messenger,
                std::function<void(LPARAM)> tray_event);
  ~ShellReminder();
  bool Handle(UINT message, WPARAM wparam, LPARAM lparam);
  bool KeepTrayIcon(bool keep);

 private:
  bool EnsureIcon();
  void RemoveIcon();
  void FinishNotice(bool clear_balloon = false);
  HWND window_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  std::function<void(LPARAM)> tray_event_;
  bool keep_icon_ = false;
  bool icon_present_ = false;
  std::string receipt_;
  flutter::EncodableValue target_;
};

#endif  // RUNNER_SHELL_REMINDER_H_
