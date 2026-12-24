#ifndef RUNNER_SINGLE_INSTANCE_H_
#define RUNNER_SINGLE_INSTANCE_H_

/// The class of the studio's window. Every Flutter app starts out with the
/// same class name, so this one is the studio's own: it is how a second start
/// finds the first window.
constexpr const wchar_t kStudioWindowClassName[] =
    L"YUEMINGDIHUANG_STUDIO_WINDOW";

/// True when this is the only studio of the signed-in user, which it then
/// stays until the process ends. Otherwise the window that is already open is
/// brought to the front, and this process must end without touching a file:
/// two studios would write over each other's chats.
bool IsOnlyInstance();

#endif  // RUNNER_SINGLE_INSTANCE_H_
