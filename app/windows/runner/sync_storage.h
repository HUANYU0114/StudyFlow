#ifndef RUNNER_SYNC_STORAGE_H_
#define RUNNER_SYNC_STORAGE_H_

#include <flutter/binary_messenger.h>

void SetUpSyncStorage(flutter::BinaryMessenger* messenger, bool enabled);

#endif  // RUNNER_SYNC_STORAGE_H_
