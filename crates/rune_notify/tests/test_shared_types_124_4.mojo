# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/interruptions.rs and
# linux_format.rs (shared items). Copyright (c) 2026 Anomaly, MIT License.
#
# Step 124.4 tests. Expected values are the Rust results for the same inputs, read from the
# upstream source. The golden diff is in golden/shared_types_124_4/.
from std.atomic import Atomic
from std.os import abort
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_notify.shared_types_124_4 import *
from rune_notify.model import Notification, DeliveredNotification, URGENCY_LOW, URGENCY_NORMAL, URGENCY_TIME_SENSITIVE, URGENCY_CRITICAL
from rune_notify.permission import PERMISSION_ALLOWED, PERMISSION_DENIED, PERMISSION_UNAVAILABLE
from rune_objc.block import block_invoke
from rune_objc.class_builder import ClassBuilder, register_once
from rune_objc.runtime.dispatch import send
from rune_objc.runtime.mod import NIL, as_fn, fn_addr, get_class


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()


def _never_exists(p: String) -> Bool:
    return False


def _always_exists(p: String) -> Bool:
    return True


def test_cache_encoding_round_trips() raises:
    assert_equal(Int(encode_cached_state(None)), 0)
    assert_equal(Int(encode_cached_state(Optional[Bool](False))), 1)
    assert_equal(Int(encode_cached_state(Optional[Bool](True))), 2)
    assert_false(decode_cached_state(0))
    assert_true(decode_cached_state(1).value() == False)
    assert_true(decode_cached_state(2).value() == True)
    assert_false(decode_cached_state(9))
    assert_equal(Int(encode_cached_state(decode_cached_state(1))), 1)
    assert_equal(Int(encode_cached_state(decode_cached_state(2))), 2)


def test_backend_status_permission_and_availability() raises:
    assert_equal(backend_permission(BACKEND_READY), PERMISSION_ALLOWED)
    assert_equal(backend_permission(BACKEND_DENIED), PERMISSION_DENIED)
    assert_equal(backend_permission(BACKEND_UNAVAILABLE), PERMISSION_UNAVAILABLE)
    assert_true(backend_is_available(BACKEND_READY))
    assert_false(backend_is_available(BACKEND_DENIED))
    assert_false(backend_is_available(BACKEND_UNAVAILABLE))


def test_apply_status_transition_reports_only_permission_changes() raises:
    var slot: Optional[Int] = None
    # Initial transition always reports.
    var first = apply_status_transition(slot, BACKEND_UNAVAILABLE)
    assert_true(first.value() == PERMISSION_UNAVAILABLE)
    # Same permission: nothing reported.
    assert_false(apply_status_transition(slot, BACKEND_UNAVAILABLE))
    # Changed permission: reported.
    var ready = apply_status_transition(slot, BACKEND_READY)
    assert_true(ready.value() == PERMISSION_ALLOWED)
    assert_true(slot.value() == BACKEND_READY)
    var denied = apply_status_transition(slot, BACKEND_DENIED)
    assert_true(denied.value() == PERMISSION_DENIED)


def test_classify_dbus_error_name() raises:
    assert_equal(classify_dbus_error_name("org.freedesktop.DBus.Error.AccessDenied"), DBUS_ACCESS_DENIED)
    assert_equal(
        classify_dbus_error_name("org.freedesktop.DBus.Error.InteractiveAuthorizationRequired"),
        DBUS_ACCESS_DENIED,
    )
    assert_equal(classify_dbus_error_name("org.freedesktop.portal.Error.NotAllowed"), DBUS_ACCESS_DENIED)
    assert_equal(
        classify_dbus_error_name("org.freedesktop.DBus.Error.ServiceUnknown"), DBUS_SERVICE_UNAVAILABLE
    )
    assert_equal(
        classify_dbus_error_name("org.freedesktop.DBus.Error.Spawn.ServiceNotFound"),
        DBUS_SERVICE_UNAVAILABLE,
    )
    assert_equal(classify_dbus_error_name("org.freedesktop.DBus.Error.Timeout"), DBUS_OTHER)
    assert_equal(classify_dbus_error_name(""), DBUS_OTHER)


def test_error_kind_to_status_and_portal_fallback() raises:
    assert_equal(status_from_error_kind(DBUS_ACCESS_DENIED), BACKEND_DENIED)
    assert_equal(status_from_error_kind(DBUS_SERVICE_UNAVAILABLE), BACKEND_UNAVAILABLE)
    assert_equal(status_from_error_kind(DBUS_OTHER), BACKEND_UNAVAILABLE)
    assert_equal(portal_probe_fallback(DBUS_ACCESS_DENIED), PORTAL_FALLBACK_REPORT_DENIED)
    assert_equal(portal_probe_fallback(DBUS_SERVICE_UNAVAILABLE), PORTAL_FALLBACK_TRY_FDO)
    assert_equal(portal_probe_fallback(DBUS_OTHER), PORTAL_FALLBACK_TRY_FDO)


