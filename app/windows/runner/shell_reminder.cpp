#include "shell_reminder.h"

#include <shellapi.h>
#include <strsafe.h>
#include <utility>
#include <flutter/standard_method_codec.h>

#include "local_profile.h"
#include "resource.h"

namespace {
using Value = flutter::EncodableValue;
using Map = flutter::EncodableMap;
constexpr UINT kCallback = WM_APP + 79;
constexpr UINT kTrayId = 1;
constexpr UINT_PTR kTimeout = 7901;

const Value* Get(const Map* value, const char* field) {
  if (!value) return nullptr;
  const auto entry = value->find(Value(field));
  return entry == value->end() ? nullptr : &entry->second;
}

std::wstring Widen(const std::string& input) {
  if (input.empty() || input.size() > 1024) return {};
  const int count = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, input.data(),
                                        static_cast<int>(input.size()), nullptr, 0);
  if (count <= 0) return {};
  std::wstring result(count, L'\0');
  MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, input.data(),
                      static_cast<int>(input.size()), result.data(), count);
  return result;
}

NOTIFYICONDATAW Data(HWND window) {
  NOTIFYICONDATAW data{};
  data.cbSize = sizeof(data);
  data.hWnd = window;
  data.uID = kTrayId;
  return data;
}
}  // namespace

ShellReminder::ShellReminder(HWND window, flutter::BinaryMessenger* messenger,
                             std::function<void(LPARAM)> tray_event)
    : window_(window),
      channel_(std::make_unique<flutter::MethodChannel<Value>>(
          messenger, "app.studyflow.desktop/reminders",
          &flutter::StandardMethodCodec::GetInstance())),
      tray_event_(std::move(tray_event)) {
  channel_->SetMethodCallHandler([this](const auto& call, auto reply) {
    if (call.method_name() == "notificationSettings") {
      const auto result = reinterpret_cast<INT_PTR>(
          ShellExecuteW(window_, L"open", L"ms-settings:notifications",
                        nullptr, nullptr, SW_SHOWNORMAL));
      if (result > 32) {
        reply->Success();
      } else {
        reply->Error("notification-settings-unavailable");
      }
      return;
    }
    if (call.method_name() == "reset") {
      FinishNotice(true);
      reply->Success();
      return;
    }
    if (call.method_name() != "post") {
      reply->NotImplemented();
      return;
    }
    const auto* values = call.arguments() ? std::get_if<Map>(call.arguments()) : nullptr;
    const auto* id = Get(values, "id");
    const auto* text = Get(values, "title");
    const auto* id_text = id ? std::get_if<std::string>(id) : nullptr;
    const auto* title_text = text ? std::get_if<std::string>(text) : nullptr;
    if (!id_text || id_text->empty() || id_text->size() > 128 || !title_text) {
      reply->Error("invalid-notification");
      return;
    }
    const auto wide = Widen(*title_text);
    if (wide.empty()) {
      reply->Error("invalid-notification");
      return;
    }
    if (!receipt_.empty() || !EnsureIcon()) {
      reply->Success(Value(false));
      return;
    }
    receipt_ = *id_text;
    const auto* target = Get(values, "target");
    target_ = target ? *target : Value();
    auto data = Data(window_);
    data.uFlags = NIF_INFO | NIF_REALTIME;
    StringCchCopyW(data.szInfoTitle, ARRAYSIZE(data.szInfoTitle), L"StudyFlow");
    StringCchCopyW(data.szInfo, ARRAYSIZE(data.szInfo), wide.c_str());
    data.dwInfoFlags = NIIF_INFO | NIIF_RESPECT_QUIET_TIME;
    if (!Shell_NotifyIconW(NIM_MODIFY, &data)) {
      FinishNotice();
      reply->Success(Value(false));
      return;
    }
    SetTimer(window_, kTimeout, 45000, nullptr);
    reply->Success(Value(true));
  });
}

ShellReminder::~ShellReminder() {
  KillTimer(window_, kTimeout);
  RemoveIcon();
}

bool ShellReminder::EnsureIcon() {
  if (icon_present_) return true;
  auto data = Data(window_);
  data.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP;
  data.uCallbackMessage = kCallback;
  data.hIcon = LoadIconW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
  StringCchCopyW(data.szTip, ARRAYSIZE(data.szTip), kStudyFlowWindowTitle);
  if (!Shell_NotifyIconW(NIM_ADD, &data)) return false;
  icon_present_ = true;
  data.uVersion = NOTIFYICON_VERSION_4;
  if (Shell_NotifyIconW(NIM_SETVERSION, &data)) return true;
  RemoveIcon();
  return false;
}

bool ShellReminder::KeepTrayIcon(bool keep) {
  if (keep && !EnsureIcon()) return false;
  keep_icon_ = keep;
  if (!keep && receipt_.empty()) RemoveIcon();
  return true;
}

void ShellReminder::RemoveIcon() {
  if (icon_present_) {
    auto data = Data(window_);
    Shell_NotifyIconW(NIM_DELETE, &data);
    icon_present_ = false;
  }
}

void ShellReminder::FinishNotice(bool clear_balloon) {
  KillTimer(window_, kTimeout);
  const bool pending = !receipt_.empty();
  receipt_.clear();
  target_ = Value();
  if (!keep_icon_) {
    RemoveIcon();
  } else if (pending && clear_balloon && icon_present_) {
    auto data = Data(window_);
    data.uFlags = NIF_INFO;
    Shell_NotifyIconW(NIM_MODIFY, &data);
  }
}

bool ShellReminder::Handle(UINT message, WPARAM wparam, LPARAM lparam) {
  if (message == WM_TIMECHANGE) {
    channel_->InvokeMethod("clockChanged", nullptr);
  }
  static const UINT taskbar_created = RegisterWindowMessageW(L"TaskbarCreated");
  if (message == taskbar_created && taskbar_created != 0) {
    icon_present_ = false;
    FinishNotice();
    if (keep_icon_) EnsureIcon();
    return true;
  }
  if (message == WM_TIMER && wparam == kTimeout) {
    FinishNotice(true);
    return true;
  }
  if (message != kCallback) return false;
  if (HIWORD(lparam) != kTrayId || !icon_present_) return true;
  switch (LOWORD(lparam)) {
    case NIN_BALLOONSHOW:
      if (!receipt_.empty())
        channel_->InvokeMethod("shown", std::make_unique<Value>(receipt_));
      break;
    case NIN_BALLOONUSERCLICK:
      if (!receipt_.empty()) {
        ShowWindow(window_, SW_RESTORE);
        SetForegroundWindow(window_);
        channel_->InvokeMethod("opened", std::make_unique<Value>(target_));
      }
      FinishNotice();
      break;
    case NIN_BALLOONTIMEOUT:
    case NIN_BALLOONHIDE:
      FinishNotice();
      break;
    default:
      if (keep_icon_ && tray_event_) tray_event_(LOWORD(lparam));
      break;
  }
  return true;
}
