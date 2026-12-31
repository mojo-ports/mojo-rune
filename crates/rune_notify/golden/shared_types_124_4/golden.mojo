# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/interruptions.rs and
# linux_format.rs (step 124.4 shared items) (golden driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: prints the same lines as golden/shared_types_124_4/rust_printer.rs over the same
inputs. The two outputs must be identical (diff is empty).

Run: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
  crates/rune_notify/golden/shared_types_124_4/golden.mojo > mojo.txt
"""

from std.atomic import Atomic

from rune_notify.model import (
    Notification,
    URGENCY_CRITICAL,
    URGENCY_LOW,
    URGENCY_NORMAL,
    URGENCY_TIME_SENSITIVE,
)
from rune_notify.permission import (
    PERMISSION_ALLOWED,
    PERMISSION_DENIED,
    PERMISSION_NOT_DETERMINED,
    PERMISSION_PROVISIONAL,
    PERMISSION_UNAVAILABLE,
)
from rune_notify.shared_types_124_4 import (
    BACKEND_DENIED,
    BACKEND_READY,
    BACKEND_UNAVAILABLE,
    DBUS_ACCESS_DENIED,
    DBUS_OTHER,
    DBUS_SERVICE_UNAVAILABLE,
    PORTAL_FALLBACK_REPORT_DENIED,
    PORTAL_FALLBACK_TRY_FDO,
    PortalPayload,
    apply_status_transition,
    backend_is_available,
    classify_dbus_error_name,
    decode_cached_state,
    encode_cached_state,
    fdo_sound_for,
    fdo_urgency,
    is_valid_themed_icon_name,
    portal_action_unwire,
    portal_action_wire,
    portal_alloc_wire_id,
    portal_category,
    portal_id_unwire,
    portal_id_wire,
    portal_payload,
    portal_priority,
    portal_sound_for,
    resolve_fdo_app_icon,
    status_from_error_kind,
    portal_probe_fallback,
)


def _hex(s: String) -> String:
    var out = List[UInt8]()
    for b in s.as_bytes():
        for nib in [b >> 4, b & 15]:
            var v = Int(nib)
            out.append(UInt8(48 + v) if v < 10 else UInt8(87 + v))
    return String(unsafe_from_utf8=Span(out))


def _opt(x: Optional[String]) -> String:
    if x:
        return "Some " + _hex(x.value())
    return "None"


def _opt_bool(x: Optional[Bool]) -> String:
    if x:
        return "Some " + ("true" if x.value() else "false")
    return "None"


def _b(v: Bool) -> String:
    return "true" if v else "false"


def _backend_name(code: Int) -> String:
    if code == BACKEND_READY:
        return "Ready"
    if code == BACKEND_DENIED:
        return "Denied"
    return "Unavailable"


def _perm_name(code: Int) -> String:
    if code == PERMISSION_ALLOWED:
        return "Allowed"
    if code == PERMISSION_PROVISIONAL:
        return "Provisional"
    if code == PERMISSION_NOT_DETERMINED:
        return "NotDetermined"
    if code == PERMISSION_DENIED:
        return "Denied"
    if code == PERMISSION_UNAVAILABLE:
        return "Unavailable"
    return "?"


def _opt_perm(x: Optional[Int]) -> String:
    if x:
        return "Some " + _perm_name(x.value())
    return "None"


def _kind_name(kind: Int) -> String:
    if kind == DBUS_ACCESS_DENIED:
        return "AccessDenied"
    if kind == DBUS_SERVICE_UNAVAILABLE:
        return "ServiceUnavailable"
    return "Other"


def _fallback_name(code: Int) -> String:
    if code == PORTAL_FALLBACK_REPORT_DENIED:
        return "ReportDenied"
    if code == PORTAL_FALLBACK_TRY_FDO:
        return "TryFdo"
    return "?"


def _urg_name(u: Int) -> String:
    if u == URGENCY_LOW:
        return "Low"
    if u == URGENCY_NORMAL:
        return "Normal"
    if u == URGENCY_TIME_SENSITIVE:
        return "TimeSensitive"
    if u == URGENCY_CRITICAL:
        return "Critical"
    return "?"


def _payload_str(p: PortalPayload) -> String:
    var buttons = String()
    for i in range(len(p.buttons)):
        if i > 0:
            buttons += ";"
        buttons += _hex(p.buttons[i].label) + ":" + _hex(p.buttons[i].action)
    return (
        "id=" + _hex(p.id)
        + " title=" + _hex(p.title)
        + " body=" + _opt(p.body)
        + " priority=" + p.priority
        + " default=" + p.default_action
        + " buttons=[" + buttons + "]"
        + " sound=" + _opt(p.sound)
        + " category=" + _opt(p.category)
    )


def _always_exists(p: String) -> Bool:
    return True


def _never_exists(p: String) -> Bool:
    return False


def _icon_line(name: Optional[String], path: Optional[String], always: Bool) -> String:
    var got: String
    if always:
        got = resolve_fdo_app_icon(name, path, _always_exists)
    else:
        got = resolve_fdo_app_icon(name, path, _never_exists)
    return (
        "icon name=" + _opt(name)
        + " path=" + _opt(path)
        + " exists=" + _b(always)
        + " -> " + _hex(got)
    )


def _sound_str(sound: Bool, name: String, suppress: Bool) -> String:
    if suppress:
        return "Suppress"
    return "Name " + _hex(name)


def main():
    # Cache encoding.
    print(
        "cache enc none="
        + String(Int(encode_cached_state(None)))
        + " blocked="
        + String(Int(encode_cached_state(Optional[Bool](False))))
        + " allowed="
        + String(Int(encode_cached_state(Optional[Bool](True))))
    )
    print("cache dec 0=" + _opt_bool(decode_cached_state(0)))
    print("cache dec 1=" + _opt_bool(decode_cached_state(1)))
    print("cache dec 2=" + _opt_bool(decode_cached_state(2)))
    print("cache dec 9=" + _opt_bool(decode_cached_state(9)))

    # Status transitions.
    var slot: Optional[Int] = None
    var steps = List[Int]()
    steps.append(BACKEND_UNAVAILABLE)
    steps.append(BACKEND_UNAVAILABLE)
    steps.append(BACKEND_READY)
    steps.append(BACKEND_DENIED)
    steps.append(BACKEND_DENIED)
    steps.append(BACKEND_READY)
    for i in range(len(steps)):
        var next = steps[i]
        var out = apply_status_transition(slot, next)
        var slot_name = "None"
        if slot:
            slot_name = "Some(" + _backend_name(slot.value()) + ")"
        print(
            "transition " + _backend_name(next) + " -> " + _opt_perm(out)
            + " slot=" + slot_name
        )
    for st in [BACKEND_READY, BACKEND_DENIED, BACKEND_UNAVAILABLE]:
        print(
            "status " + _backend_name(st) + " avail=" + _b(backend_is_available(st))
        )

    # D-Bus error names.
    var names = List[String]()
    names.append("org.freedesktop.DBus.Error.AccessDenied")
    names.append("org.freedesktop.DBus.Error.InteractiveAuthorizationRequired")
    names.append("org.freedesktop.portal.Error.NotAllowed")
    names.append("org.freedesktop.DBus.Error.ServiceUnknown")
    names.append("org.freedesktop.DBus.Error.NameHasNoOwner")
    names.append("org.freedesktop.DBus.Error.Spawn.ServiceNotFound")
    names.append("org.freedesktop.DBus.Error.Timeout")
    names.append("")
    for i in range(len(names)):
        var kind = classify_dbus_error_name(names[i])
        print(
            "dbus " + _hex(names[i])
            + " kind=" + _kind_name(kind)
            + " status=" + _backend_name(status_from_error_kind(kind))
            + " fallback=" + _fallback_name(portal_probe_fallback(kind))
        )

    # Sound and urgency.
    var urgencies = List[Int]()
    urgencies.append(URGENCY_LOW)
    urgencies.append(URGENCY_NORMAL)
    urgencies.append(URGENCY_TIME_SENSITIVE)
    urgencies.append(URGENCY_CRITICAL)
    for u in urgencies:
        for sound in [True, False]:
            var fs = fdo_sound_for(sound, u)
            print(
                "fdo sound " + _urg_name(u) + " " + _b(sound) + " -> "
                + _sound_str(sound, fs.name, fs.suppress)
            )
        print("fdo urgency " + _urg_name(u) + " = " + String(Int(fdo_urgency(u))))
        print("portal priority " + _urg_name(u) + " = " + portal_priority(u))

    var versions = List[UInt32]()
    versions.append(1)
    versions.append(2)
    versions.append(3)
    for version in versions:
        var v = String(Int(version))
        for sound in [True, False]:
            print(
                "portal sound v" + v + " " + _b(sound) + " normal = "
                + _opt(portal_sound_for(version, sound, URGENCY_NORMAL))
            )
        print(
            "portal sound v" + v + " true low = "
            + _opt(portal_sound_for(version, True, URGENCY_LOW))
        )
        print("portal category v" + v + " mail = " + _opt(portal_category(version, Optional[String]("mail"))))
        print("portal category v" + v + " empty = " + _opt(portal_category(version, Optional[String](""))))
        print("portal category v" + v + " none = " + _opt(portal_category(version, None)))

    # Portal action and id wire encodings.
    var actions = List[String]()
    actions.append("default")
    actions.append("app.quit")
    actions.append("rune.action.x")
    actions.append("reply")
    actions.append("open")
    for id in actions:
        var wire = portal_action_wire(id)
        print(
            "action wire " + _hex(id) + " -> " + _hex(wire) + " unwire "
            + _opt(portal_action_unwire(wire))
        )
    print("action unwire default = " + _opt(portal_action_unwire("default")))

    var ids = List[String]()
    ids.append("rune-anon:3")
    ids.append("plain")
    ids.append("rune-id:x")
    ids.append("")
    for id in ids:
        var wire = portal_id_wire(id)
        print("id wire " + _hex(id) + " -> " + _hex(wire) + " unwire " + _hex(portal_id_unwire(wire)))

    # Anonymous ids (the counter starts at 1).
    var seq = Atomic[Int](1)
    var allocs = List[String]()
    allocs.append("")
    allocs.append("")
    allocs.append("x")
    allocs.append("rune-id:y")
    allocs.append("")
    for id in allocs:
        print("alloc " + _hex(id) + " -> " + _hex(portal_alloc_wire_id(id, seq)))

    # Themed icon names.
    var themed = List[String]()
    themed.append("dialog-information")
    themed.append("mail-unread-symbolic")
    themed.append("com.example.App")
    themed.append("")
    themed.append("-leading")
    themed.append(".hidden")
    themed.append("trailing.")
    themed.append("a..b")
    themed.append("a/b")
    themed.append("a b")
    themed.append("file:x")
    themed.append("photo.PNG")
    themed.append("tool.exe")
    for name in themed:
        print("themed " + _hex(name) + " = " + _b(is_valid_themed_icon_name(name)))

    # Freedesktop app icon resolution.
    print(_icon_line(Optional[String]("dialog-information"), None, False))
    print(_icon_line(Optional[String]("bad/name"), None, True))
    print(_icon_line(None, None, True))
    print(_icon_line(None, Optional[String]("mail-unread"), False))
    print(_icon_line(None, Optional[String]("/usr/share/x.png"), True))
    print(_icon_line(None, Optional[String]("/usr/share/x.png"), False))
    print(_icon_line(None, Optional[String]("relative/x.png"), True))
    print(_icon_line(None, Optional[String]("/a/../b.png"), True))
    print(_icon_line(None, Optional[String]("C:\\x.png"), True))
    print(_icon_line(None, Optional[String]("file:///tmp/a.png"), True))
    print(_icon_line(None, Optional[String]("file:///tmp/a%20b.png"), False))
    print(
        "icon file:///tmp/a%2Fb.png exists=true -> "
        + _hex(resolve_fdo_app_icon(None, Optional[String]("file:///tmp/a%2Fb.png"), _always_exists))
    )

    # Portal AddNotification payloads.
    var n = (
        Notification(String("id-1"), String("Title"))
        .body(String("Body"))
        .urgency(URGENCY_LOW)
        .action(String("open"), String("Open"))
        .action(String("app.quit"), String("Quit"))
        .group(String("mail"))
        .sound(True)
    )
    print("payload v2 " + _payload_str(portal_payload(n, 2)))
    var bare = Notification(String("x"), String("t"))
    print("payload v1 " + _payload_str(portal_payload(bare, 1)))
