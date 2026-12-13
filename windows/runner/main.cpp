#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter_windows.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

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

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  RECT work_area{};
  unsigned int target_w = 1280;
  unsigned int target_h = 800;
  unsigned int origin_x = 40;
  unsigned int origin_y = 40;
  if (::SystemParametersInfo(SPI_GETWORKAREA, 0, &work_area, 0)) {
    HMONITOR monitor =
        ::MonitorFromRect(&work_area, MONITOR_DEFAULTTOPRIMARY);
    UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
    double scale = dpi > 0 ? static_cast<double>(dpi) / 96.0 : 1.0;
    unsigned int avail_w = static_cast<unsigned int>(
        (work_area.right - work_area.left) / scale);
    unsigned int avail_h = static_cast<unsigned int>(
        (work_area.bottom - work_area.top) / scale);
    if (avail_w > 120 && target_w > avail_w - 60) target_w = avail_w - 60;
    if (avail_h > 120 && target_h > avail_h - 60) target_h = avail_h - 60;
    origin_x = avail_w > target_w ? (avail_w - target_w) / 2 : 10;
    origin_y = avail_h > target_h ? (avail_h - target_h) / 2 : 10;
  }
  Win32Window::Point origin(origin_x, origin_y);
  Win32Window::Size size(target_w, target_h);
  if (!window.Create(L"BelloNime", origin, size)) {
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
