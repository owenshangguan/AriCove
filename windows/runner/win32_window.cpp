#include "win32_window.h"

#include <flutter_windows.h>

#include "resource.h"

#include <climits>

namespace {

constexpr const wchar_t kWindowClassName[] = L"FLUTTER_RUNNER_WIN32_WINDOW";

// 窗口摆放（大小 / 位置）持久化：%LOCALAPPDATA%\AriCove\window.ini
// 用户要求"记住窗口大小和位置"，这里放在用户目录而不是程序目录
// （程序目录可能在 Program Files，普通用户没有写权限）。
std::wstring WindowIniPath() {
  wchar_t buffer[MAX_PATH];
  DWORD len = GetEnvironmentVariableW(L"LOCALAPPDATA", buffer, MAX_PATH);
  if (len == 0 || len >= MAX_PATH) return std::wstring();
  std::wstring dir(buffer);
  dir += L"\\AriCove";
  CreateDirectoryW(dir.c_str(), nullptr);
  dir += L"\\window.ini";
  return dir;
}

bool ReadWindowPlacement(RECT* out) {
  const std::wstring path = WindowIniPath();
  if (path.empty()) return false;
  const int x = GetPrivateProfileIntW(L"window", L"x", INT_MIN, path.c_str());
  const int y = GetPrivateProfileIntW(L"window", L"y", INT_MIN, path.c_str());
  const int w = GetPrivateProfileIntW(L"window", L"width", 0, path.c_str());
  const int h = GetPrivateProfileIntW(L"window", L"height", 0, path.c_str());
  if (x == INT_MIN || y == INT_MIN || w < 600 || h < 400) return false;
  out->left = x;
  out->top = y;
  out->right = x + w;
  out->bottom = y + h;
  // 副屏拔掉后保存的坐标可能整窗在屏幕外：找不到所属显示器就丢弃。
  return MonitorFromRect(out, MONITOR_DEFAULTTONULL) != nullptr;
}

void WriteWindowPlacement(const RECT& rect) {
  const std::wstring path = WindowIniPath();
  if (path.empty()) return;
  wchar_t buf[16];
  wsprintfW(buf, L"%d", static_cast<int>(rect.left));
  WritePrivateProfileStringW(L"window", L"x", buf, path.c_str());
  wsprintfW(buf, L"%d", static_cast<int>(rect.top));
  WritePrivateProfileStringW(L"window", L"y", buf, path.c_str());
  wsprintfW(buf, L"%d", static_cast<int>(rect.right - rect.left));
  WritePrivateProfileStringW(L"window", L"width", buf, path.c_str());
  wsprintfW(buf, L"%d", static_cast<int>(rect.bottom - rect.top));
  WritePrivateProfileStringW(L"window", L"height", buf, path.c_str());
}

// The number of Win32Window objects that currently exist.
static int g_active_window_count = 0;

using EnableNonClientDpiScaling = BOOL __stdcall(HWND hwnd);

// Scale helper to convert logical scaler values to physical using passed in
// scale factor
int Scale(int source, double scale_factor) {
  return static_cast<int>(source * scale_factor);
}

// Dynamically loads the |EnableNonClientDpiScaling| from the User32 module.
// This API is only needed for PerMonitor V1 awareness mode.
void EnableFullDpiSupportIfAvailable(HWND hwnd) {
  HMODULE user32_module = LoadLibraryA("User32.dll");
  if (!user32_module) {
    return;
  }
  auto enable_non_client_dpi_scaling =
      reinterpret_cast<EnableNonClientDpiScaling*>(
          GetProcAddress(user32_module, "EnableNonClientDpiScaling"));
  if (enable_non_client_dpi_scaling != nullptr) {
    enable_non_client_dpi_scaling(hwnd);
    FreeLibrary(user32_module);
  }
}

}  // namespace

// Manages the Win32Window's window class registration.
class WindowClassRegistrar {
 public:
  ~WindowClassRegistrar() = default;

  // Returns the singleton registar instance.
  static WindowClassRegistrar* GetInstance() {
    if (!instance_) {
      instance_ = new WindowClassRegistrar();
    }
    return instance_;
  }

  // Returns the name of the window class, registering the class if it hasn't
  // previously been registered.
  const wchar_t* GetWindowClass();

  // Unregisters the window class. Should only be called if there are no
  // instances of the window.
  void UnregisterWindowClass();

