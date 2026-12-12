#include "local_profile.h"
#include "education_browser.h"

#include "utils.h"

#include <shlobj.h>
#include <winhttp.h>
#include <wrl.h>

#include <WebView2.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <functional>
#include <string>

namespace {

using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;
using Value = flutter::EncodableValue;
using Reply = flutter::MethodResult<Value>;
constexpr wchar_t kPortal[] = L"https://ecampus.nwpu.edu.cn/";
constexpr wchar_t kSso[] = L"https://jwxt.nwpu.edu.cn/student/sso-login";
constexpr wchar_t kSchool[] = L"jwxt.nwpu.edu.cn";
constexpr wchar_t kSchoolHome[] = L"https://jwxt.nwpu.edu.cn/student/home";
constexpr wchar_t kWindowClass[] = L"StudyFlowEducationWindow";

std::wstring Wide(const std::string& text) {
  if (text.empty()) return {};
  const int size = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
      text.data(), static_cast<int>(text.size()), nullptr, 0);
  if (!size) return {};
  std::wstring result(size, L'\0');
  MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(),
      static_cast<int>(text.size()), result.data(), size);
  return result;
}

struct Location {
  std::wstring host;
  std::wstring path;
};

bool PortalReady(const Location& location) {
  return location.host == L"ecampus.nwpu.edu.cn" && location.path == L"/main.html";
}

constexpr wchar_t kEducationPageState[] = LR"JS((() => {
              if (Array.from(document.querySelectorAll('input[type=password], input[autocomplete=one-time-code]')).some(field => field.getClientRects().length > 0))
                return 'authentication';
              const restriction = /^(?:(?:403|412|429)\s*[:\uff1a-]?\s*)?(?:\u8bbf\u95ee\u53d7\u9650|\u8bf7\u6c42\u8fc7\u4e8e\u9891\u7e41|Too Many Requests|Precondition Failed)(?:$|[\s\uff1a:\u3002.!\uff01])/i;
              if ([document.title, document.querySelector('h1')?.innerText, document.body?.innerText]
                    .some(text => restriction.test((text ?? '').trim().slice(0, 200))))
                return 'restricted';
              if (location.hostname === 'jwxt.nwpu.edu.cn' &&
                  (location.pathname === '/student/home' ||
                   document.querySelector('a[href*="/course-table"], a[href*="/exam-arrange"], #exams')))
                return 'ready';
              return 'waiting';
            })())JS";

Location TrustedLocation(const wchar_t* uri, bool classroom = false) {
  if (!uri) return {};
  URL_COMPONENTS parts{};
  parts.dwStructSize = sizeof(parts);
  parts.dwHostNameLength = parts.dwUrlPathLength =
      parts.dwUserNameLength = parts.dwPasswordLength = static_cast<DWORD>(-1);
  parts.dwExtraInfoLength = static_cast<DWORD>(-1);
  if (!WinHttpCrackUrl(uri, 0, 0, &parts) ||
      parts.nScheme != INTERNET_SCHEME_HTTPS ||
      parts.nPort != INTERNET_DEFAULT_HTTPS_PORT ||
      parts.dwUserNameLength || parts.dwPasswordLength) return {};
  std::wstring host(parts.lpszHostName, parts.dwHostNameLength);
  if (classroom && host == L"idle-classroom.nwpu.edu.cn") {
    std::wstring path(parts.lpszUrlPath, parts.dwUrlPathLength);
    // Navigation only. ExecuteScript is gated on the exact overview path.
    return {host, path};
  }
  for (const wchar_t* allowed : {L"ecampus.nwpu.edu.cn", L"uis.nwpu.edu.cn",
       kSchool, L"open.weixin.qq.com", L"graph.qq.com", L"xui.ptlogin2.qq.com",
       L"ssl.ptlogin2.qq.com", L"ptlogin2.qq.com", L"ui.ptlogin2.qq.com", L"aq.qq.com"}) {
    if (_wcsicmp(host.c_str(), allowed) == 0) {
      return {allowed, std::wstring(parts.lpszUrlPath ? parts.lpszUrlPath : L"",
                                   parts.dwUrlPathLength)};
    }
  }
  return {};
}

struct View : std::enable_shared_from_this<View> {
  HWND window = nullptr;
  HWND portal = nullptr;
  HWND read = nullptr;
  bool page_unavailable = true;
  uint64_t navigation = 0;
  UINT64 navigation_id = 0;
  std::function<void()> classroom_tick;
  std::function<void()> continue_auth;
  std::function<bool(const Location&)> navigation_allowed;
  std::function<void(ICoreWebView2*)> same_document_navigation;
  ComPtr<ICoreWebView2Controller> controller;
  ComPtr<ICoreWebView2> core;
  std::function<void(ICoreWebView2*, ICoreWebView2NavigationCompletedEventArgs*)> navigation_done;
  std::function<void(ICoreWebView2NewWindowRequestedEventArgs*)> popup;
  std::function<void()> closed;

  ~View() { Close(); }

  void Close() {
    if (window) DestroyWindow(window);
  }

  void Resize() const {
    if (!controller || !window) return;
    RECT bounds{};
    GetClientRect(window, &bounds);
    if (portal || read) bounds.top = 36;
    controller->put_Bounds(bounds);
  }

