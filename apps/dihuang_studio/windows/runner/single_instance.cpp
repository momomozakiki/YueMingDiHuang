#include "single_instance.h"

#include <windows.h>

namespace {

// Local\ is this sign-in only, so another user of the PC has their own studio.
constexpr const wchar_t kMutexName[] = L"Local\\YueMingDiHuang.Studio.OneWindow";

// How long a start may take on a slow PC before a second one gives up on it.
constexpr DWORD kWaitMs = 30000;
constexpr DWORD kStepMs = 100;

// Brings the studio's window to the front. False while there is none to see: a
// studio that is still starting shows its window with its first picture, and
// showing it earlier would show an empty one.
bool ShowFirstWindow() {
  HWND window = ::FindWindowW(kStudioWindowClassName, nullptr);
  if (window == nullptr || !::IsWindowVisible(window)) {
    return false;
  }
  if (::IsIconic(window)) {
    // Async, so that a studio that hangs doesn't hang this one too.
    ::ShowWindowAsync(window, SW_RESTORE);
  }
  // With an Open or Save dialog on top, that is the window that can be used.
  // Windows allows this here, as the person has just started this process.
  ::SetForegroundWindow(::GetLastActivePopup(window));
  return true;
}

}  // namespace

// A named mutex is the way Windows documents for this; owning it, rather than
// only seeing that it exists, lets a start that comes while the first studio
// closes take over:
// https://learn.microsoft.com/windows/win32/api/synchapi/nf-synchapi-createmutexw
// https://learn.microsoft.com/windows/win32/sync/using-named-objects
bool IsOnlyInstance() {
  // Never closed or released: Windows does that when the process ends, so no
  // other studio starts while this one is still writing its last files.
  HANDLE mutex = ::CreateMutexW(nullptr, FALSE, kMutexName);
  // A studio started as administrator owns a mutex this one may not open.
  if (mutex == nullptr && ::GetLastError() != ERROR_ACCESS_DENIED) {
    return true;
  }
  const ULONGLONG start = ::GetTickCount64();
  DWORD wait = 0;
  do {
    if (mutex == nullptr) {
      ::Sleep(wait);
      // That studio may have ended, and its mutex with it.
      mutex = ::CreateMutexW(nullptr, FALSE, kMutexName);
    }
    if (mutex != nullptr) {
      const DWORD result = ::WaitForSingleObject(mutex, wait);
      // Abandoned: the owner has ended, as it always does without releasing.
      if (result == WAIT_OBJECT_0 || result == WAIT_ABANDONED) {
        return true;
      }
    }
    if (ShowFirstWindow()) {
      return false;
    }
    wait = kStepMs;
  } while (::GetTickCount64() - start < kWaitMs);
  ::MessageBoxW(nullptr,
                L"YueMingDiHuang Studio is already running, but its window "
                L"doesn't show. Wait a moment and open it again. If that "
                L"doesn't help, sign out of Windows and in again.",
                L"YueMingDiHuang Studio", MB_OK | MB_ICONINFORMATION);
  return false;
}
