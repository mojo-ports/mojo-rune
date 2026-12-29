# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/secret_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from std.memory import Pointer
from rune_edit.secret import SecretString


def test_secret_string_borrows_utf8_and_redacts_repr() raises:
    var secret = SecretString("pássword🔐")
    assert_true(secret.expose_secret() == "pássword🔐")
    assert_equal(secret.byte_length(), 13)
    assert_equal(secret.char_count(), 9)
    var debug = secret.__repr__()
    assert_false("pássword" in debug)
    assert_equal(debug, "SecretString(***)")


def test_secret_equality_replace_and_truncate() raises:
    var left = SecretString("token")
    var same = SecretString("token")
    var other = SecretString("taken")
    assert_true(left.ct_eq(same))
    assert_true(left.ct_eq_str("token"))
    assert_false(left.ct_eq(other))

    left.replace("new key")
    assert_true(left.expose_secret() == "new key")
    assert_true(left.truncate(3))
    assert_true(left.expose_secret() == "new")
    left.replace("aö")
    assert_false(left.truncate(2))


def test_replace_range_uses_utf8_boundaries_and_clear_wipes() raises:
    var secret = SecretString("aé🔐z")
    assert_false(secret.replace_range(2, 3, "x"))
    assert_true(secret.replace_range(1, 3, "ö"))
    assert_true(secret.expose_secret() == "aö🔐z")
    secret.clear()
    assert_true(secret.is_empty())
    assert_equal(secret.byte_length(), 0)


def test_secret_buffer_reuses_capacity_and_moves_without_copying() raises:
    var secret = SecretString("abc")
    var initial_capacity = secret.capacity()
    secret.replace_str("xy")
    assert_equal(secret.capacity(), initial_capacity)
    assert_true(secret.expose_secret() == "xy")
    secret.push_str("🔐")
    assert_true(secret.expose_secret() == "xy🔐")
    var moved = secret.take()
    assert_true(secret.is_empty())
    assert_true(moved.expose_secret() == "xy🔐")
    moved.clear_and_shrink()
    assert_equal(moved.capacity(), 0)


def test_clear_zeros_spare_capacity_bytes() raises:
    var secret = SecretString("abc")
    secret.push_str("def")
    var capacity = secret.capacity()
    assert_equal(capacity, 6)
    secret.clear()
    var allocation = Pointer[UInt8, MutAnyOrigin](
        unsafe_from_address=Int(secret._bytes.unsafe_ptr())
    )
    for i in range(capacity):
        assert_equal(allocation.unsafe_offset(i)[], UInt8(0))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