  static LRESULT CALLBACK Proc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
    auto* view = reinterpret_cast<View*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    if (message == WM_NCCREATE) {
      view = static_cast<View*>(reinterpret_cast<CREATESTRUCTW*>(lparam)->lpCreateParams);
      SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(view));
      view->window = hwnd;
    }
    if (view) {
      switch (message) {
        case WM_TIMER:
          if (view->classroom_tick) view->classroom_tick();
          return 0;
        case WM_SIZE: view->Resize(); return 0;
        case WM_COMMAND:
          if (LOWORD(wparam) == 1 && view->core) view->core->Navigate(kPortal);
          if (LOWORD(wparam) == 2 && view->continue_auth) view->continue_auth();
          return 0;
        case WM_DESTROY:
          if (view->controller) view->controller->Close();
          view->controller.Reset();
          view->core.Reset();
          view->window = nullptr;
          if (view->closed) view->closed();
          return 0;
      }
    }
    return DefWindowProcW(hwnd, message, wparam, lparam);
  }

  using Ready = std::function<void(HRESULT)>;
  void Create(HWND owner, ICoreWebView2Environment* env, bool with_portal,
              bool show, Ready done) {
    WNDCLASSW cls{};
    cls.lpfnWndProc = Proc;
    cls.hInstance = GetModuleHandleW(nullptr);
    cls.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    cls.hbrBackground = reinterpret_cast<HBRUSH>(COLOR_WINDOW + 1);
    cls.lpszClassName = kWindowClass;
    RegisterClassW(&cls);
    window = CreateWindowExW(0, kWindowClass, L"\u7ff1\u7fd4\u95e8\u6237",
        WS_OVERLAPPEDWINDOW, CW_USEDEFAULT, CW_USEDEFAULT, 980, 730, owner,
        nullptr, cls.hInstance, this);
    if (!window) { done(HRESULT_FROM_WIN32(GetLastError())); return; }
    if (with_portal) {
      portal = CreateWindowW(L"BUTTON", L"\u56de\u5230\u7ff1\u7fd4\u95e8\u6237",
          WS_CHILD | WS_VISIBLE | BS_PUSHBUTTON, 6, 3, 136, 30, window,
          reinterpret_cast<HMENU>(1), cls.hInstance, nullptr);
    }
    if (continue_auth) {
      read = CreateWindowW(L"BUTTON", L"\u8fdb\u5165\u6559\u52a1",
          WS_CHILD | WS_VISIBLE | BS_PUSHBUTTON, 150, 3, 136, 30, window,
          reinterpret_cast<HMENU>(2), cls.hInstance, nullptr);
    }
    const auto weak = weak_from_this();
    const auto hr = env->CreateCoreWebView2Controller(window,
      Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
        [weak, done, show](HRESULT result, ICoreWebView2Controller* controller) -> HRESULT {
          const auto view = weak.lock();
          if (!view || !view->window || FAILED(result) || !controller) {
            done(FAILED(result) ? result : E_ABORT);
            return S_OK;
          }
          view->controller = controller;
          controller->get_CoreWebView2(&view->core);
          if (!view->core || !view->Configure()) {
            view->Close();
            done(E_FAIL);
            return S_OK;
          }
          view->Resize();
          controller->put_IsVisible(show ? TRUE : FALSE);
          if (show) {
            ShowWindow(view->window, SW_SHOW);
            SetForegroundWindow(view->window);
          }
          done(S_OK);
          return S_OK;
        }).Get());
    if (FAILED(hr)) {
      Close();
      done(hr);
    }
  }

  bool Configure() {
    ComPtr<ICoreWebView2Settings> settings;
    if (FAILED(core->get_Settings(&settings))) return false;
    settings->put_IsWebMessageEnabled(FALSE);
    settings->put_AreHostObjectsAllowed(FALSE);
    settings->put_AreDevToolsEnabled(FALSE);
    settings->put_AreDefaultContextMenusEnabled(FALSE);
    ComPtr<ICoreWebView2Settings4> settings4;
    if (SUCCEEDED(settings.As(&settings4))) {
      settings4->put_IsPasswordAutosaveEnabled(FALSE);
      settings4->put_IsGeneralAutofillEnabled(FALSE);
    }
    const auto weak = weak_from_this();
    EventRegistrationToken token{};
    if (FAILED(core->add_NavigationStarting(
      Callback<ICoreWebView2NavigationStartingEventHandler>(
        [weak](ICoreWebView2*, ICoreWebView2NavigationStartingEventArgs* args) -> HRESULT {
          if (const auto view = weak.lock()) {
            ++view->navigation;
            args->get_NavigationId(&view->navigation_id);
            view->page_unavailable = true;
          }
          LPWSTR uri = nullptr;
          args->get_Uri(&uri);
          const auto view = weak.lock();
          const auto location = TrustedLocation(uri, view && view->classroom_tick);
          const bool allowed = !view || !view->navigation_allowed || view->navigation_allowed(location);
          if (!allowed || (location.host.empty() && (!uri || wcscmp(uri, L"about:blank") != 0)))
            args->put_Cancel(TRUE);
          CoTaskMemFree(uri);
          return S_OK;
        }).Get(), &token))) return false;
    ComPtr<ICoreWebView2_18> external;
    if (FAILED(core.As(&external)) || FAILED(external->add_LaunchingExternalUriScheme(
      Callback<ICoreWebView2LaunchingExternalUriSchemeEventHandler>(
        [](ICoreWebView2*, ICoreWebView2LaunchingExternalUriSchemeEventArgs* args) -> HRESULT {
          args->put_Cancel(TRUE);
          return S_OK;
        }).Get(), &token))) return false;
    core->add_PermissionRequested(Callback<ICoreWebView2PermissionRequestedEventHandler>(
      [](ICoreWebView2*, ICoreWebView2PermissionRequestedEventArgs* args) -> HRESULT {
        args->put_State(COREWEBVIEW2_PERMISSION_STATE_DENY);
        return S_OK;
      }).Get(), &token);
    ComPtr<ICoreWebView2_4> downloads;
    if (SUCCEEDED(core.As(&downloads))) downloads->add_DownloadStarting(
      Callback<ICoreWebView2DownloadStartingEventHandler>(
        [](ICoreWebView2*, ICoreWebView2DownloadStartingEventArgs* args) -> HRESULT {
          args->put_Handled(TRUE);
          args->put_Cancel(TRUE);
          return S_OK;
        }).Get(), &token);
    core->add_NewWindowRequested(Callback<ICoreWebView2NewWindowRequestedEventHandler>(
      [weak](ICoreWebView2*, ICoreWebView2NewWindowRequestedEventArgs* args) -> HRESULT {
        const auto view = weak.lock();
        args->put_Handled(TRUE);
        if (view && view->popup) view->popup(args);
        return S_OK;
      }).Get(), &token);
    core->add_WindowCloseRequested(Callback<ICoreWebView2WindowCloseRequestedEventHandler>(
      [weak](ICoreWebView2*, IUnknown*) -> HRESULT {
        const auto view = weak.lock();
        if (view && view->window) PostMessageW(view->window, WM_CLOSE, 0, 0);
        return S_OK;
      }).Get(), &token);
    if (FAILED(core->add_SourceChanged(Callback<ICoreWebView2SourceChangedEventHandler>(
      [weak](ICoreWebView2* sender, ICoreWebView2SourceChangedEventArgs* args) -> HRESULT {
        const auto view = weak.lock();
        BOOL new_document = TRUE;
        if (view && view->same_document_navigation &&
            SUCCEEDED(args->get_IsNewDocument(&new_document)) && !new_document) {
          view->same_document_navigation(sender);
        }
        return S_OK;
      }).Get(), &token))) return false;
    core->add_NavigationCompleted(Callback<ICoreWebView2NavigationCompletedEventHandler>(
      [weak](ICoreWebView2* sender, ICoreWebView2NavigationCompletedEventArgs* args) -> HRESULT {
        const auto view = weak.lock();
        if (view) {
          UINT64 id = 0;
          if (SUCCEEDED(args->get_NavigationId(&id)) && id != view->navigation_id) return S_OK;
          BOOL success = FALSE;
          args->get_IsSuccess(&success);
          ComPtr<ICoreWebView2NavigationCompletedEventArgs2> http;
          ComPtr<ICoreWebView2NavigationCompletedEventArgs> base(args);
          int code = 0;
          if (SUCCEEDED(base.As(&http))) http->get_HttpStatusCode(&code);
          view->page_unavailable = !success || code >= 400;
          if (view->navigation_done) view->navigation_done(sender, args);
        }
        return S_OK;
      }).Get(), &token);
    return true;
  }
};

}  // namespace

