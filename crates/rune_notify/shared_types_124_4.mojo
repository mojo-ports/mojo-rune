# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/interruptions.rs,
# crates/rune-notify/src/linux_format.rs (shared items only). Copyright (c) 2026 Anomaly, MIT License.
"""Step 124.4 shared types for the rune-notify import cycle (interruptions, linux_format, mac).

Ported: the cache encoding of `Option<bool>` (`encode_cached_state`, `decode_cached_state`),
`BackendStatus` and `apply_status_transition`, `DbusErrorKind` and `classify_dbus_error_name`,
`status_from_error_kind`, `PortalProbeFallback` and `portal_probe_fallback`, `FdoSound` with
`fdo_sound_for` and `fdo_urgency`, the portal priority, sound and category mapping, the portal
action and id wire encodings (not the atomic anonymous-id allocator, which is a thread-shared
counter), `PortalButton`, `PortalPayload` with `portal_payload`, the freedesktop icon-name
validation and `resolve_fdo_app_icon`, and the constants these use.

Not ported: `delivered_on` and `remove_group_on` (mac/delivered.rs). They take Objective-C
objects through rune_objc (platform FFI), so they stay with the mac part. `PORTAL_ANON_SEQ` and
`portal_alloc_wire_id` (process-wide atomic counter) are left for the thread rule.

Differences from the Rust source: `Option<bool>`/`Option<T>` are `Optional[...]`; enums are `Int`
codes (`BACKEND_*`, `DBUS_*`, `PORTAL_FALLBACK_*`); `Cow<str>` and `&str` are `String`; the
`path_exists` callback is a non-capturing `def` argument; `Permission` values come from
permission.mojo.
"""

from rune_notify.model import (
    Action,
    Notification,
    URGENCY_LOW,
    URGENCY_TIME_SENSITIVE,
    URGENCY_CRITICAL,
)
from rune_notify.permission import PERMISSION_ALLOWED, PERMISSION_DENIED, PERMISSION_UNAVAILABLE


# ---- Constants ----------------------------------------------------------------------------------

comptime DEFAULT_ACTION: String = "default"
comptime FDO_SOUND_NAME: String = "message-new-instant"
comptime PORTAL_SOUND_DEFAULT: String = "default"
comptime PORTAL_SOUND_SILENT: String = "silent"
comptime PORTAL_V2: UInt32 = 2
comptime PORTAL_KEEP: Int = 256
comptime FDO_KEEP: Int = 256
comptime PORTAL_ACTION_PREFIX: String = "rune.action."
comptime PORTAL_ANON_ID_PREFIX: String = "rune-anon:"
comptime PORTAL_TAG_ID_PREFIX: String = "rune-id:"
comptime MAX_ICON_NAME_LEN: Int = 255
comptime MAX_ICON_PATH_LEN: Int = 4096

comptime FDO_NOTIFICATIONS_IFACE: String = "org.freedesktop.Notifications"

comptime CACHED_UNKNOWN: UInt8 = 0
comptime CACHED_BLOCKED: UInt8 = 1
comptime CACHED_ALLOWED: UInt8 = 2

# BackendStatus codes.
comptime BACKEND_READY: Int = 0
comptime BACKEND_DENIED: Int = 1
comptime BACKEND_UNAVAILABLE: Int = 2

# DbusErrorKind codes.
comptime DBUS_ACCESS_DENIED: Int = 0
comptime DBUS_SERVICE_UNAVAILABLE: Int = 1
comptime DBUS_OTHER: Int = 2

# PortalProbeFallback codes.
comptime PORTAL_FALLBACK_REPORT_DENIED: Int = 0
comptime PORTAL_FALLBACK_TRY_FDO: Int = 1


def non_themed_extensions() -> List[String]:
    """Bare filename extensions that mark an image or executable, not a themed icon name."""
    var out = List[String]()
    out.append(".png")
    out.append(".jpg")
    out.append(".jpeg")
    out.append(".svg")
    out.append(".svgz")
    out.append(".xpm")
    out.append(".ico")
    out.append(".icns")
    out.append(".bmp")
    out.append(".webp")
    out.append(".gif")
    out.append(".exe")
    return out^


# ---- Byte helpers -------------------------------------------------------------------------------

def _starts(s: String, prefix: String) -> Bool:
    var a = s.as_bytes()
    var p = prefix.as_bytes()
    if len(a) < len(p):
        return False
    for i in range(len(p)):
        if a[i] != p[i]:
            return False
    return True


