#ifndef RUNNER_AI_IMAGE_INPUT_H_
#define RUNNER_AI_IMAGE_INPUT_H_

#include <windows.h>
#include <shellapi.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

class AiImageInput {
 public:
  AiImageInput(HWND window, flutter::BinaryMessenger* messenger);
  ~AiImageInput();
  void Drop(HDROP handle);
 private:
  HWND window_;
  flutter::MethodChannel<flutter::EncodableValue> channel_;
  bool accepting_ = false;
};

#endif
