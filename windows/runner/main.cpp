#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();
  std::string account_title;
  bool account_window = false;
  for (const auto& argument : command_line_arguments) {
    if (argument.rfind("--account=", 0) == 0) account_window = true;
    if (argument.rfind("--title=", 0) == 0) account_title = argument.substr(8);
  }

  // An account window is a process of its own next to the main window.
  HANDLE single_instance = account_window
      ? nullptr
      : ::CreateMutexW(nullptr, TRUE,
                       L"io.github.basilelt.hairychat.single-instance");
  if (!account_window && ::GetLastError() == ERROR_ALREADY_EXISTS) {
    HWND existing = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"HairyChat");
    if (existing) {
      if (::IsIconic(existing)) ::ShowWindow(existing, SW_RESTORE);
      ::SetForegroundWindow(existing);
    }
    return EXIT_SUCCESS;
  }

  (void)single_instance;

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(864, 720);
  std::wstring title = L"HairyChat";
  if (!account_title.empty()) {
    int length = ::MultiByteToWideChar(CP_UTF8, 0, account_title.c_str(), -1,
                                       nullptr, 0);
    std::wstring wide(length > 0 ? length - 1 : 0, L'\0');
    ::MultiByteToWideChar(CP_UTF8, 0, account_title.c_str(), -1, wide.data(),
                          length);
    title += L" - " + wide;
  }
  if (!window.CreateAndShow(title, origin, size)) {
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