struct EducationBrowser::State : std::enable_shared_from_this<State> {
  explicit State(HWND parent) : owner(parent) {}

  HWND owner;
  ComPtr<ICoreWebView2Environment> environment;
  std::shared_ptr<View> main_view;
  std::shared_ptr<View> popup_view;
  std::unique_ptr<flutter::MethodChannel<Value>> channel;
  std::string session = "unknown";
  bool busy = false;
  bool tried_sso = false;
  bool direct_view = false;
  std::shared_ptr<Reply> auth_reply;
  std::shared_ptr<View> reader;
  std::shared_ptr<Reply> load_reply;
  std::string reader_status = "loading";
  bool reader_started = false;

  void CompleteLoad(const std::string& status, const char* reason = nullptr,
                    int code = 0, const char* phase = nullptr) {
    reader_status = status;
    if (status == "unauthenticated" || status == "authentication_required")
      session = "authentication";
    if (auto reply = std::move(load_reply)) {
      if (!reason) {
        reply->Success(Value(status));
        return;
      }
      reply->Success(Value(flutter::EncodableMap{
          {Value("status"), Value(status)},
          {Value("reason"), Value(reason)},
          {Value("code"), Value(code)},
          {Value("phase"), Value(phase)},
      }));
    }
  }

  void CloseReader() {
    CompleteLoad("cancelled");
    if (reader) reader->Close();
    reader.reset();
    reader_started = false;
  }