def _tail(s: String, start: Int) -> String:
    """Bytes of `s` from `start` on (ASCII-safe cut points only)."""
    return String(unsafe_from_utf8=s.as_bytes()[start:])


def _strip(s: String, prefix: String) -> Optional[String]:
    if _starts(s, prefix):
        return Optional[String](_tail(s, len(prefix.as_bytes())))
    return None


def _lower_ascii(b: UInt8) -> Int:
    var v = Int(b)
    if v >= 65 and v <= 90:
        return v + 32
    return v


# ---- interruptions.rs: cache encoding -----------------------------------------------------------

def encode_cached_state(state: Optional[Bool]) -> UInt8:
    """`None` is unknown; `Some(true)` is allowed; `Some(false)` is blocked."""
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


# ---- linux_format.rs: backend status ------------------------------------------------------------

def backend_permission(status: Int) -> Int:
    """Rust `BackendStatus::permission`, as a Permission code."""
    if status == BACKEND_READY:
        return PERMISSION_ALLOWED
    if status == BACKEND_DENIED:
        return PERMISSION_DENIED
    return PERMISSION_UNAVAILABLE


def backend_is_available(status: Int) -> Bool:
    return status == BACKEND_READY


def apply_status_transition(mut slot: Optional[Int], next: Int) -> Optional[Int]:
    """Stores `next` in `slot` and returns the new Permission code when it differs from the
    previous one (an initial `None` always counts as a change), else `None`."""
    var prev = slot
    slot = Optional[Int](next)
    var next_perm = backend_permission(next)
    if not prev or backend_permission(prev.value()) != next_perm:
        return Optional[Int](next_perm)
    return None


# ---- linux_format.rs: D-Bus error classification ------------------------------------------------

def classify_dbus_error_name(name: String) -> Int:
    if (
        name == "org.freedesktop.DBus.Error.AccessDenied"
        or name == "org.freedesktop.DBus.Error.InteractiveAuthorizationRequired"
        or name == "org.freedesktop.portal.Error.NotAllowed"
    ):
        return DBUS_ACCESS_DENIED
    if (
        name == "org.freedesktop.DBus.Error.ServiceUnknown"
        or name == "org.freedesktop.DBus.Error.NameHasNoOwner"
        or name == "org.freedesktop.DBus.Error.UnknownInterface"
        or name == "org.freedesktop.DBus.Error.UnknownMethod"
        or name == "org.freedesktop.DBus.Error.UnknownObject"
        or name == "org.freedesktop.DBus.Error.Spawn.ExecFailed"
        or name == "org.freedesktop.DBus.Error.Spawn.ForkFailed"
        or name == "org.freedesktop.DBus.Error.Spawn.ChildExited"
        or name == "org.freedesktop.DBus.Error.Spawn.ChildSignaled"
        or name == "org.freedesktop.DBus.Error.Spawn.Failed"
        or name == "org.freedesktop.DBus.Error.Spawn.ServiceNotFound"
    ):
        return DBUS_SERVICE_UNAVAILABLE
    return DBUS_OTHER


def status_from_error_kind(kind: Int) -> Int:
    if kind == DBUS_ACCESS_DENIED:
        return BACKEND_DENIED
    return BACKEND_UNAVAILABLE


def portal_probe_fallback(kind: Int) -> Int:
    if kind == DBUS_ACCESS_DENIED:
        return PORTAL_FALLBACK_REPORT_DENIED
    return PORTAL_FALLBACK_TRY_FDO


# ---- linux_format.rs: sound, urgency, priority --------------------------------------------------

struct FdoSound(Copyable, Movable):
    """`suppress` True is `suppress-sound: true`; otherwise `name` is the `sound-name` hint."""

    var suppress: Bool
    var name: String

    def __init__(out self, suppress: Bool, var name: String):
        self.suppress = suppress
        self.name = name^


def fdo_sound_for(sound: Bool, urgency: Int) -> FdoSound:
    """Silent for `Low` urgency or when sound is off."""
    if urgency == URGENCY_LOW or not sound:
        return FdoSound(True, String())
    return FdoSound(False, String(FDO_SOUND_NAME))


def fdo_urgency(urgency: Int) -> UInt8:
    """Freedesktop `urgency` hint byte: 0 low, 1 normal, 2 critical."""
    if urgency == URGENCY_LOW:
        return 0
    if urgency == URGENCY_TIME_SENSITIVE or urgency == URGENCY_CRITICAL:
        return 2
    return 1


