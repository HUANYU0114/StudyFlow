#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <algorithm>

#include "local_profile.h"
#include "flutter_window.h"
#include "utils.h"

namespace {

bool IsSameInstallation(HWND window) {
  DWORD pid = 0;
  GetWindowThreadProcessId(window, &pid);
  const HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (!process) return false;
  std::wstring other(32768, L'\0');
  std::wstring current(32768, L'\0');
  DWORD size = static_cast<DWORD>(other.size());
  const BOOL ok = QueryFullProcessImageNameW(process, 0, other.data(), &size);
  CloseHandle(process);
  const DWORD own = GetModuleFileNameW(nullptr, current.data(), static_cast<DWORD>(current.size()));
  return ok && own > 0 && own < current.size() &&
      CompareStringOrdinal(other.data(), size, current.data(), own, TRUE) == CSTR_EQUAL;
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  const bool background = std::find(command_line_arguments.begin(), command_line_arguments.end(),
                                    "--widget-background") != command_line_arguments.end();
  const bool minimized = std::find(command_line_arguments.begin(), command_line_arguments.end(),
                                   "--login-minimized") != command_line_arguments.end();
  const bool smoke = std::find(command_line_arguments.begin(), command_line_arguments.end(),
                               "--smoke-test") != command_line_arguments.end();
  const bool widget_settings = std::find(command_line_arguments.begin(), command_line_arguments.end(),
                                       "--widget-settings") != command_line_arguments.end();
  if (!smoke) {
    HWND existing = FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", kStudyFlowWindowTitle);
    if (existing) {
      if (!IsSameInstallation(existing)) {
        if (!background && !minimized) {
          MessageBoxW(nullptr,
                      L"\u53e6\u4e00\u5b89\u88c5\u76ee\u5f55\u7684\u5b66\u5e8f\u4ecd\u5728\u8fd0\u884c\u3002\u8bf7\u4ece\u65e7\u7a97\u53e3\u7684\u6258\u76d8\u83dc\u5355\u9009\u62e9\u300c\u5b8c\u5168\u9000\u51fa\u5b66\u5e8f\u300d\uff0c\u7136\u540e\u91cd\u5f00\u6b64\u5b89\u88c5\u76ee\u5f55\u7684\u5b66\u5e8f\u3002",
                      L"\u5b66\u5e8f", MB_OK | MB_ICONINFORMATION);
        }
        return EXIT_FAILURE;
      }
      if (!background && !minimized) {
        PostMessageW(existing, RegisterWindowMessageW(L"StudyFlow.Widget.RestoreHost.v1"), widget_settings, 0);
      }
      return EXIT_SUCCESS;
    }
  }
  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project, background, minimized);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1120, 740);
  if (!window.Create(kStudyFlowWindowTitle, origin, size)) {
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
