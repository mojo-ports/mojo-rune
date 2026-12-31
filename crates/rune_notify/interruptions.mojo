# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/interruptions.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Port of the pure classification helpers in interruptions.rs.

Ported: the Windows `QUERY_USER_NOTIFICATION_STATE` mapping, the Linux `Inhibited` mapping,
cache encoding and `PropertiesChanged` classification, the Apple Focus status mapping, and the
Android interruption-filter mapping and API gate.

Ported: the headless gate of `interruptions_allowed`. The per-platform `*_system` readers are not
ported: they call Win32, D-Bus, Intents.framework and JNI, so they are platform FFI. The caller
passes the reader's result in as `system`, so the gate can be tested without the OS.

Differences from the Rust source: `Option<bool>` is `Optional[Bool]`; the Linux cache slot is
`UInt8`; `LinuxPropertyUpdate` is a struct with a kind tag and a `value` field.
"""

from rune_core.headless import HeadlessState
from rune_notify.settings import NotifySettingsState

comptime QUNS_NOT_PRESENT: Int = 1
comptime QUNS_BUSY: Int = 2
comptime QUNS_RUNNING_D3D_FULL_SCREEN: Int = 3
comptime QUNS_PRESENTATION_MODE: Int = 4
comptime QUNS_ACCEPTS_NOTIFICATIONS: Int = 5
comptime QUNS_QUIET_TIME: Int = 6
comptime QUNS_APP: Int = 7

comptime FDO_NOTIFICATIONS_IFACE: String = "org.freedesktop.Notifications"
comptime FDO_INHIBITED_PROP: String = "Inhibited"

comptime CACHED_UNKNOWN: UInt8 = 0
comptime CACHED_BLOCKED: UInt8 = 1
comptime CACHED_ALLOWED: UInt8 = 2

comptime LINUX_UPDATE_SET: Int = 0
comptime LINUX_UPDATE_INVALIDATED: Int = 1
comptime LINUX_UPDATE_UNCHANGED: Int = 2

comptime APPLE_FOCUS_NOT_DETERMINED: Int = 0
comptime APPLE_FOCUS_RESTRICTED: Int = 1
comptime APPLE_FOCUS_DENIED: Int = 2
comptime APPLE_FOCUS_AUTHORIZED: Int = 3

comptime API_INTERRUPTION_FILTER: Int = 23
comptime INTERRUPTION_FILTER_UNKNOWN: Int = 0
comptime INTERRUPTION_FILTER_ALL: Int = 1
comptime INTERRUPTION_FILTER_PRIORITY: Int = 2
comptime INTERRUPTION_FILTER_NONE: Int = 3
comptime INTERRUPTION_FILTER_ALARMS: Int = 4


def from_windows_notification_state(hr: Int, state: Int) -> Optional[Bool]:
    """Maps a `(HRESULT, QUERY_USER_NOTIFICATION_STATE)` pair. Only `QUNS_ACCEPTS_NOTIFICATIONS`
    gives `True`; the other documented states give `False`; a failed HRESULT or an unknown state
    gives `None`."""
    if hr < 0:
        return None
    if state == QUNS_ACCEPTS_NOTIFICATIONS:
        return Optional[Bool](True)
    if (
        state == QUNS_NOT_PRESENT
        or state == QUNS_BUSY
        or state == QUNS_RUNNING_D3D_FULL_SCREEN
        or state == QUNS_PRESENTATION_MODE
        or state == QUNS_QUIET_TIME
        or state == QUNS_APP
    ):
        return Optional[Bool](False)
    return None


def from_linux_inhibited(inhibited: Bool) -> Optional[Bool]:
    """Maps `org.freedesktop.Notifications.Inhibited` (`True` = suppressed) to interruptions allowed."""
    return Optional[Bool](not inhibited)


def encode_cached_state(state: Optional[Bool]) -> UInt8:
    if not state:
        return CACHED_UNKNOWN
    if state.value():
        return CACHED_ALLOWED
    return CACHED_BLOCKED


def decode_cached_state(raw: UInt8) -> Optional[Bool]:
    if raw == CACHED_BLOCKED:
        return Optional[Bool](False)
    if raw == CACHED_ALLOWED:
        return Optional[Bool](True)
    return None


struct LinuxPropertyUpdate(Copyable, Movable):
    """Effect of a `PropertiesChanged` signal on `Inhibited`. `kind` is one of
    `LINUX_UPDATE_SET` (with `value`), `LINUX_UPDATE_INVALIDATED` or `LINUX_UPDATE_UNCHANGED`."""

    var kind: Int
    var value: Bool

    def __init__(out self, kind: Int, value: Bool):
        self.kind = kind
        self.value = value


def classify_linux_inhibited_change(
    iface: String, changed_inhibited: Optional[Bool], invalidated: List[String]
) -> LinuxPropertyUpdate:
    """Classifies a `PropertiesChanged` payload for `org.freedesktop.Notifications.Inhibited`.
    An explicit value in `changed` wins over `invalidated`."""
    if iface != FDO_NOTIFICATIONS_IFACE:
        return LinuxPropertyUpdate(LINUX_UPDATE_UNCHANGED, False)
    if changed_inhibited:
        return LinuxPropertyUpdate(LINUX_UPDATE_SET, changed_inhibited.value())
    for prop in invalidated:
        if prop == FDO_INHIBITED_PROP:
            return LinuxPropertyUpdate(LINUX_UPDATE_INVALIDATED, False)
    return LinuxPropertyUpdate(LINUX_UPDATE_UNCHANGED, False)


def apple_focus_authorized(auth_status: Int) -> Bool:
    return auth_status == APPLE_FOCUS_AUTHORIZED


def from_apple_focus_status(auth_status: Int, is_focused: Optional[Bool]) -> Optional[Bool]:
    """Maps `(INFocusStatusAuthorizationStatus, isFocused)`. `None` unless the status is
    `Authorized` and `isFocused` is present."""
    if not apple_focus_authorized(auth_status):
        return None
    if is_focused:
        return Optional[Bool](not is_focused.value())
    return None


def supports_android_interruption_filter(api: Int) -> Bool:
    return api >= API_INTERRUPTION_FILTER


def from_android_interruption_filter(filter: Int) -> Optional[Bool]:
    """`ALL` gives `True`; `PRIORITY`, `NONE` and `ALARMS` give `False`; `UNKNOWN` and any
    unrecognized value give `None`."""
    if filter == INTERRUPTION_FILTER_ALL:
        return Optional[Bool](True)
    if (
        filter == INTERRUPTION_FILTER_PRIORITY
        or filter == INTERRUPTION_FILTER_NONE
        or filter == INTERRUPTION_FILTER_ALARMS
    ):
        return Optional[Bool](False)
    return None


def interruptions_allowed(
    settings: NotifySettingsState, core: HeadlessState, system: Optional[Bool]
) -> Optional[Bool]:
    """Headless gate of upstream `interruptions_allowed`: in headless recording mode the answer
    is `None` and the OS is not consulted. Otherwise `system` (the platform reader's result,
    passed in by the caller) is returned."""
    if settings.is_headless(core):
        return None
    return system