 private:
  WindowClassRegistrar() = default;

  static WindowClassRegistrar* instance_;

  bool class_registered_ = false;
};

WindowClassRegistrar* WindowClassRegistrar::instance_ = nullptr;

const wchar_t* WindowClassRegistrar::GetWindowClass() {
  if (!class_registered_) {
    WNDCLASS window_class{};
    window_class.hCursor = LoadCursor(nullptr, IDC_ARROW);
    window_class.lpszClassName = kWindowClassName;
    window_class.style = CS_HREDRAW | CS_VREDRAW;
    window_class.cbClsExtra = 0;
    window_class.cbWndExtra = 0;
    window_class.hInstance = GetModuleHandle(nullptr);
    window_class.hIcon =
        LoadIcon(window_class.hInstance, MAKEINTRESOURCE(IDI_APP_ICON));
    window_class.hbrBackground = 0;
    window_class.lpszMenuName = nullptr;
    window_class.lpfnWndProc = Win32Window::WndProc;
    RegisterClass(&window_class);
    class_registered_ = true;
  }
  return kWindowClassName;
}

void WindowClassRegistrar::UnregisterWindowClass() {
  UnregisterClass(kWindowClassName, nullptr);
  class_registered_ = false;
}

Win32Window::Win32Window() {
  ++g_active_window_count;
}

Win32Window::~Win32Window() {
  --g_active_window_count;
  Destroy();
}

bool Win32Window::CreateAndShow(const std::wstring& title,
                                const Point& origin,
                                const Size& size) {
  Destroy();

  const wchar_t* window_class =
      WindowClassRegistrar::GetInstance()->GetWindowClass();

  const POINT target_point = {static_cast<LONG>(origin.x),
                              static_cast<LONG>(origin.y)};
  HMONITOR monitor = MonitorFromPoint(target_point, MONITOR_DEFAULTTONEAREST);
  UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  double scale_factor = dpi / 96.0;

  int window_x = Scale(origin.x, scale_factor);
  int window_y = Scale(origin.y, scale_factor);
  int window_w = Scale(size.width, scale_factor);
  int window_h = Scale(size.height, scale_factor);
  // 有上次的摆放就还原（物理像素，不再乘 DPI 缩放）。
  RECT saved = {window_x, window_y, window_x + window_w, window_y + window_h};
  if (ReadWindowPlacement(&saved)) {
    window_x = saved.left;
    window_y = saved.top;
    window_w = saved.right - saved.left;
    window_h = saved.bottom - saved.top;
  }
  // 夹到当前显示器的工作区内：换过分辨率、拔掉副屏、或上次窗口比屏幕还大时，
  // 不能让窗口（尤其是底部播放条）跑到屏幕外。
  RECT probe = saved;
  HMONITOR target_monitor = MonitorFromRect(&probe, MONITOR_DEFAULTTONEAREST);
  if (target_monitor == nullptr) {
    RECT fallback = {window_x, window_y, window_x + 1, window_y + 1};
    target_monitor = MonitorFromRect(&fallback, MONITOR_DEFAULTTONEAREST);
  }
  if (target_monitor != nullptr) {
    MONITORINFO monitor_info = {sizeof(MONITORINFO)};
    if (GetMonitorInfoW(target_monitor, &monitor_info)) {
      const RECT& work = monitor_info.rcWork;
      const int work_w = work.right - work.left;
      const int work_h = work.bottom - work.top;
      if (window_w > work_w) window_w = work_w;
      if (window_h > work_h) window_h = work_h;
      if (window_x + window_w > work.right) window_x = work.right - window_w;
      if (window_y + window_h > work.bottom) window_y = work.bottom - window_h;
      if (window_x < work.left) window_x = work.left;
      if (window_y < work.top) window_y = work.top;
    }
  }

  HWND window = CreateWindow(
      window_class, title.c_str(), WS_OVERLAPPEDWINDOW | WS_VISIBLE,
      window_x, window_y, window_w, window_h,
      nullptr, nullptr, GetModuleHandle(nullptr), this);

  if (!window) {
    return false;
  }

  return OnCreate();
}

