# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Step 124.5 unit tests for the pure part of permission.mojo. Ported from tests.rs:
# - permission_is_allowed_covers_allowed_and_provisional: ported.
# - permission_options_default_silent_const_and_toggleable: ported.
# - un_authorization_status_maps_to_permission: ported.
# - unavailable_process_reports_unavailable_permission: not ported. It calls `permission` and
#   `request_permission` with callbacks over a channel, which needs threads and platform FFI.
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_notify.permission import *


def test_permission_is_allowed_covers_allowed_and_provisional() raises:
    assert_true(permission_is_allowed(PERMISSION_ALLOWED))
    assert_true(permission_is_allowed(PERMISSION_PROVISIONAL))
    assert_false(permission_is_allowed(PERMISSION_NOT_DETERMINED))
    assert_false(permission_is_allowed(PERMISSION_DENIED))
    assert_false(permission_is_allowed(PERMISSION_UNAVAILABLE))


def test_permission_options_default_silent_and_toggleable() raises:
    var default_new = PermissionOptions()
    var with_sound = PermissionOptions().sound(True)
    var silenced = PermissionOptions().sound(True).sound(False)

    assert_false(default_new.has_sound())
    assert_true(with_sound.has_sound())
    assert_false(silenced.has_sound())
    assert_true(silenced == default_new)
    assert_true(with_sound != default_new)


def test_un_authorization_status_maps_to_permission() raises:
    assert_equal(permission_from_un_authorization_status(0), PERMISSION_NOT_DETERMINED)
    assert_equal(permission_from_un_authorization_status(1), PERMISSION_DENIED)
    assert_equal(permission_from_un_authorization_status(2), PERMISSION_ALLOWED)
    assert_equal(permission_from_un_authorization_status(3), PERMISSION_PROVISIONAL)
    assert_equal(permission_from_un_authorization_status(4), PERMISSION_ALLOWED)
    assert_equal(permission_from_un_authorization_status(-1), PERMISSION_UNAVAILABLE)
    assert_equal(permission_from_un_authorization_status(99), PERMISSION_UNAVAILABLE)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