  void Load(const std::wstring& route, const std::wstring& observer, std::shared_ptr<Reply> reply,
            bool reuse_portal, bool course_shell, bool start_official_portal) {
    if (route != L"/student/for-std/course-table" &&
        route != L"/student/for-std/exam-arrange" &&
        route != L"/student/for-std/grade/sheet/") {
      reply->Success(Value("wrong_page"));
      return;
    }
    // Both controllers use the same environment and default profile. Once SSO
    // confirmed that session, navigate to the enrolled student's official page
    // using it. A login redirect or 401/419 invalidates this confirmation.
    // A previous login callback doesn't establish that a hidden reader can
    // enter a business page directly. Give a new background run one normal
    // portal/SSO traversal and stop on the first restriction instead.
    const auto portal_stage = std::make_shared<int>(
        reuse_portal && (start_official_portal || session != "ready") ? 1 : 0);
    const bool open_shell = course_shell && route == L"/student/for-std/course-table";
    const std::wstring target = open_shell ? kSchoolHome : L"https://jwxt.nwpu.edu.cn" + route;
    CloseReader();
    reader_status = "loading";
    load_reply = reply;
    const auto weak = weak_from_this();
    EnsureEnvironment([weak, reply, target, observer, portal_stage, open_shell](HRESULT result) {
      const auto state = weak.lock();
      if (!state || state->load_reply != reply) return;
      if (FAILED(result)) { state->CompleteLoad("navigation_error"); return; }
      state->reader = std::make_shared<View>();
      const std::weak_ptr<View> reader_view = state->reader;
      const auto continue_from_portal =
          [weak, reader_view, portal_stage](ICoreWebView2* sender, const Location& location) {
            const auto active = weak.lock();
            if (!active || !active->reader_started || active->reader != reader_view.lock() ||
                active->reader_status != "loading" || *portal_stage != 1 || !PortalReady(location))
              return false;
            *portal_stage = 2;
            if (FAILED(sender->Navigate(kSso))) active->CompleteLoad("navigation_error");
            return true;
          };
      state->reader->same_document_navigation = [continue_from_portal](ICoreWebView2* sender) {
        LPWSTR uri = nullptr;
        sender->get_Source(&uri);
        const auto location = TrustedLocation(uri);
        CoTaskMemFree(uri);
        continue_from_portal(sender, location);
      };
      state->reader->navigation_allowed = [weak, reader_view, portal_stage](const Location& location) {
        const auto active = weak.lock();
        if (!active || !active->reader_started || active->reader != reader_view.lock()) return false;
        if ((*portal_stage != 1 && location.host == kSchool) || (*portal_stage >= 1 && *portal_stage <= 2 &&
            (location.host == L"ecampus.nwpu.edu.cn" || location.host == L"uis.nwpu.edu.cn"))) {
          active->reader_status = "loading";
          return true;
        }
        active->CompleteLoad(location.host == L"uis.nwpu.edu.cn" ||
            location.host == L"ecampus.nwpu.edu.cn" ? "unauthenticated" : "wrong_page");
        return false;
      };
      state->reader->navigation_done = [weak, reader_view, portal_stage, target, open_shell, continue_from_portal](ICoreWebView2* sender,
                                             ICoreWebView2NavigationCompletedEventArgs* args) {
        const auto active = weak.lock();
        if (!active || !active->reader_started || active->reader != reader_view.lock() ||
            active->reader_status != "loading") return;
        ComPtr<ICoreWebView2NavigationCompletedEventArgs> base(args);
        ComPtr<ICoreWebView2NavigationCompletedEventArgs2> http;
        int status = 0;
        if (SUCCEEDED(base.As(&http))) http->get_HttpStatusCode(&status);
        const char* phase = *portal_stage == 1 ? "portal" : *portal_stage == 2 ? "sso" : "business";
        if (status == 401 || status == 419) {
          active->CompleteLoad("unauthenticated", "http", status, phase); return;
        }
        if (status == 403 || status == 412 || status == 429) {
          active->CompleteLoad("restricted", "http", status, phase); return;
        }
        BOOL ok = FALSE;
        args->get_IsSuccess(&ok);
        COREWEBVIEW2_WEB_ERROR_STATUS web_error = COREWEBVIEW2_WEB_ERROR_STATUS_UNKNOWN;
        if (!ok) args->get_WebErrorStatus(&web_error);
        LPWSTR source = nullptr;
        sender->get_Source(&source);
        const auto location = TrustedLocation(source);
        CoTaskMemFree(source);
        if (status >= 400) {
          active->CompleteLoad("http_error", "http", status, phase);
          return;
        }
        if (!ok) {
          active->CompleteLoad("navigation_error", "webview", static_cast<int>(web_error), phase);
          return;
        }
        if (*portal_stage >= 1 && *portal_stage <= 2) {
          if (continue_from_portal(sender, location)) return;
          ComPtr<ICoreWebView2> current_view(sender);
          const auto recognize = Callback<ICoreWebView2ExecuteScriptCompletedHandler>(
            [weak, reader_view, current_view, portal_stage, target, open_shell, location, phase](HRESULT hr, LPCWSTR value) -> HRESULT {
              const auto active = weak.lock();
              if (FAILED(hr) || !value || !active || !active->load_reply ||
                  active->reader != reader_view.lock() || active->reader_status != "loading") return S_OK;
              LPWSTR uri = nullptr;
              current_view->get_Source(&uri);
              const auto current = TrustedLocation(uri);
              CoTaskMemFree(uri);
              if (current.host != location.host || current.path != location.path) return S_OK;
              if (wcscmp(value, L"\"authentication\"") == 0)
                active->CompleteLoad("authentication_required", "page", 0, phase);
              else if (wcscmp(value, L"\"restricted\"") == 0)
                active->CompleteLoad("restricted", "page", 0, phase);
              else if (*portal_stage == 2 && location.host == kSchool && wcscmp(value, L"\"ready\"") == 0) {
                active->session = "ready";
                *portal_stage = 3;
                if (open_shell && location.path == L"/student/home")
                  active->CompleteLoad("loaded");
                else if (FAILED(current_view->Navigate(target.c_str())))
                  active->CompleteLoad("navigation_error");
              }
              return S_OK;
            });
          sender->ExecuteScript(
            kEducationPageState, recognize.Get());
          return;
        }
        if (location.host != kSchool || location.path.rfind(L"/student/", 0) != 0) {
          active->CompleteLoad("wrong_page");
        } else if (location.path == L"/student/login" ||
                   location.path == L"/student/sso-login" ||
                   location.path == L"/student/login.html") {
          active->CompleteLoad("unauthenticated");
        } else {
          active->CompleteLoad("loaded");
        }
      };
      state->reader->Create(state->owner, state->environment.Get(), false, false,
        [weak, reply, target, observer, portal_stage](HRESULT hr) {
          const auto active = weak.lock();
          if (!active || active->load_reply != reply || !active->reader) return;
          if (FAILED(hr)) { active->CompleteLoad("navigation_error"); return; }
          const auto navigate = [weak, reply, target, portal_stage] {
            const auto current = weak.lock();
            if (!current || current->load_reply != reply || !current->reader || !current->reader->core)
              return;
            current->reader_started = true;
            const auto url = *portal_stage == 1 ? std::wstring(kPortal) : target;
            if (FAILED(current->reader->core->Navigate(url.c_str())))
              current->CompleteLoad("navigation_error");
          };
          if (observer.empty() || observer.size() > 70000) {
            navigate();
          } else if (FAILED(active->reader->core->AddScriptToExecuteOnDocumentCreated(observer.c_str(),
              Callback<ICoreWebView2AddScriptToExecuteOnDocumentCreatedCompletedHandler>(
                [navigate](HRESULT, LPCWSTR) -> HRESULT { navigate(); return S_OK; }).Get()))) {
            navigate();
          }
        });
    });
  }