def portal_priority(urgency: Int) -> String:
    if urgency == URGENCY_LOW:
        return String("low")
    if urgency == URGENCY_TIME_SENSITIVE:
        return String("high")
    if urgency == URGENCY_CRITICAL:
        return String("urgent")
    return String("normal")


def portal_sound_for(version: UInt32, sound: Bool, urgency: Int) -> Optional[String]:
    """Portal `sound` value, only for portal v2 or later; silent for `Low` urgency."""
    if version < PORTAL_V2:
        return None
    if urgency == URGENCY_LOW or not sound:
        return Optional[String](String(PORTAL_SOUND_SILENT))
    return Optional[String](String(PORTAL_SOUND_DEFAULT))


def portal_category(version: UInt32, group: Optional[String]) -> Optional[String]:
    """Portal `category` from the group, for v2 or later; an empty group is omitted."""
    if version < PORTAL_V2:
        return None
    if group and group.value() != "":
        return group
    return None


# ---- linux_format.rs: portal wire ids -----------------------------------------------------------

def portal_action_wire(id: String) -> String:
    """Prefixes `default`, `app.*` and `rune.action.*` ids so the encoding is injective."""
    if id == DEFAULT_ACTION or _starts(id, "app.") or _starts(id, PORTAL_ACTION_PREFIX):
        return PORTAL_ACTION_PREFIX + id
    return id


def portal_action_unwire(wire: String) -> Optional[String]:
    """Restores the button id from a wire action, or `None` for a body click (`default`)."""
    if wire == DEFAULT_ACTION:
        return None
    var stripped = _strip(wire, PORTAL_ACTION_PREFIX)
    if stripped:
        return stripped
    return Optional[String](wire)


def portal_id_wire(id: String) -> String:
    if _starts(id, PORTAL_ANON_ID_PREFIX) or _starts(id, PORTAL_TAG_ID_PREFIX):
        return PORTAL_TAG_ID_PREFIX + id
    return id


def portal_id_unwire(wire: String) -> String:
    """`""` for an anonymous wire id; otherwise the id without its tag prefix."""
    if _starts(wire, PORTAL_ANON_ID_PREFIX):
        return String()
    var stripped = _strip(wire, PORTAL_TAG_ID_PREFIX)
    if stripped:
        return stripped.value()
    return wire


# ---- linux_format.rs: AddNotification payload ---------------------------------------------------

struct PortalButton(Copyable, Movable):
    var label: String
    var action: String

    def __init__(out self, var label: String, var action: String):
        self.label = label^
        self.action = action^


struct PortalPayload(Copyable, Movable):
    """Structured `AddNotification` payload before it is encoded as D-Bus values."""

    var id: String
    var title: String
    var body: Optional[String]
    var priority: String
    var default_action: String
    var buttons: List[PortalButton]
    var sound: Optional[String]
    var category: Optional[String]

    def __init__(
        out self,
        var id: String,
        var title: String,
        var body: Optional[String],
        var priority: String,
        var default_action: String,
        var buttons: List[PortalButton],
        var sound: Optional[String],
        var category: Optional[String],
    ):
        self.id = id^
        self.title = title^
        self.body = body^
        self.priority = priority^
        self.default_action = default_action^
        self.buttons = buttons^
        self.sound = sound^
        self.category = category^


def portal_payload(n: Notification, version: UInt32) -> PortalPayload:
    """Builds the payload for `n` at portal interface `version`. Text boxes are omitted, and the
    body is sent as plain text (`None` when empty)."""
    var buttons = List[PortalButton]()
    for i in range(len(n._actions)):
        ref a = n._actions[i]
        if not a.is_reply:
            buttons.append(PortalButton(a.label, portal_action_wire(a.id)))
    var body: Optional[String] = None
    if n._body != "":
        body = Optional[String](n._body)
    return PortalPayload(
        n._id,
        n._title,
        body^,
        portal_priority(n._urgency),
        String(DEFAULT_ACTION),
        buttons^,
        portal_sound_for(version, n._sound, n._urgency),
        portal_category(version, n._group),
    )


# ---- linux_format.rs: freedesktop icon names and app icon ---------------------------------------

def _ends_ic(name: String, ext: String) -> Bool:
    var a = name.as_bytes()
    var e = ext.as_bytes()
    if len(a) < len(e):
        return False
    var off = len(a) - len(e)
    for i in range(len(e)):
        if _lower_ascii(a[off + i]) != _lower_ascii(e[i]):
            return False
    return True


