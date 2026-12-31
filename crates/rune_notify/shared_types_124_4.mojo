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

Also ported: `portal_alloc_wire_id` (anonymous ids from a `std.atomic` counter) and
`delivered_on` / `remove_group_on` (mac/delivered.rs), which call Objective-C through rune_objc
(`send`, `RcBlock` completion handlers, `responds_to_selector`).

Differences from the Rust source: `Option<bool>`/`Option<T>` are `Optional[...]`; enums are `Int`
codes (`BACKEND_*`, `DBUS_*`, `PORTAL_FALLBACK_*`); `Cow<str>` and `&str` are `String`; the
`path_exists` callback is a non-capturing `def` argument; `Permission` values come from
permission.mojo. Mojo 1.3 has no mutable globals, so the process-wide anonymous-id counter is
owned by the caller: `portal_alloc_wire_id` takes it as `mut seq: Atomic[Int]`, starting at 1.
Completion callbacks are thin `def`s (no captures); Rust closures are replaced by a function
pointer, and the group string is a `malloc` copy freed by the block's dispose helper.
"""

from std.atomic import Atomic

from rune_notify.model import (
    Action,
    DeliveredNotification,
    Notification,
    URGENCY_LOW,
    URGENCY_TIME_SENSITIVE,
    URGENCY_CRITICAL,
)
from rune_notify.permission import PERMISSION_ALLOWED, PERMISSION_DENIED, PERMISSION_UNAVAILABLE
from rune_objc.block import RcBlock, block_capture
from rune_objc.runtime.dispatch import send, send_v
from rune_objc.runtime.mod import (
    NIL,
    as_fn,
    cstr,
    fn_addr,
    free,
    malloc,
    ns_string_value,
    poke,
    pool_pop,
    pool_push,
    read_cstr,
    responds_to_selector,
)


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


def portal_alloc_wire_id(id: String, mut seq: Atomic[Int]) -> String:
    """Upstream `portal_alloc_wire_id`: an empty `id` gets the next anonymous `rune-anon:<n>`
    (`seq` starts at 1 and `fetch_add` returns the previous value); otherwise `portal_id_wire`."""
    if id.byte_length() == 0:
        return PORTAL_ANON_ID_PREFIX + String(seq.fetch_add(1))
    return portal_id_wire(id)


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


# ---- mac/delivered.rs: UNUserNotificationCenter queries (Objective-C through rune_objc) ---------


def _ns_text(obj: Int) -> String:
    var v = ns_string_value(obj)
    if v:
        return v.value()
    return String()


def _extract_delivered(notifications: Int) -> List[DeliveredNotification]:
    """`NSArray<UNNotification *>` to `DeliveredNotification`s (`[]` for nil)."""
    var out = List[DeliveredNotification]()
    if notifications == NIL:
        return out^
    var pool = pool_push()
    var count = send[Int](notifications, "count")
    for i in range(count):
        var notif = send[Int, Int](notifications, "objectAtIndex:", i)
        if notif == NIL:
            continue
        var request = send[Int](notif, "request")
        if request == NIL:
            continue
        var id = _ns_text(send[Int](request, "identifier"))
        var content = send[Int](request, "content")
        if content == NIL:
            out.append(DeliveredNotification(id^, None, String()))
            continue
        var title = _ns_text(send[Int](content, "title"))
        var thread = _ns_text(send[Int](content, "threadIdentifier"))
        var group: Optional[String] = None
        if thread != "":
            group = Optional[String](thread^)
        out.append(DeliveredNotification(id^, group^, title^))
    pool_pop(pool)
    return out^


def _extract_pending_group_ids(requests: Int, group: String) -> List[String]:
    """Identifiers of `NSArray<UNNotificationRequest *>` entries whose thread id is `group`."""
    var ids = List[String]()
    if requests == NIL:
        return ids^
    var pool = pool_push()
    var count = send[Int](requests, "count")
    for i in range(count):
        var request = send[Int, Int](requests, "objectAtIndex:", i)
        if request == NIL:
            continue
        var content = send[Int](request, "content")
        if content == NIL:
            continue
        if _ns_text(send[Int](content, "threadIdentifier")) == group:
            var id = _ns_text(send[Int](request, "identifier"))
            if id != "":
                ids.append(id^)
    pool_pop(pool)
    return ids^


def _delivered_invoke(block: Int, notifications: Int) abi("C"):
    """Completion handler for `getDeliveredNotificationsWithCompletionHandler:`; capture 0 is the
    Mojo callback."""
    var cb = as_fn[def(List[DeliveredNotification]) thin -> None](block_capture(block, 0))
    cb(_extract_delivered(notifications))


def delivered_on(center: Int, cb: def(List[DeliveredNotification]) thin -> None):
    """Upstream `delivered_on`: the delivered notifications of `center` go to `cb`. A nil center
    calls `cb` with `[]` at once. The center calls the completion block (possibly later, on its
    own queue) with the `NSArray`."""
    if center == NIL:
        cb(List[DeliveredNotification]())
        return
    var invoke: def(Int, Int) thin abi("C") -> None = _delivered_invoke
    var block = RcBlock.new(fn_addr(invoke), [fn_addr(cb)])
    send_v[Int](center, "getDeliveredNotificationsWithCompletionHandler:", block.as_ptr())


def _free_group(block: Int) abi("C"):
    """Block dispose helper: frees the malloc'd group string (capture 0)."""
    free(block_capture(block, 0))


