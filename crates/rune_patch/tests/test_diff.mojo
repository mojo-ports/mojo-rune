# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-patch/src/diff.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true
from rune_patch.apply import SliceReader, patch
from rune_patch.diff import diff, diff_with_params, new_diff_params


def test_header_only_for_empty_new() raises:
    var old: List[UInt8] = [1, 2, 3]
    var empty = List[UInt8]()
    var d = diff(old, empty)
    assert_equal(len(d), 8)
    assert_equal(len(patch(old, d)), 0)


def test_identical_inputs_round_trip() raises:
    var old: List[UInt8] = [9, 8, 7, 6, 5]
    var d = diff(old, old)
    var back = patch(old, d)
    assert_equal(len(back), 5)
    for i in range(5):
        assert_equal(back[i], old[i])


def test_empty_old_round_trip() raises:
    var old = List[UInt8]()
    var new: List[UInt8] = [200, 1, 2, 3]
    var back = patch(old, diff(old, new))
    assert_equal(len(back), 4)
    assert_equal(back[0], UInt8(200))
    assert_equal(back[3], UInt8(3))


def test_chunked_round_trip_and_params() raises:
    var old = List[UInt8]()
    var new = List[UInt8]()
    for i in range(300):
        old.append(UInt8((i * 7) % 13))
        new.append(UInt8((i * 7 + (1 if i % 50 == 0 else 0)) % 13))
    var params = new_diff_params(2, True, 64)
    var back = patch(old, diff_with_params(old, new, params))
    assert_equal(len(back), len(new))
    for i in range(len(new)):
        assert_equal(back[i], new[i])
    var rejected = False
    try:
        _ = new_diff_params(0, False, 0)
    except:
        rejected = True
    assert_true(rejected)


def test_slice_reader_matches_patch() raises:
    var old: List[UInt8] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]
    var new: List[UInt8] = [1, 2, 9, 4, 5, 6, 7, 8, 9, 10, 11, 12]
    var wire = diff(old, new)
    var reader = SliceReader(wire.copy(), old.copy(), ~UInt64(0))
    var out = List[UInt8]()
    while True:
        var buf: List[UInt8] = [0, 0, 0]
        var n = reader.read(buf)
        if n == 0:
            break
        for i in range(n):
            out.append(buf[i])
    assert_equal(len(out), len(new))
    for i in range(len(new)):
        assert_equal(out[i], new[i])


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
