# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/interruptions_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Port status: 5 of 5 upstream tests ported.
# - windows_quns_classification: ported.
# - android_interruption_filter_classification_and_api_gate: ported.
# - linux_inhibited_mapping_cache_and_properties_changed: ported.
# - apple_focus_status_classification: ported.
# - interruptions_allowed_returns_none_in_headless_tests: ported as the headless gate only;
#   the platform reader is passed in as `system`.
from std.testing import assert_true, assert_equal, TestSuite
from rune_core.headless import HeadlessState
from rune_notify.interruptions import *
from rune_notify.settings import NotifySettingsState


def opt_is(o: Optional[Bool], expected: Int) -> Bool:
    """`expected`: -1 for None, 0 for Some(False), 1 for Some(True)."""
    if expected < 0:
        return not o
    if not o:
        return False
    return o.value() == (expected == 1)


def test_windows_quns_classification() raises:
    assert_equal(QUNS_NOT_PRESENT, 1)
    assert_equal(QUNS_BUSY, 2)
    assert_equal(QUNS_RUNNING_D3D_FULL_SCREEN, 3)
    assert_equal(QUNS_PRESENTATION_MODE, 4)
    assert_equal(QUNS_ACCEPTS_NOTIFICATIONS, 5)
    assert_equal(QUNS_QUIET_TIME, 6)
    assert_equal(QUNS_APP, 7)

    # S_OK (0) and S_FALSE (1) are both non-negative success HRESULTs.
    assert_true(opt_is(from_windows_notification_state(0, QUNS_ACCEPTS_NOTIFICATIONS), 1))
    assert_true(opt_is(from_windows_notification_state(1, QUNS_ACCEPTS_NOTIFICATIONS), 1))

    var suppressed = List[Int]()
    suppressed.append(QUNS_NOT_PRESENT)
    suppressed.append(QUNS_BUSY)
    suppressed.append(QUNS_RUNNING_D3D_FULL_SCREEN)
    suppressed.append(QUNS_PRESENTATION_MODE)
    suppressed.append(QUNS_QUIET_TIME)
    suppressed.append(QUNS_APP)
    for s in suppressed:
        assert_true(opt_is(from_windows_notification_state(0, s), 0))

    # Any failed HRESULT returns None regardless of the output value. E_FAIL as i32.
    var e_fail = -2147467259
    assert_true(opt_is(from_windows_notification_state(-1, QUNS_ACCEPTS_NOTIFICATIONS), -1))
    assert_true(opt_is(from_windows_notification_state(e_fail, QUNS_ACCEPTS_NOTIFICATIONS), -1))
    assert_true(opt_is(from_windows_notification_state(e_fail, QUNS_QUIET_TIME), -1))

    # Unrecognized enum values return None.
    var unknown = List[Int]()
    unknown.append(-2147483648)
    unknown.append(-1)
    unknown.append(0)
    unknown.append(8)
    unknown.append(99)
    unknown.append(2147483647)
    for u in unknown:
        assert_true(opt_is(from_windows_notification_state(0, u), -1))


def test_android_interruption_filter_classification_and_api_gate() raises:
    assert_true(not supports_android_interruption_filter(0))
    assert_true(not supports_android_interruption_filter(21))
    assert_true(not supports_android_interruption_filter(22))
    assert_true(supports_android_interruption_filter(23))
    assert_true(supports_android_interruption_filter(33))
    assert_true(supports_android_interruption_filter(35))

    assert_equal(INTERRUPTION_FILTER_UNKNOWN, 0)
    assert_equal(INTERRUPTION_FILTER_ALL, 1)
    assert_equal(INTERRUPTION_FILTER_PRIORITY, 2)
    assert_equal(INTERRUPTION_FILTER_NONE, 3)
    assert_equal(INTERRUPTION_FILTER_ALARMS, 4)

    assert_true(opt_is(from_android_interruption_filter(INTERRUPTION_FILTER_ALL), 1))
    assert_true(opt_is(from_android_interruption_filter(INTERRUPTION_FILTER_PRIORITY), 0))
    assert_true(opt_is(from_android_interruption_filter(INTERRUPTION_FILTER_NONE), 0))
    assert_true(opt_is(from_android_interruption_filter(INTERRUPTION_FILTER_ALARMS), 0))
    assert_true(opt_is(from_android_interruption_filter(INTERRUPTION_FILTER_UNKNOWN), -1))

    var unknown = List[Int]()
    unknown.append(-2147483648)
    unknown.append(-1)
    unknown.append(5)
    unknown.append(42)
    unknown.append(2147483647)
    for u in unknown:
        assert_true(opt_is(from_android_interruption_filter(u), -1))


