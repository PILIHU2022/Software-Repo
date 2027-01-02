#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>

#include "flutter_window.h"
#include "utils.h"

namespace {

Win32Window::Size InitialWindowSize() {
  // Default to a desktop-sized window; BNG_WINDOW=WxH overrides it so a
  // script can check the narrow layout without changing the source.
  Win32Window::Size size(1280, 800);
  wchar_t value[64] = {0};
  if (::GetEnvironmentVariableW(L"BNG_WINDOW", value, 64) > 0) {
    int width = 0;
    int height = 0;
    if (swscanf_s(value, L"%dx%d", &width, &height) == 2 && width > 200 &&
        height > 300) {
      size = Win32Window::Size(static_cast<unsigned int>(width),
                               static_cast<unsigned int>(height));
    }
  }
  return size;
}

bool EnvIsSet(const wchar_t* name) {
  wchar_t value[2] = {0};
  DWORD length = ::GetEnvironmentVariableW(name, value, 2);
  return length > 0;
}

// Returns true when another instance already holds the single-instance lock.
// The second launch brings the existing window forward and exits.
bool BringExistingInstanceForward(HANDLE* mutex_out) {
  if (EnvIsSet(L"BAIDUNETGO_FAKE") || EnvIsSet(L"BAIDUNETGO_CAPTURE")) {
    *mutex_out = nullptr;
    return false;
  }
  HANDLE mutex = ::CreateMutexW(nullptr, FALSE,
                                L"Local\\com.pengstem.baidunetgo.desktop");
  if (mutex == nullptr) {
    *mutex_out = nullptr;
    return false;
  }
  if (::GetLastError() == ERROR_ALREADY_EXISTS) {
    HWND existing =
        ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"BaiduNetGo");
    if (existing != nullptr) {
      if (::IsIconic(existing)) {
        ::ShowWindow(existing, SW_RESTORE);
      } else {
        ::ShowWindow(existing, SW_SHOW);
      }
      ::SetForegroundWindow(existing);
    }
    ::CloseHandle(mutex);
    *mutex_out = nullptr;
    return true;
  }
  *mutex_out = mutex;
  return false;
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

  HANDLE single_instance_mutex = nullptr;
  if (BringExistingInstanceForward(&single_instance_mutex)) {
    ::CoUninitialize();
    return EXIT_SUCCESS;
  }

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size = InitialWindowSize();
  if (!window.Create(L"BaiduNetGo", origin, size)) {
    if (single_instance_mutex != nullptr) {
      ::CloseHandle(single_instance_mutex);
    }
    ::CoUninitialize();
    return EXIT_FAILURE;
  }
  window.SetMinimumSize(Win32Window::Size(640, 480));
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  if (single_instance_mutex != nullptr) {
    ::CloseHandle(single_instance_mutex);
  }
  ::CoUninitialize();
  return EXIT_SUCCESS;
}