def is_valid_themed_icon_name(name: String) -> Bool:
    """Safe freedesktop icon-theme name, such as `dialog-information` or `com.example.App`.
    Rejects empty or over-long names, a first byte that is not alphanumeric, trailing dots, `..`,
    bytes outside `[A-Za-z0-9._+-]`, and bare image or executable extensions."""
    var b = name.as_bytes()
    if len(b) == 0 or len(b) > MAX_ICON_NAME_LEN:
        return False
    var first = Int(b[0])
    var first_alnum = (first >= 48 and first <= 57) or (first >= 65 and first <= 90) or (
        first >= 97 and first <= 122
    )
    if not first_alnum:
        return False
    if _ends_ic(name, ".") or _contains(name, ".."):
        return False
    for i in range(len(b)):
        var c = Int(b[i])
        var ok = (c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122)
        ok = ok or c == 45 or c == 95 or c == 46 or c == 43
        if not ok:
            return False
    for ext in non_themed_extensions():
        if _ends_ic(name, ext):
            return False
    return True


def _contains(s: String, pat: String) -> Bool:
    var a = s.as_bytes()
    var p = pat.as_bytes()
    if len(p) == 0:
        return True
    if len(a) < len(p):
        return False
    for i in range(len(a) - len(p) + 1):
        var hit = True
        for j in range(len(p)):
            if a[i + j] != p[j]:
                hit = False
                break
        if hit:
            return True
    return False


def _hex_nibble(c: Int) -> Int:
    """Value of an ASCII hex digit, or -1."""
    if c >= 48 and c <= 57:
        return c - 48
    if c >= 97 and c <= 102:
        return c - 97 + 10
    if c >= 65 and c <= 70:
        return c - 65 + 10
    return -1


def _has_unsafe_percent_escape(s: String) -> Bool:
    var b = s.as_bytes()
    var i = 0
    while i < len(b):
        if Int(b[i]) == 37:  # '%'
            if i + 2 >= len(b):
                return True
            var hi = _hex_nibble(Int(b[i + 1]))
            var lo = _hex_nibble(Int(b[i + 2]))
            if hi < 0 or lo < 0:
                return True
            var decoded = hi * 16 + lo
            if decoded < 0x20 or decoded == 0x7F or decoded == 46 or decoded == 47 or decoded == 92:
                return True
            i += 3
        else:
            i += 1
    return False


def _has_safe_posix_abs_path(path: String) -> Bool:
    var b = path.as_bytes()
    if len(b) <= 1 or len(b) > MAX_ICON_PATH_LEN or Int(b[0]) != 47:
        return False
    for i in range(len(b)):
        var c = Int(b[i])
        if c < 0x20 or c == 0x7F or c == 92:
            return False
    # No `..` segment: split on '/' and check each segment.
    var seg_start = 0
    for i in range(len(b) + 1):
        if i == len(b) or Int(b[i]) == 47:
            var seg_len = i - seg_start
            if seg_len == 2 and Int(b[seg_start]) == 46 and Int(b[seg_start + 1]) == 46:
                return False
            seg_start = i + 1
    return True


def resolve_fdo_app_icon(
    icon_name: Optional[String],
    icon_path: Optional[String],
    path_exists: def(String) thin -> Bool,
) -> String:
    """`app_icon` argument for `Notify`. A themed `icon_name` is checked by name only. Otherwise a
    valid themed `icon_path`, a safe `file://` URI, or a safe absolute path is returned when it
    passes the checks (a path is also checked with `path_exists`). Anything else gives an empty
    string. `path_exists` is called only where the Rust code calls it."""
    if icon_name:
        var name = icon_name.value()
        if is_valid_themed_icon_name(name):
            return name
        return String()
    if not icon_path:
        return String()
    var raw = icon_path.value()
    if is_valid_themed_icon_name(raw):
        return raw
    var uri = _strip(raw, "file://")
    if uri:
        var uri_path = uri.value()
        if (
            len(raw.as_bytes()) <= MAX_ICON_PATH_LEN
            and _has_safe_posix_abs_path(uri_path)
            and not _has_unsafe_percent_escape(uri_path)
            and (_contains(uri_path, "%") or path_exists(uri_path))
        ):
            return raw
        return String()
    if _has_safe_posix_abs_path(raw) and path_exists(raw):
        return raw
    return String()
