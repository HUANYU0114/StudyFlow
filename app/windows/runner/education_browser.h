#ifndef RUNNER_EDUCATION_BROWSER_H_
#define RUNNER_EDUCATION_BROWSER_H_

#include <windows.h>

#include <flutter/binary_messenger.h>
#include <memory>

class EducationBrowser {
 public:
  struct State;
  EducationBrowser(HWND parent, flutter::BinaryMessenger* messenger);
  ~EducationBrowser();

 private:
  std::shared_ptr<State> state_;
};

#endif
