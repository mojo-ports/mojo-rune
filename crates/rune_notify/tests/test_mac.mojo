# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Step 124.6 unit tests for the pure part of mac/mod.mojo. Ported from tests.rs:
# - macos_auth_options_include_sound_only_when_requested: ported.
# - the other mac tests (click delegate, permission callbacks, post callbacks): not ported. They
#   need ObjC blocks and delegate classes through rune_objc, and some run callbacks on threads.
from std.testing import assert_equal, TestSuite
from rune_notify.mac import auth_options, AUTH_OPTIONS, AUTH_SOUND


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()


def test_macos_auth_options_include_sound_only_when_requested() raises:
    comptime UN_AUTH_BADGE: Int = 1 << 0
    comptime UN_AUTH_SOUND: Int = 1 << 1
    comptime UN_AUTH_ALERT: Int = 1 << 2
    assert_equal(auth_options(False), UN_AUTH_BADGE | UN_AUTH_ALERT)
    assert_equal(auth_options(True), UN_AUTH_BADGE | UN_AUTH_ALERT | UN_AUTH_SOUND)
    assert_equal(AUTH_OPTIONS | AUTH_SOUND, auth_options(True))