  void Evaluate(const std::wstring& source, std::shared_ptr<Reply> reply) {
    if (!reader || !reader->core || reader_status != "loaded") {
      reply->Success(Value("{\"status\":\"" + reader_status + "\"}"));
      return;
    }
    LPWSTR uri = nullptr;
    reader->core->get_Source(&uri);
    const auto location = TrustedLocation(uri);
    CoTaskMemFree(uri);
    if (location.host != kSchool || source.empty() || source.size() > 70000) {
      reply->Success(Value("{\"status\":\"wrong_page\"}"));
      return;
    }
    const std::weak_ptr<View> weak_view = reader;
    const auto navigation = reader->navigation;
    const auto hr = reader->core->ExecuteScript(source.c_str(),
      Callback<ICoreWebView2ExecuteScriptCompletedHandler>(
        [weak_view, navigation, reply](HRESULT result, LPCWSTR raw) -> HRESULT {
          const auto view = weak_view.lock();
          if (!view || !view->core) {
            reply->Success(Value("{\"status\":\"cancelled\"}"));
          } else if (view->navigation != navigation) {
            reply->Success(Value("{\"status\":\"loading\"}"));
          } else if (FAILED(result) || !raw || wcslen(raw) > 240000 ||
                     wcscmp(raw, L"null") == 0) {
            reply->Success(Value("{\"status\":\"parse_error\"}"));
          } else {
            reply->Success(Value(Utf8FromUtf16(raw)));
          }
          return S_OK;
        }).Get());
    if (FAILED(hr)) reply->Error("evaluation-unavailable");
  }

  void ContinueAuth() {
    if (!main_view || !main_view->core) return;
    tried_sso = true;
    main_view->core->Navigate(kSso);
  }

  void OnAuthSourceChanged(ICoreWebView2* sender) {
    if (!auth_reply || tried_sso) return;
    LPWSTR uri = nullptr;
    sender->get_Source(&uri);
    const auto location = TrustedLocation(uri);
    CoTaskMemFree(uri);
    if (PortalReady(location)) ContinueAuth();
  }

  void FinishAuth() {
    if (!auth_reply) return;
    session = "ready";
    auto reply = std::move(auth_reply);
    busy = false;
    if (direct_view) {
      reply->Success(Value("ready"));
      return;
    }
    // Retain the profile controller so session cookies survive between reads.
    if (main_view && main_view->window) {
      main_view->controller->put_IsVisible(FALSE);
      ShowWindow(main_view->window, SW_HIDE);
    }
    if (popup_view && popup_view->window) PostMessageW(popup_view->window, WM_CLOSE, 0, 0);
    SetForegroundWindow(owner);
    reply->Success(Value("ready"));
  }

  // One foreground window with the same environment, independent of jwxt state.
  std::shared_ptr<View> classroom;
  std::shared_ptr<View> room_popup;
  // A blank controller keeps the shared profile alive when the foreground
  // query windows close. It never navigates and holds no page scripts.
  std::shared_ptr<View> room_profile;
  std::shared_ptr<Reply> room_reply;
  bool evaluating = false;
  bool entered_room = false;
  int portal_checks = 0;

  void EndRoom(const std::string& value) {
    if (!room_reply) return;
    auto reply = std::move(room_reply);
    busy = false;
    if (room_popup && room_popup->window) PostMessageW(room_popup->window, WM_CLOSE, 0, 0);
    if (classroom->window) PostMessageW(classroom->window, WM_CLOSE, 0, 0);
    if (IsIconic(owner)) ShowWindow(owner, SW_RESTORE);
    SetForegroundWindow(owner);
    reply->Success(Value(value));
  }

