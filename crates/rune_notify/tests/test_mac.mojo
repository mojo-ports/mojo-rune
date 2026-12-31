# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Step 124.6 unit tests for mac/mod.mojo. Ported from tests.rs (mac/tests.rs):
# - macos_auth_options_include_sound_only_when_requested: ported.
# - configure_content_sets_thread_identifier_and_interruption_level: ported.
# - the other mac tests (click delegate, permission callbacks, post callbacks, delivered): not
#   ported. They need ObjC delegate classes and blocks, and some run callbacks on threads.
from std.testing import assert_equal, assert_true, TestSuite
from rune_notify.mac import auth_options, configure_content, AUTH_OPTIONS, AUTH_SOUND, load_user_notifications
from rune_notify.model import Notification, URGENCY_TIME_SENSITIVE, un_interruption_level
from rune_objc.runtime.dispatch import send
from rune_objc.runtime.mod import NIL, Id, get_class, ns_string_value, pool_pop, pool_push, responds_to_selector


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()


def test_macos_auth_options_include_sound_only_when_requested() raises:
    comptime UN_AUTH_BADGE: Int = 1 << 0
    comptime UN_AUTH_SOUND: Int = 1 << 1
    comptime UN_AUTH_ALERT: Int = 1 << 2
    assert_equal(auth_options(False), UN_AUTH_BADGE | UN_AUTH_ALERT)
    assert_equal(auth_options(True), UN_AUTH_BADGE | UN_AUTH_ALERT | UN_AUTH_SOUND)
    assert_equal(AUTH_OPTIONS | AUTH_SOUND, auth_options(True))


def test_configure_content_sets_thread_identifier_and_interruption_level() raises:
    load_user_notifications()
    var note = Notification("n-grp", "Build ready").body("All green").group("repo:rune").urgency(URGENCY_TIME_SENSITIVE)
    var pool = pool_push()
    var content = send[Id](send[Id](get_class("UNMutableNotificationContent"), "alloc"), "init")
    assert_true(content != NIL)
    configure_content(content, note)
    assert_equal(ns_string_value(send[Id](content, "title")).value(), "Build ready")
    assert_equal(ns_string_value(send[Id](content, "body")).value(), "All green")
    assert_equal(ns_string_value(send[Id](content, "threadIdentifier")).value(), "repo:rune")
    if responds_to_selector(content, "interruptionLevel"):
        assert_equal(send[Int](content, "interruptionLevel"), un_interruption_level(URGENCY_TIME_SENSITIVE))
    pool_pop(pool)