def test_fdo_sound_and_urgency() raises:
    var low = fdo_sound_for(True, URGENCY_LOW)
    assert_true(low.suppress)
    var off = fdo_sound_for(False, URGENCY_NORMAL)
    assert_true(off.suppress)
    var on = fdo_sound_for(True, URGENCY_CRITICAL)
    assert_false(on.suppress)
    assert_true(on.name == FDO_SOUND_NAME)
    assert_equal(Int(fdo_urgency(URGENCY_LOW)), 0)
    assert_equal(Int(fdo_urgency(URGENCY_NORMAL)), 1)
    assert_equal(Int(fdo_urgency(URGENCY_TIME_SENSITIVE)), 2)
    assert_equal(Int(fdo_urgency(URGENCY_CRITICAL)), 2)


def test_portal_priority_sound_and_category() raises:
    assert_true(portal_priority(URGENCY_LOW) == "low")
    assert_true(portal_priority(URGENCY_NORMAL) == "normal")
    assert_true(portal_priority(URGENCY_TIME_SENSITIVE) == "high")
    assert_true(portal_priority(URGENCY_CRITICAL) == "urgent")
    # v1 portals get no sound key.
    assert_false(portal_sound_for(1, True, URGENCY_NORMAL))
    assert_true(portal_sound_for(2, True, URGENCY_NORMAL).value() == "default")
    assert_true(portal_sound_for(2, True, URGENCY_LOW).value() == "silent")
    assert_true(portal_sound_for(2, False, URGENCY_NORMAL).value() == "silent")
    assert_false(portal_category(1, Optional[String]("mail")))
    assert_true(portal_category(2, Optional[String]("mail")).value() == "mail")
    assert_false(portal_category(2, Optional[String]("")))
    assert_false(portal_category(2, None))


def test_portal_wire_ids_round_trip() raises:
    assert_true(portal_action_wire("default") == "rune.action.default")
    assert_true(portal_action_wire("app.quit") == "rune.action.app.quit")
    assert_true(portal_action_wire("reply") == "reply")
    assert_false(portal_action_unwire("default"))
    assert_true(portal_action_unwire("rune.action.default").value() == "default")
    assert_true(portal_action_unwire("reply").value() == "reply")
    assert_true(portal_action_unwire(portal_action_wire("app.quit")).value() == "app.quit")

    assert_true(portal_id_wire("rune-anon:3") == "rune-id:rune-anon:3")
    assert_true(portal_id_wire("plain") == "plain")
    assert_true(portal_id_unwire("rune-anon:3") == "")
    assert_true(portal_id_unwire("rune-id:rune-id:x") == "rune-id:x")
    assert_true(portal_id_unwire(portal_id_wire("rune-id:x")) == "rune-id:x")


def test_themed_icon_names() raises:
    assert_true(is_valid_themed_icon_name("dialog-information"))
    assert_true(is_valid_themed_icon_name("mail-unread-symbolic"))
    assert_true(is_valid_themed_icon_name("com.example.App"))
    assert_false(is_valid_themed_icon_name(""))
    assert_false(is_valid_themed_icon_name("-leading"))
    assert_false(is_valid_themed_icon_name(".hidden"))
    assert_false(is_valid_themed_icon_name("trailing."))
    assert_false(is_valid_themed_icon_name("a..b"))
    assert_false(is_valid_themed_icon_name("a/b"))
    assert_false(is_valid_themed_icon_name("a b"))
    assert_false(is_valid_themed_icon_name("file:x"))
    assert_false(is_valid_themed_icon_name("photo.PNG"))
    assert_false(is_valid_themed_icon_name("tool.exe"))