  void OpenRoom(const std::wstring& script, std::shared_ptr<Reply> reply) {
    busy = true;
    room_reply = reply;
    entered_room = false;
    portal_checks = 0;
    evaluating = false;
    room_popup.reset();
    auto view = classroom = std::make_shared<View>();
    const auto weak = weak_from_this();
    view->closed = [weak, reply] {
      if (auto state = weak.lock(); state && state->room_reply == reply)
        state->EndRoom("cancelled");
    };
    view->navigation_allowed = [](const Location& loc) { return loc.host != kSchool; };
    view->continue_auth = [weak, reply] {
      auto state = weak.lock();
      if (!state || state->room_reply != reply || !state->classroom->core) return;
      LPWSTR source = nullptr;
      state->classroom->core->get_Source(&source);
      const bool portal = PortalReady(TrustedLocation(source));
      CoTaskMemFree(source);
      if (portal && !state->classroom->page_unavailable) {
        state->entered_room = true;
        state->classroom->core->Navigate(L"https://idle-classroom.nwpu.edu.cn/ui/");
      }
    };
    view->popup = [weak, reply](ICoreWebView2NewWindowRequestedEventArgs* args) {
      auto state = weak.lock();
      if (!state || state->room_reply != reply) return;
      LPWSTR url = nullptr;
      BOOL gesture = FALSE;
      args->get_Uri(&url);
      args->get_IsUserInitiated(&gesture);
      const bool allowed = gesture && url && (wcscmp(url, L"about:blank") == 0 ||
          !TrustedLocation(url, true).host.empty());
      CoTaskMemFree(url);
      if (!allowed || (state->room_popup && state->room_popup->window)) return;
      ComPtr<ICoreWebView2Deferral> deferral;
      if (FAILED(args->GetDeferral(&deferral))) return;
      ComPtr<ICoreWebView2NewWindowRequestedEventArgs> original(args);
      state->entered_room = true;
      auto popup = state->room_popup = std::make_shared<View>();
      popup->navigation_allowed = state->classroom->navigation_allowed;
      popup->navigation_done = state->classroom->navigation_done;
      popup->classroom_tick = state->classroom->classroom_tick;
      popup->Create(state->classroom->window, state->environment.Get(), false, true,
        [popup, original, deferral](HRESULT hr) {
          if (SUCCEEDED(hr) && popup->core) original->put_NewWindow(popup->core.Get());
          deferral->Complete();
        });
    };
    view->navigation_done = [weak, reply](ICoreWebView2* sender, ICoreWebView2NavigationCompletedEventArgs* args) {
      auto state = weak.lock();
      if (!state || state->room_reply != reply) return;
      auto target = state->room_popup && state->room_popup->core.Get() == sender ?
          state->room_popup : state->classroom;
      if (!target->page_unavailable) return;
      ComPtr<ICoreWebView2NavigationCompletedEventArgs> base(args);
      ComPtr<ICoreWebView2NavigationCompletedEventArgs2> http;
      int code = 0;
      if (SUCCEEDED(base.As(&http))) http->get_HttpStatusCode(&code);
      COREWEBVIEW2_WEB_ERROR_STATUS error{};
      args->get_WebErrorStatus(&error);
      if (error == COREWEBVIEW2_WEB_ERROR_STATUS_OPERATION_CANCELED) return;
      if (code == 403 || code == 412 || code == 429) {
        LPWSTR source = nullptr;
        sender->get_Source(&source);
        const auto loc = TrustedLocation(source, true);
        CoTaskMemFree(source);
        const std::string site = loc.host == L"idle-classroom.nwpu.edu.cn" ? "service" :
            loc.host == L"ecampus.nwpu.edu.cn" ? "portal" : "auth";
        state->EndRoom("{\"status\":\"restricted\",\"site\":\"" + site +
            "\",\"code\":" + std::to_string(code) + "}");
        return;
      }
      state->EndRoom(code == 401 || code == 419 ? "expired" :
        error == COREWEBVIEW2_WEB_ERROR_STATUS_TIMEOUT ? "timeout" : "network");
    };
    view->classroom_tick = [weak, script, reply] {
      auto state = weak.lock();
      if (!state || state->room_reply != reply || state->evaluating || script.empty()) return;
      auto current = state->room_popup && state->room_popup->window ?
          state->room_popup : state->classroom;
      if (!current->core || current->page_unavailable) return;
      LPWSTR uri = nullptr;
      current->core->get_Source(&uri);
      const auto loc = TrustedLocation(uri, true);
      CoTaskMemFree(uri);
      const auto generation = current->navigation;
      if (PortalReady(loc) && !state->entered_room && current == state->classroom &&
          state->portal_checks < 20) {
        ++state->portal_checks;
        state->evaluating = true;
        const auto hr = current->core->ExecuteScript(
          LR"JS(location.origin==='https://ecampus.nwpu.edu.cn' && location.pathname==='/main.html' && document.body?.innerText.includes('\u7a7a\u95f2\u6559\u5ba4\u67e5\u8be2'))JS",
          Callback<ICoreWebView2ExecuteScriptCompletedHandler>(
            [weak, reply, generation](HRESULT result, LPCWSTR raw) -> HRESULT {
              auto active = weak.lock();
              if (!active || active->room_reply != reply) return S_OK;
              active->evaluating = false;
              if (!active->entered_room && active->classroom->navigation == generation &&
                  SUCCEEDED(result) && raw && wcscmp(raw, L"true") == 0)
                active->classroom->continue_auth();
              return S_OK;
            }).Get());
        if (FAILED(hr)) state->evaluating = false;
        return;
      }
      if (loc.host != L"idle-classroom.nwpu.edu.cn") return;
      state->entered_room = true;
      if (loc.path != L"/ui/leisureClassroom") return;
      state->evaluating = true;
      const auto hr = current->core->ExecuteScript(script.c_str(),
        Callback<ICoreWebView2ExecuteScriptCompletedHandler>(
          [weak, reply, generation, current](HRESULT result, LPCWSTR raw) -> HRESULT {
            auto active = weak.lock();
            if (!active || active->room_reply != reply) return S_OK;
            active->evaluating = false;
            if (!current->core || current->navigation != generation) return S_OK;
            if (FAILED(result) || !raw || wcslen(raw) > 200000) active->EndRoom("invalid");
            else if (wcscmp(raw, L"null") != 0) active->EndRoom(Utf8FromUtf16(raw));
            return S_OK;
          }).Get());
      if (FAILED(hr)) state->EndRoom("invalid");
    };
    EnsureEnvironment([weak, reply](HRESULT result) {
      auto state = weak.lock();
      if (!state || state->room_reply != reply) return;
      if (FAILED(result)) { state->EndRoom("network"); return; }
      state->classroom->Create(state->owner, state->environment.Get(), true, true,
        [weak, reply](HRESULT hr) {
          auto active = weak.lock();
          if (!active || active->room_reply != reply) return;
          if (FAILED(hr)) { active->EndRoom("network"); return; }
          if (!active->room_profile || !active->room_profile->window) {
            active->room_profile = std::make_shared<View>();
            active->room_profile->navigation_allowed = [](const Location&) { return false; };
            const std::weak_ptr<View> holder = active->room_profile;
            active->room_profile->Create(active->owner, active->environment.Get(), false, false,
              [holder](HRESULT status) {
                if (auto view = holder.lock(); view && FAILED(status)) view->Close();
              });
          }
          auto current = active->classroom;
          SetWindowTextW(current->window, L"\u7ff1\u7fd4\u95e8\u6237 - \u8bf7\u6253\u5f00\u7a7a\u95f2\u6559\u5ba4\u67e5\u8be2");
          SetWindowTextW(current->read, L"\u8fdb\u5165\u7a7a\u95f2\u6559\u5ba4");
          SetTimer(current->window, 1, 550, nullptr);
          current->core->Navigate(kPortal);
        });
    });
  }

