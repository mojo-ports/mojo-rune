# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shell/src/taskbar.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Taskbar and Dock badge errors and the non-platform path of the app-wide badge API.

Deviations (step 121.4): only `AppBadgeError` and the unsupported branch of `set_badge` /
`set_app_badge` are ported. The `Taskbar`, `AppBadge` and `TaskbarProgress` types live in
`rune-host` (window/types/taskbar_types.rs), and the Windows, macOS, Linux and web backends
(`win32::taskbar`, `macos`, `linux`, `peer`, `web`, `dbus`) are not in this tree yet, so
`apply_to_window`, `remove_window`, the Linux desktop-id and aggregation setters and the macOS
badge path are not ported. Errors are raised as `Error` with the Rust Display text.
"""


comptime APP_BADGE_UNSUPPORTED_TEXT = "app-wide badge is unsupported on this platform"
comptime APP_BADGE_NOT_MAIN_THREAD_TEXT = "set_badge must be called on the main thread"
comptime APP_BADGE_NO_APPLICATION_TEXT = "NSApplication has not been initialized yet"


enum AppBadgeError(Copyable, ImplicitlyCopyable):
    case Unsupported
    case NotMainThread
    case NoApplication


def app_badge_error_text(e: AppBadgeError) -> String:
    match e:
        case AppBadgeError.Unsupported:
            return String(APP_BADGE_UNSUPPORTED_TEXT)
        case AppBadgeError.NotMainThread:
            return String(APP_BADGE_NOT_MAIN_THREAD_TEXT)
        case AppBadgeError.NoApplication:
            return String(APP_BADGE_NO_APPLICATION_TEXT)


def set_badge_unsupported() raises:
    # Elsewhere: set_badge returns AppBadgeError::Unsupported (no backend ported).
    raise Error(app_badge_error_text(AppBadgeError.Unsupported))
