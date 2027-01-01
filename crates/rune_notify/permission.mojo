# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/permission.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Port of permission.rs (step 124.5), pure part only: the `Permission` codes, `is_allowed`,
`PermissionOptions` and the Apple `UNAuthorizationStatus` mapping.

Ported with the macOS bundle check: `permission` and `request_permission_with_options` (and
`request_permission`, which calls it). Outside a `.app` bundle they report Unavailable through the
callback at once, on the calling thread. A bundled request raises, since the
UNUserNotificationCenter path is not ported yet.

Not ported: `on_permission_change`. It stores a handler that runs on other threads.

Differences from the Rust source: `Permission` is an `Int` code (see PERMISSION_*), as in
model.mojo's `Urgency`. Fields are prefixed with `_` because Mojo 1.3 does not allow a field and
a method with the same name. Builders take `var self` and return `Self`. The callback is a
`thin` function pointer, so it cannot capture state.
"""

from rune_notify.mac import bundled

# ---- Permission codes ---------------------------------------------------------------------------

comptime PERMISSION_ALLOWED: Int = 0
comptime PERMISSION_PROVISIONAL: Int = 1
comptime PERMISSION_NOT_DETERMINED: Int = 2
comptime PERMISSION_DENIED: Int = 3
comptime PERMISSION_UNAVAILABLE: Int = 4


def permission_is_allowed(permission: Int) -> Bool:
    """Rust `Permission::is_allowed`: true for Allowed and Provisional."""
    return permission == PERMISSION_ALLOWED or permission == PERMISSION_PROVISIONAL


def permission_from_un_authorization_status(status: Int) -> Int:
    """Rust `permission_from_un_authorization_status`: maps Apple's `UNAuthorizationStatus`
    (0 not determined, 1 denied, 2 authorized, 3 provisional, 4 ephemeral) to a Permission code.
    Any other value is Unavailable."""
    if status == 0:
        return PERMISSION_NOT_DETERMINED
    if status == 1:
        return PERMISSION_DENIED
    if status == 2 or status == 4:
        return PERMISSION_ALLOWED
    if status == 3:
        return PERMISSION_PROVISIONAL
    return PERMISSION_UNAVAILABLE


# ---- Options ------------------------------------------------------------------------------------


struct PermissionOptions(Copyable, ImplicitlyCopyable):
    """Rust `PermissionOptions`. Silent by default (`_sound == False`)."""

    var _sound: Bool

    def __init__(out self):
        self._sound = False

    def __init__(out self, *, sound: Bool):
        self._sound = sound

    def __eq__(self, other: Self) -> Bool:
        return self._sound == other._sound

    def __ne__(self, other: Self) -> Bool:
        return not (self == other)

    def sound(var self, value: Bool) -> Self:
        """Opts into (or out of) sound authorization. Builder."""
        self._sound = value
        return self^

    def has_sound(self) -> Bool:
        return self._sound


# ---- Requests -----------------------------------------------------------------------------------


def permission(cb: def(Int) thin -> None) raises:
    """Rust `permission`: reports the current status to `cb`. Unbundled, `cb` gets Unavailable at
    once. Bundled, the UNUserNotificationCenter status read is not ported yet."""
    if not bundled():
        cb(PERMISSION_UNAVAILABLE)
        return
    raise Error("permission: the bundled UNUserNotificationCenter path is not ported yet")


def request_permission_with_options(options: PermissionOptions, cb: def(Int) thin -> None) raises:
    """Rust `request_permission_with_options`: asks for authorization without posting. Unbundled,
    `cb` gets Unavailable at once. Bundled, the authorization request is not ported yet."""
    _ = options
    if not bundled():
        cb(PERMISSION_UNAVAILABLE)
        return
    raise Error("request_permission: the bundled UNUserNotificationCenter path is not ported yet")


def request_permission(cb: def(Int) thin -> None) raises:
    """Rust `request_permission`: `request_permission_with_options` with the silent default."""
    request_permission_with_options(PermissionOptions(), cb)