def test_resolve_fdo_app_icon() raises:
    assert_true(resolve_fdo_app_icon(Optional[String]("dialog-information"), None, _never_exists) == "dialog-information")
    assert_true(resolve_fdo_app_icon(Optional[String]("bad/name"), None, _always_exists) == "")
    assert_true(resolve_fdo_app_icon(None, None, _always_exists) == "")
    assert_true(resolve_fdo_app_icon(None, Optional[String]("mail-unread"), _never_exists) == "mail-unread")
    assert_true(resolve_fdo_app_icon(None, Optional[String]("/usr/share/x.png"), _always_exists) == "/usr/share/x.png")
    assert_true(resolve_fdo_app_icon(None, Optional[String]("/usr/share/x.png"), _never_exists) == "")
    assert_true(resolve_fdo_app_icon(None, Optional[String]("relative/x.png"), _always_exists) == "")
    assert_true(resolve_fdo_app_icon(None, Optional[String]("/a/../b.png"), _always_exists) == "")
    assert_true(resolve_fdo_app_icon(None, Optional[String]("C:\\x.png"), _always_exists) == "")
    assert_true(resolve_fdo_app_icon(None, Optional[String]("file:///tmp/a.png"), _always_exists) == "file:///tmp/a.png")
    assert_true(resolve_fdo_app_icon(None, Optional[String]("file:///tmp/a%20b.png"), _never_exists) == "file:///tmp/a%20b.png")
    assert_true(resolve_fdo_app_icon(None, Optional[String]("file:///tmp/a%2Fb.png"), _always_exists) == "")
    assert_true(resolve_fdo_app_icon(None, Optional[String]("file:///tmp/a.png"), _never_exists) == "")


def test_portal_payload_fields() raises:
    var n = (
        Notification(String("id-1"), String("Title"))
        .body(String("Body"))
        .urgency(URGENCY_LOW)
        .action(String("open"), String("Open"))
        .action(String("app.quit"), String("Quit"))
        .group(String("mail"))
        .sound(True)
    )
    var p = portal_payload(n, 2)
    assert_true(p.id == "id-1")
    assert_true(p.title == "Title")
    assert_true(p.body.value() == "Body")
    assert_true(p.priority == "low")
    assert_true(p.default_action == "default")
    assert_equal(len(p.buttons), 2)
    assert_true(p.buttons[0].label == "Open")
    assert_true(p.buttons[0].action == "open")
    assert_true(p.buttons[1].action == "rune.action.app.quit")
    assert_true(p.sound.value() == "silent")
    assert_true(p.category.value() == "mail")

    var v1 = portal_payload(Notification(String("x"), String("t")), 1)
    assert_false(v1.body)
    assert_false(v1.sound)
    assert_false(v1.category)
    assert_true(v1.priority == "normal")


def test_portal_alloc_wire_id() raises:
    var seq = Atomic[Int](1)
    assert_true(portal_alloc_wire_id("", seq) == "rune-anon:1")
    assert_true(portal_alloc_wire_id("", seq) == "rune-anon:2")
    assert_true(portal_alloc_wire_id("x", seq) == "x")
    assert_true(portal_alloc_wire_id("rune-id:y", seq) == "rune-id:rune-id:y")
    assert_true(portal_alloc_wire_id("", seq) == "rune-anon:3")


def _expect_empty(list: List[DeliveredNotification]):
    if len(list) != 0:
        abort("delivered_on: expected an empty list")


def _no_remove(ids: List[String]):
    abort("remove_group_on: nothing should be removed")


def test_delivered_on_nil_center_calls_back_empty() raises:
    delivered_on(NIL, _expect_empty)


def test_remove_group_on_nil_or_empty_group_is_noop() raises:
    remove_group_on(NIL, "grp", _no_remove)
    var cls = get_class("NSObject")
    var obj = send[Int](send[Int](cls, "alloc"), "init")
    # An NSObject answers neither query selector, so nothing is sent or removed.
    remove_group_on(obj, "grp", _no_remove)
    remove_group_on(obj, "", _no_remove)


def _fake_center_imp(self_: Int, cmd: Int, block: Int) abi("C"):
    # Completion handler with an empty NSArray, as a real center would call it.
    var arr = send[Int](get_class("NSArray"), "array")
    var invoke = as_fn[def(Int, Int) thin abi("C") -> None](block_invoke(block))
    invoke(block, arr)


def _configure_fake_center(mut cb: ClassBuilder):
    var imp: def(Int, Int, Int) thin abi("C") -> None = _fake_center_imp
    _ = cb.add_method("getDeliveredNotificationsWithCompletionHandler:", fn_addr(imp), "v@:@")
    _ = cb.add_method("getPendingNotificationRequestsWithCompletionHandler:", fn_addr(imp), "v@:@")


def test_delivered_and_remove_through_fake_center() raises:
    var cls = register_once(get_class("NSObject"), "RuneNotify124FakeCenter", _configure_fake_center)
    var center = send[Int](send[Int](cls, "alloc"), "init")
    delivered_on(center, _expect_empty)
    remove_group_on(center, "grp", _no_remove)
