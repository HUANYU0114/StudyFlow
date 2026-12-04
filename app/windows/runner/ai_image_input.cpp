#include "ai_image_input.h"

#include <flutter/standard_method_codec.h>

#include <cstring>
#include <vector>

#include "utils.h"

namespace {

using Value = flutter::EncodableValue;
constexpr SIZE_T kMaxBytes = 8 * 1024 * 1024;

std::vector<uint8_t> ClipboardImage(HWND window) {
  if (!OpenClipboard(window)) return {};
  struct ClipboardGuard {
    ~ClipboardGuard() { CloseClipboard(); }
  } guard;
  const auto png = RegisterClipboardFormatW(L"PNG");
  for (const UINT format : {png, UINT(CF_DIBV5), UINT(CF_DIB)}) {
    if (format == 0) continue;
    HANDLE handle = GetClipboardData(format);
    if (!handle) continue;
    const SIZE_T size = GlobalSize(handle);
    if (size == 0 || size > kMaxBytes) continue;
    const auto* data = static_cast<const uint8_t*>(GlobalLock(handle));
    if (!data) continue;
    struct LockGuard {
      HANDLE handle;
      ~LockGuard() { GlobalUnlock(handle); }
    } lock{handle};
    if (format == png) return {data, data + size};
    if (size < sizeof(BITMAPINFOHEADER)) continue;
    BITMAPINFOHEADER info{};
    std::memcpy(&info, data, sizeof(info));
    if (info.biSize < sizeof(info) || info.biSize >= size ||
        info.biWidth < 1 || info.biHeight == 0 || info.biPlanes != 1 ||
        (info.biBitCount != 24 && info.biBitCount != 32) ||
        (info.biCompression != BI_RGB &&
         !(info.biCompression == BI_BITFIELDS && info.biSize >= 52))) continue;
    const auto offset = static_cast<SIZE_T>(info.biSize) +
        static_cast<SIZE_T>(info.biClrUsed) * sizeof(RGBQUAD);
    if (offset >= size) continue;
    BITMAPFILEHEADER header{};
    header.bfType = 0x4D42;
    header.bfSize = static_cast<DWORD>(size + sizeof(header));
    header.bfOffBits = static_cast<DWORD>(offset + sizeof(header));
    std::vector<uint8_t> bitmap(size + sizeof(header));
    std::memcpy(bitmap.data(), &header, sizeof(header));
    std::memcpy(bitmap.data() + sizeof(header), data, size);
    return bitmap;
  }
  return {};
}

}  // namespace

AiImageInput::AiImageInput(HWND window, flutter::BinaryMessenger* messenger)
    : window_(window),
      channel_(messenger, "app.studyflow.mobile/ai-images",
               &flutter::StandardMethodCodec::GetInstance()) {
  channel_.SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "acceptDrop") {
      const auto* enable = call.arguments()
          ? std::get_if<bool>(call.arguments()) : nullptr;
      accepting_ = enable && *enable;
      DragAcceptFiles(window_, accepting_);
      result->Success();
    } else if (call.method_name() == "pasteImage") {
      auto image = ClipboardImage(window_);
      if (image.empty()) result->Success();
      else result->Success(Value(std::move(image)));
    } else {
      result->NotImplemented();
    }
  });
}

AiImageInput::~AiImageInput() {
  channel_.SetMethodCallHandler(nullptr);
  DragAcceptFiles(window_, FALSE);
}

void AiImageInput::Drop(HDROP handle) {
  flutter::EncodableList paths;
  if (accepting_) {
    const auto count = DragQueryFileW(handle, 0xFFFFFFFF, nullptr, 0);
    for (UINT index = 0; index < count && paths.size() < 6; ++index) {
      const auto length = DragQueryFileW(handle, index, nullptr, 0);
      if (!length || length > 32767) continue;
      std::wstring path(length + 1, L'\0');
      if (DragQueryFileW(handle, index, path.data(), length + 1)) {
        paths.emplace_back(Utf8FromUtf16(path.c_str()));
      }
    }
  }
  DragFinish(handle);
  if (!paths.empty()) {
    channel_.InvokeMethod("drop", std::make_unique<Value>(std::move(paths)));
  }
}
