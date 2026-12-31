#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <shobjidl_core.h>

#include "flutter_window.h"
#include "utils.h"

#ifdef NDEBUG
namespace {

// Una sola ventana. Si ya hay una, la trae delante y le pasa los archivos que se querían abrir.
// Solo en la versión final: las pruebas no deben tocar la que tenga abierta el usuario.
bool HandOverToOpenWindow(const std::vector<std::wstring>& files) {
  // Se suelta sola al terminar el proceso.
  ::CreateMutexW(nullptr, FALSE, L"Local\\EmeRep.unica");
  if (::GetLastError() != ERROR_ALREADY_EXISTS) {
    return false;
  }
  HWND open = nullptr;
  // La otra puede estar aún abriéndose.
  for (int i = 0; i < 50 && !open; i++) {
    open = ::FindWindowW(Win32Window::kClassName, nullptr);
    if (!open) ::Sleep(100);
  }
  if (!open) {
    return false;
  }
  if (::IsIconic(open)) ::ShowWindow(open, SW_RESTORE);
  ::SetForegroundWindow(open);
  for (const std::wstring& file : files) {
    COPYDATASTRUCT data = {FlutterWindow::kOpenFile,
                           static_cast<DWORD>(file.size() * sizeof(wchar_t)),
                           const_cast<wchar_t*>(file.data())};
    ::SendMessageTimeoutW(open, WM_COPYDATA, 0, reinterpret_cast<LPARAM>(&data),
                          SMTO_ABORTIFHUNG, 5000, nullptr);
  }
  return true;
}

}  // namespace
#endif

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Los archivos con los que se abre, al tocar un .tema en el explorador.
  const std::vector<std::wstring> files = GetFilesToOpen();
#ifdef NDEBUG
  if (HandOverToOpenWindow(files)) {
    return EXIT_SUCCESS;
  }
#endif

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Une la ventana con su acceso directo, que lleva el mismo (ver instalador.iss). De él sale el
  // nombre que enseñan la barra de tareas y los controles multimedia.
  ::SetCurrentProcessExplicitAppUserModelID(L"EmeRep");

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");
  // Con el otro motor gráfico, Impeller, la primera imagen tarda en Windows más de medio segundo
  // más, y después va igual de fluido (Flutter 3.50). Se compara con tool/medir.dart.
  project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);

  FlutterWindow window(project, files);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"Eme Rep", origin, size)) {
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