// static
LRESULT CALLBACK Win32Window::WndProc(HWND const window,
                                      UINT const message,
                                      WPARAM const wparam,
                                      LPARAM const lparam) noexcept {
  if (message == WM_NCCREATE) {
    auto window_struct = reinterpret_cast<CREATESTRUCT*>(lparam);
    SetWindowLongPtr(window, GWLP_USERDATA,
                     reinterpret_cast<LONG_PTR>(window_struct->lpCreateParams));

    auto that = static_cast<Win32Window*>(window_struct->lpCreateParams);
    EnableFullDpiSupportIfAvailable(window);
    that->window_handle_ = window;
  } else if (Win32Window* that = GetThisFromHandle(window)) {
    return that->MessageHandler(window, message, wparam, lparam);
  }

  return DefWindowProc(window, message, wparam, lparam);
}

LRESULT
Win32Window::MessageHandler(HWND hwnd,
                            UINT const message,
                            WPARAM const wparam,
                            LPARAM const lparam) noexcept {
  switch (message) {
    case WM_CLOSE:
      // 关闭前记住窗口大小与位置（最小化/最大化不覆盖上次的普通尺寸）。
      SaveWindowPlacement();
      break;

    case WM_EXITSIZEMOVE:
      // 拖动/缩放结束后立即落盘：即使之后是异常退出也不会丢。
      SaveWindowPlacement();
      return 0;

    case WM_GETMINMAXINFO: {
      // 桌面布局有下限：窗口再小就退化成手机布局且控件会挤，给个最小尺寸。
      auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
      const UINT dpi = GetDpiForWindow(hwnd);
      const double scale = dpi == 0 ? 1.0 : dpi / 96.0;
      info->ptMinTrackSize.x = static_cast<LONG>(880 * scale);
      info->ptMinTrackSize.y = static_cast<LONG>(620 * scale);
      return 0;
    }

    case WM_DESTROY:
      window_handle_ = nullptr;
      Destroy();
      if (quit_on_close_) {
        PostQuitMessage(0);
      }
      return 0;

    case WM_DPICHANGED: {
      auto newRectSize = reinterpret_cast<RECT*>(lparam);
      LONG newWidth = newRectSize->right - newRectSize->left;
      LONG newHeight = newRectSize->bottom - newRectSize->top;

      SetWindowPos(hwnd, nullptr, newRectSize->left, newRectSize->top, newWidth,
                   newHeight, SWP_NOZORDER | SWP_NOACTIVATE);

      return 0;
    }
    case WM_SIZE: {
      RECT rect = GetClientArea();
      if (child_content_ != nullptr) {
        // Size and position the child window.
        MoveWindow(child_content_, rect.left, rect.top, rect.right - rect.left,
                   rect.bottom - rect.top, TRUE);
      }
      return 0;
    }

    case WM_ACTIVATE:
      if (child_content_ != nullptr) {
        SetFocus(child_content_);
      }
      return 0;
  }

  return DefWindowProc(window_handle_, message, wparam, lparam);
}

void Win32Window::SaveWindowPlacement() {
  if (window_handle_ == nullptr) return;
  if (IsIconic(window_handle_) || IsZoomed(window_handle_)) return;
  RECT rect;
  if (!GetWindowRect(window_handle_, &rect)) return;
  WriteWindowPlacement(rect);
}

void Win32Window::Destroy() {
  OnDestroy();

  if (window_handle_) {
    DestroyWindow(window_handle_);
    window_handle_ = nullptr;
  }
  if (g_active_window_count == 0) {
    WindowClassRegistrar::GetInstance()->UnregisterWindowClass();
  }
}

Win32Window* Win32Window::GetThisFromHandle(HWND const window) noexcept {
  return reinterpret_cast<Win32Window*>(
      GetWindowLongPtr(window, GWLP_USERDATA));
}

void Win32Window::SetChildContent(HWND content) {
  child_content_ = content;
  SetParent(content, window_handle_);
  RECT frame = GetClientArea();

  MoveWindow(content, frame.left, frame.top, frame.right - frame.left,
             frame.bottom - frame.top, true);

  SetFocus(child_content_);
}

RECT Win32Window::GetClientArea() {
  RECT frame;
  GetClientRect(window_handle_, &frame);
  return frame;
}

HWND Win32Window::GetHandle() {
  return window_handle_;
}

void Win32Window::SetQuitOnClose(bool quit_on_close) {
  quit_on_close_ = quit_on_close;
}

bool Win32Window::OnCreate() {
  // No-op; provided for subclasses.
  return true;
}

void Win32Window::OnDestroy() {
  // No-op; provided for subclasses.
}
