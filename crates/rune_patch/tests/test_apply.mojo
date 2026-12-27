# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-patch/src/patch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true
from rune_patch.apply import patch, patch_into_with_limit


def test_add_copy_and_backward_seek() raises:
    var old: List[UInt8] = [255, 10]
    var wire: List[UInt8] = [223, 177, 0, 0, 0, 16, 0, 0, 2, 2, 0, 1, 42, 3, 1, 0, 0, 0]
    var result = patch(old, wire)
    assert_equal(len(result), 4)
    assert_equal(result[0], UInt8(1))
    assert_equal(result[1], UInt8(10))
    assert_equal(result[2], UInt8(42))
    assert_equal(result[3], UInt8(255))


def test_limit_and_truncation_roll_back_append() raises:
    var old: List[UInt8] = []
    var wire: List[UInt8] = [223, 177, 0, 0, 0, 16, 0, 0, 0, 1, 42, 0]
    var out: List[UInt8] = [99]
    assert_equal(patch_into_with_limit(old, wire, out, 1), 1)
    var rejected = False
    try:
        _ = patch_into_with_limit(old, wire, out, 0)
    except:
        rejected = True
    assert_true(rejected)
    _ = wire.pop()
    rejected = False
    try:
        _ = patch_into_with_limit(old, wire, out, 1)
    except:
        rejected = True
    assert_true(rejected)
    assert_equal(len(out), 2)
    assert_equal(out[0], UInt8(99))
    assert_equal(out[1], UInt8(42))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
