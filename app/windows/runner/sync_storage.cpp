#include "local_profile.h"
#include "sync_storage.h"

#include <windows.h>
#include <wincred.h>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <string>

namespace {

using Value = flutter::EncodableValue;
using Map = flutter::EncodableMap;

const std::string* ReadString(const Map* map, const char* key) {
  if (!map) return nullptr;
  const auto entry = map->find(Value(key));
  return entry == map->end() ? nullptr : std::get_if<std::string>(&entry->second);
}

bool ValidKey(const std::string* key) {
  return key && key->rfind("studyflow.sync.v1.", 0) == 0 && key->size() <= 100 &&
         std::all_of(key->begin(), key->end(), [](char c) {
           return (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '.';
         });
}

}  // namespace

void SetUpSyncStorage(flutter::BinaryMessenger* messenger, bool enabled) {
  flutter::MethodChannel<Value> channel(
      messenger, "app.studyflow.mobile/sync-storage",
      &flutter::StandardMethodCodec::GetInstance());
  if (!enabled) {
    channel.SetMethodCallHandler(nullptr);
    return;
  }
  channel.SetMethodCallHandler([](const auto& call, auto result) {
    const auto* args = call.arguments() ? std::get_if<Map>(call.arguments()) : nullptr;
    const auto* key = ReadString(args, "key");
    if (!ValidKey(key)) {
      result->Error("sync-storage", "Invalid secure storage key.");
      return;
    }
    const auto target = kStudyFlowCredentialPrefix + std::wstring(key->begin(), key->end());
    const auto& method = call.method_name();
    if (method == "read") {
      PCREDENTIALW entry = nullptr;
      if (CredReadW(target.c_str(), CRED_TYPE_GENERIC, 0, &entry)) {
        const std::string value(reinterpret_cast<const char*>(entry->CredentialBlob),
                                entry->CredentialBlobSize);
        SecureZeroMemory(entry->CredentialBlob, entry->CredentialBlobSize);
        CredFree(entry);
        result->Success(Value(value));
        return;
      }
      if (GetLastError() == ERROR_NOT_FOUND) {
        result->Success();
        return;
      }
    } else if (method == "write") {
      const auto* value = ReadString(args, "value");
      if (value && !value->empty() && value->size() <= CRED_MAX_CREDENTIAL_BLOB_SIZE) {
        CREDENTIALW entry = {};
        entry.Type = CRED_TYPE_GENERIC;
        entry.TargetName = const_cast<wchar_t*>(target.c_str());
        entry.CredentialBlobSize = static_cast<DWORD>(value->size());
        entry.CredentialBlob = reinterpret_cast<LPBYTE>(const_cast<char*>(value->data()));
        entry.Persist = CRED_PERSIST_LOCAL_MACHINE;
        if (CredWriteW(&entry, 0)) {
          result->Success();
          return;
        }
      }
    } else if (method == "delete") {
      if (CredDeleteW(target.c_str(), CRED_TYPE_GENERIC, 0) ||
          GetLastError() == ERROR_NOT_FOUND) {
        result->Success();
        return;
      }
    } else {
      result->NotImplemented();
      return;
    }
    result->Error("sync-storage", "Windows Credential Manager operation failed.");
  });
}