def _remove_block(
    invoke: def(Int, Int) thin abi("C") -> None,
    group: String,
    remove_ids: def(List[String]) thin -> None,
) -> RcBlock:
    """Completion block over `[group copy, remove_ids]`. The group copy is freed on dispose."""
    var c = cstr(group)
    var gp = malloc(len(c))
    for i in range(len(c)):
        poke[UInt8](gp + i, c[i])
    var dispose: def(Int) thin abi("C") -> None = _free_group
    return RcBlock.new(fn_addr(invoke), [gp, fn_addr(remove_ids)], fn_addr(dispose))


def _remove_delivered_invoke(block: Int, notifications: Int) abi("C"):
    var group = read_cstr(block_capture(block, 0))
    var remove_ids = as_fn[def(List[String]) thin -> None](block_capture(block, 1))
    var ids = List[String]()
    for n in _extract_delivered(notifications):
        if n.group and n.group.value() == group and n.id != "":
            ids.append(n.id)
    if len(ids) > 0:
        remove_ids(ids)


def _remove_pending_invoke(block: Int, requests: Int) abi("C"):
    var group = read_cstr(block_capture(block, 0))
    var remove_ids = as_fn[def(List[String]) thin -> None](block_capture(block, 1))
    var ids = _extract_pending_group_ids(requests, group)
    if len(ids) > 0:
        remove_ids(ids)


def remove_group_on(center: Int, group: String, remove_ids: def(List[String]) thin -> None):
    """Upstream `remove_group_on`: removes the delivered and pending requests whose group is
    `group`, through `remove_ids`. Each query runs only if the center answers its selector (test
    stand-ins may not). A nil center or empty group does nothing."""
    if center == NIL or group == "":
        return
    var has_delivered = responds_to_selector(center, "getDeliveredNotificationsWithCompletionHandler:")
    var has_pending = responds_to_selector(center, "getPendingNotificationRequestsWithCompletionHandler:")
    if has_delivered:
        var delivered_invoke: def(Int, Int) thin abi("C") -> None = _remove_delivered_invoke
        var block = _remove_block(delivered_invoke, group, remove_ids)
        send_v[Int](center, "getDeliveredNotificationsWithCompletionHandler:", block.as_ptr())
    if has_pending:
        var pending_invoke: def(Int, Int) thin abi("C") -> None = _remove_pending_invoke
        var block = _remove_block(pending_invoke, group, remove_ids)
        send_v[Int](center, "getPendingNotificationRequestsWithCompletionHandler:", block.as_ptr())