  void EnsureEnvironment(View::Ready done) {
    if (environment) { done(S_OK); return; }
    PWSTR local = nullptr;
    const auto folder = SHGetKnownFolderPath(FOLDERID_LocalAppData, 0, nullptr, &local);
    if (FAILED(folder)) { done(folder); return; }
    const auto data = std::wstring(local) + L"\\" + kStudyFlowProfile + L"\\EducationWebView2";
    CoTaskMemFree(local);
    const auto weak = weak_from_this();
    const auto hr = CreateCoreWebView2EnvironmentWithOptions(nullptr, data.c_str(), nullptr,
      Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
        [weak, done](HRESULT result, ICoreWebView2Environment* environment) -> HRESULT {
          const auto state = weak.lock();
          if (state && SUCCEEDED(result)) state->environment = environment;
          done(environment ? result : E_FAIL);
          return S_OK;
        }).Get());
    if (FAILED(hr)) done(hr);
  }

  void Open(bool visible, View::Ready done) {
    if (main_view && main_view->window && main_view->core) {
      if (visible) {
        main_view->controller->put_IsVisible(TRUE);
        ShowWindow(main_view->window, SW_RESTORE);
        SetForegroundWindow(main_view->window);
        main_view->core->Navigate(kPortal);
      }
      done(S_OK);
      return;
    }
    const auto weak = weak_from_this();
    const auto request = auth_reply;
    EnsureEnvironment([weak, visible, request, done](HRESULT result) {
      const auto state = weak.lock();
      if (!state || FAILED(result)) { done(E_FAIL); return; }
      if (visible && state->auth_reply != request) return;
      state->main_view = std::make_shared<View>();
      state->main_view->closed = [weak] {
        if (const auto state = weak.lock()) {
          if (state->popup_view) state->popup_view->Close();
          if (auto reply = std::move(state->auth_reply)) {
            reply->Success(Value(state->direct_view && state->session == "ready" ?
                                  "ready" : state->session == "restricted" ? "restricted" : "cancelled"));
          }
          state->busy = false;
        }
      };
      if (visible) state->main_view->continue_auth = [weak] {
        if (const auto state = weak.lock()) state->ContinueAuth();
      };
      state->main_view->popup = [weak](ICoreWebView2NewWindowRequestedEventArgs* args) {
        if (const auto state = weak.lock()) state->OpenPopup(args);
      };
      state->main_view->navigation_done = [weak](ICoreWebView2* sender, ICoreWebView2NavigationCompletedEventArgs* args) {
        if (const auto state = weak.lock()) state->OnNavigation(sender, args);
      };
      state->main_view->same_document_navigation = [weak](ICoreWebView2* sender) {
        if (const auto state = weak.lock()) state->OnAuthSourceChanged(sender);
      };
      state->main_view->Create(state->owner, state->environment.Get(), visible, visible,
        [weak, visible, request, done](HRESULT status) {
          const auto state = weak.lock();
          if (visible && (!state || state->auth_reply != request)) return;
          if (state && SUCCEEDED(status) && visible) {
            state->session = "unknown";
            state->main_view->core->Navigate(kPortal);
          }
          done(status);
        });
    });
  }

  void OpenPopup(ICoreWebView2NewWindowRequestedEventArgs* args) {
    if (popup_view && popup_view->window) return;
    LPWSTR url = nullptr;
    BOOL gesture = FALSE;
    args->get_Uri(&url);
    args->get_IsUserInitiated(&gesture);
    const bool allowed = gesture && url &&
        (!TrustedLocation(url).host.empty() || wcscmp(url, L"about:blank") == 0);
    CoTaskMemFree(url);
    if (!allowed) return;
    ComPtr<ICoreWebView2Deferral> deferral;
    if (FAILED(args->GetDeferral(&deferral))) return;
    ComPtr<ICoreWebView2NewWindowRequestedEventArgs> original(args);
    popup_view = std::make_shared<View>();
    const std::weak_ptr<View> weak = popup_view;
    const auto weak_state = weak_from_this();
    popup_view->navigation_done = [weak_state](ICoreWebView2* sender,
                                               ICoreWebView2NavigationCompletedEventArgs* completed) {
      if (const auto state = weak_state.lock()) state->OnNavigation(sender, completed);
    };
    popup_view->same_document_navigation = [weak_state](ICoreWebView2* sender) {
      if (const auto state = weak_state.lock()) state->OnAuthSourceChanged(sender);
    };
    popup_view->Create(main_view->window, environment.Get(), false, true,
      [weak, original, deferral](HRESULT result) {
        if (const auto popup = weak.lock(); popup && SUCCEEDED(result)) {
          original->put_NewWindow(popup->core.Get());
        }
        deferral->Complete();
      });
  }

  void OnNavigation(ICoreWebView2* sender, ICoreWebView2NavigationCompletedEventArgs* args) {
    if (!auth_reply) return;
    ComPtr<ICoreWebView2NavigationCompletedEventArgs> base(args);
    ComPtr<ICoreWebView2NavigationCompletedEventArgs2> http;
    int code = 0;
    if (SUCCEEDED(base.As(&http))) http->get_HttpStatusCode(&code);
    if (code == 403 || code == 412 || code == 429) {
      session = "restricted";
      return;
    }
    BOOL success = FALSE;
    args->get_IsSuccess(&success);
    LPWSTR uri = nullptr;
    sender->get_Source(&uri);
    const auto location = TrustedLocation(uri);
    const std::wstring source(uri ? uri : L"");
    CoTaskMemFree(uri);
    if (!success || code >= 400 || location.host.empty()) return;
    if (location.host == L"ecampus.nwpu.edu.cn") {
      session = "portal";
      if (!tried_sso && PortalReady(location)) ContinueAuth();
      return;
    }
    if (location.host != kSchool) { session = "authentication"; return; }
    if (location.path.rfind(L"/student/", 0) != 0 ||
        location.path.find(L"login") != std::wstring::npos) return;
    session = "school";
    const auto weak = weak_from_this();
    const auto request = auth_reply;
    ComPtr<ICoreWebView2> source_view(sender);
    sender->ExecuteScript(
      kEducationPageState,
      Callback<ICoreWebView2ExecuteScriptCompletedHandler>(
        [weak, request, source_view, source](HRESULT hr, LPCWSTR value) -> HRESULT {
          const auto state = weak.lock();
          if (!state || state->auth_reply != request || FAILED(hr) || !value ||
              wcscmp(value, L"\"ready\"") != 0) return S_OK;
          LPWSTR current = nullptr;
          source_view->get_Source(&current);
          const bool same = current && source == current;
          CoTaskMemFree(current);
          if (same) state->FinishAuth();
          return S_OK;
        }).Get());
  }

  void Clear(View::Ready done) {
    if (room_profile) room_profile->Close();
    room_profile.reset();
    if (popup_view) popup_view->Close();
    if (main_view) main_view->Close();
    const auto weak = weak_from_this();
    Open(false, [weak, done](HRESULT status) {
      const auto state = weak.lock();
      if (!state || FAILED(status)) { done(E_FAIL); return; }
      ComPtr<ICoreWebView2_13> extended;
      ComPtr<ICoreWebView2Profile> profile;
      ComPtr<ICoreWebView2Profile2> clearable;
      if (FAILED(state->main_view->core.As(&extended)) ||
          FAILED(extended->get_Profile(&profile)) || FAILED(profile.As(&clearable))) {
        state->main_view->Close();
        done(E_FAIL);
        return;
      }
      const auto hr = clearable->ClearBrowsingDataAll(
        Callback<ICoreWebView2ClearBrowsingDataCompletedHandler>(
          [weak, done](HRESULT result) -> HRESULT {
            if (const auto state = weak.lock()) {
              state->main_view->Close();
              if (SUCCEEDED(result)) state->session = "unknown";
            }
            done(result);
            return S_OK;
          }).Get());
      if (FAILED(hr)) {
        state->main_view->Close();
        done(hr);
      }
    });
  }
};