def test_linux_inhibited_mapping_cache_and_properties_changed() raises:
    assert_true(opt_is(from_linux_inhibited(False), 1))
    assert_true(opt_is(from_linux_inhibited(True), 0))

    # Round trip for None, Some(false), Some(true).
    assert_true(opt_is(decode_cached_state(encode_cached_state(None)), -1))
    assert_true(opt_is(decode_cached_state(encode_cached_state(Optional[Bool](False))), 0))
    assert_true(opt_is(decode_cached_state(encode_cached_state(Optional[Bool](True))), 1))
    assert_true(opt_is(decode_cached_state(0), -1))
    assert_true(opt_is(decode_cached_state(3), -1))
    assert_true(opt_is(decode_cached_state(255), -1))

    var inv_hit = List[String]()
    inv_hit.append(String(FDO_INHIBITED_PROP))
    var inv_other = List[String]()
    inv_other.append(String("ServerVersion"))
    var empty = List[String]()

    var r = classify_linux_inhibited_change(
        String(FDO_NOTIFICATIONS_IFACE), Optional[Bool](True), empty
    )
    assert_equal(r.kind, LINUX_UPDATE_SET)
    assert_true(r.value)
    r = classify_linux_inhibited_change(
        String(FDO_NOTIFICATIONS_IFACE), Optional[Bool](False), empty
    )
    assert_equal(r.kind, LINUX_UPDATE_SET)
    assert_true(not r.value)
    # Explicit value in `changed` takes precedence over `invalidated`.
    r = classify_linux_inhibited_change(
        String(FDO_NOTIFICATIONS_IFACE), Optional[Bool](True), inv_hit
    )
    assert_equal(r.kind, LINUX_UPDATE_SET)
    assert_true(r.value)
    r = classify_linux_inhibited_change(String(FDO_NOTIFICATIONS_IFACE), None, inv_hit)
    assert_equal(r.kind, LINUX_UPDATE_INVALIDATED)
    r = classify_linux_inhibited_change(String(FDO_NOTIFICATIONS_IFACE), None, inv_other)
    assert_equal(r.kind, LINUX_UPDATE_UNCHANGED)
    r = classify_linux_inhibited_change(String(FDO_NOTIFICATIONS_IFACE), None, empty)
    assert_equal(r.kind, LINUX_UPDATE_UNCHANGED)
    # Signals for other interfaces are ignored.
    r = classify_linux_inhibited_change(String("org.freedesktop.DBus"), Optional[Bool](True), inv_hit)
    assert_equal(r.kind, LINUX_UPDATE_UNCHANGED)


def test_apple_focus_status_classification() raises:
    assert_true(not apple_focus_authorized(APPLE_FOCUS_NOT_DETERMINED))
    assert_true(not apple_focus_authorized(APPLE_FOCUS_RESTRICTED))
    assert_true(not apple_focus_authorized(APPLE_FOCUS_DENIED))
    assert_true(apple_focus_authorized(APPLE_FOCUS_AUTHORIZED))
    assert_true(not apple_focus_authorized(-1))
    assert_true(not apple_focus_authorized(4))

    assert_true(opt_is(from_apple_focus_status(APPLE_FOCUS_AUTHORIZED, Optional[Bool](False)), 1))
    assert_true(opt_is(from_apple_focus_status(APPLE_FOCUS_AUTHORIZED, Optional[Bool](True)), 0))
    assert_true(opt_is(from_apple_focus_status(APPLE_FOCUS_AUTHORIZED, None), -1))

    var statuses = List[Int]()
    statuses.append(APPLE_FOCUS_NOT_DETERMINED)
    statuses.append(APPLE_FOCUS_RESTRICTED)
    statuses.append(APPLE_FOCUS_DENIED)
    statuses.append(-1)
    statuses.append(4)
    statuses.append(9223372036854775807)
    for s in statuses:
        assert_true(opt_is(from_apple_focus_status(s, Optional[Bool](False)), -1))
        assert_true(opt_is(from_apple_focus_status(s, Optional[Bool](True)), -1))
        assert_true(opt_is(from_apple_focus_status(s, None), -1))


def test_interruptions_allowed_returns_none_in_headless_tests() raises:
    var settings = NotifySettingsState()
    settings.set_headless(True)
    var core = HeadlessState()
    # Headless: None even when the platform reader would report a value.
    assert_true(opt_is(interruptions_allowed(settings, core, Optional[Bool](True)), -1))
    assert_true(opt_is(interruptions_allowed(settings, core, Optional[Bool](False)), -1))
    assert_true(opt_is(interruptions_allowed(settings, core, None), -1))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