EducationBrowser::EducationBrowser(HWND parent, flutter::BinaryMessenger* messenger)
    : state_(std::make_shared<State>(parent)) {
  state_->channel = std::make_unique<flutter::MethodChannel<Value>>(
      messenger, "app.studyflow.mobile/education",
      &flutter::StandardMethodCodec::GetInstance());
  const std::weak_ptr<State> weak = state_;
  state_->channel->SetMethodCallHandler(
    [weak](const flutter::MethodCall<Value>& call, std::unique_ptr<Reply> result) {
      const auto state = weak.lock();
      if (!state) { result->Error("unavailable"); return; }
      if (call.method_name() == "cancelRoom") {
        state->EndRoom("cancelled");
        result->Success();
        return;
      }
      if (call.method_name() == "queryRoom") {
        auto script = call.arguments() ? std::get_if<std::string>(call.arguments()) : nullptr;
        if (state->busy || !script || script->size() > 70000 || state->load_reply) {
          result->Error("busy"); return;
        }
        state->OpenRoom(Wide(*script), std::shared_ptr<Reply>(std::move(result)));
        return;
      }
      if (call.method_name() == "session") { result->Success(Value(state->session)); return; }
      if (call.method_name() == "cancelOfficialLogin") {
        if (auto reply = std::move(state->auth_reply)) {
          if (state->popup_view) state->popup_view->Close();
          if (state->main_view) state->main_view->Close();
          state->busy = false;
          reply->Success(Value("cancelled"));
        }
        result->Success();
        return;
      }
      if (call.method_name() == "closeEducation") {
        state->CloseReader();
        result->Success();
        return;
      }
      if (call.method_name() == "loadEducation" || call.method_name() == "evalEducation") {
        if (state->busy || !call.arguments()) { result->Error("busy"); return; }
        const std::shared_ptr<Reply> reply(std::move(result));
        if (call.method_name() == "loadEducation") {
          const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
          if (!args) { reply->Error("missing-route"); return; }
          const auto text = [args](const char* key) {
            const auto field = args->find(Value(key));
            if (field == args->end()) return std::wstring();
            const auto* value = std::get_if<std::string>(&field->second);
            return value ? Wide(*value) : std::wstring();
          };
          const auto flag = args->find(Value("reusePortal"));
          const auto* reuse = flag == args->end() ? nullptr : std::get_if<bool>(&flag->second);
          const auto shell_flag = args->find(Value("courseShell"));
          const auto* shell = shell_flag == args->end() ? nullptr : std::get_if<bool>(&shell_flag->second);
          const auto portal_flag = args->find(Value("startOfficialPortal"));
          const auto* portal = portal_flag == args->end() ? nullptr : std::get_if<bool>(&portal_flag->second);
          state->Load(text("route"), text("observer"), reply, reuse && *reuse, shell && *shell, portal && *portal);
        } else if (const auto* value = std::get_if<std::string>(call.arguments())) {
          state->Evaluate(Wide(*value), reply);
        } else {
          reply->Error("missing-evaluation");
        }
        return;
      }
      if (call.method_name() != "authenticate" && call.method_name() != "openOfficial" &&
          call.method_name() != "signOut") {
        result->NotImplemented();
        return;
      }
      if (state->busy) { result->Error("busy"); return; }
      state->CloseReader();
      state->busy = true;
      const std::shared_ptr<Reply> reply(std::move(result));
      if (call.method_name() == "authenticate" || call.method_name() == "openOfficial") {
        const bool direct = call.method_name() == "openOfficial";
        state->tried_sso = false;
        state->direct_view = direct;
        state->session = "unknown";
        state->auth_reply = reply;
        state->Open(true, [weak, reply](HRESULT hr) {
          if (const auto active = weak.lock(); active && active->auth_reply == reply && FAILED(hr)) {
            active->busy = false;
            if (auto failed = std::move(active->auth_reply)) failed->Error("education-unavailable");
          }
        });
      } else {
        state->Clear([weak, reply](HRESULT hr) {
          if (const auto active = weak.lock()) {
            active->busy = false;
            if (SUCCEEDED(hr)) reply->Success();
            else reply->Error("education-unavailable");
          }
        });
      }
    });
}

EducationBrowser::~EducationBrowser() {
  state_->channel->SetMethodCallHandler(nullptr);
  state_->CloseReader();
  if (state_->room_profile) state_->room_profile->Close();
  if (state_->room_popup) state_->room_popup->Close();
  if (state_->classroom) state_->classroom->Close();
  if (state_->popup_view) state_->popup_view->Close();
  if (state_->main_view) state_->main_view->Close();
}
