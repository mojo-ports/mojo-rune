# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/layout/tables.rs (tests) and kern.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_true, TestSuite
from rune_font.view import View
from rune_font.otl import coverage_index, class_def
from rune_font.kern import Kern, sat_add_i16


def b(*v: Int) -> List[UInt8]:
    var o = List[UInt8]()
    for x in v:
        o.append(UInt8(x))
    return o^


def cov(d: List[UInt8], gid: Int) -> Int:
    var r = coverage_index(d, View.whole(d), UInt16(gid))
    if r:
        return r.value()
    return -1


def test_coverage_and_class_def_boundaries() raises:
    var e = List[UInt8]()
    assert_equal(cov(e, 0), -1)
    assert_equal(cov(b(0, 1, 0, 0), 0), -1)
    assert_equal(cov(b(0, 1, 0, 1, 0, 5), 4), -1)
    assert_equal(cov(b(0, 1, 0, 1, 0, 5), 5), 0)
    assert_equal(cov(b(0, 1, 0, 1, 0, 5), 6), -1)
    var c1 = b(0, 1, 0, 3, 0, 2, 0, 10, 0xFF, 0xFF)
    assert_equal(cov(c1, 1), -1)
    assert_equal(cov(c1, 2), 0)
    assert_equal(cov(c1, 5), -1)
    assert_equal(cov(c1, 10), 1)
    assert_equal(cov(c1, 65535), 2)
    assert_equal(cov(b(0, 1, 0, 2, 0, 9, 0, 1), 5), -1)
    assert_equal(cov(b(0, 2, 0, 0), 0), -1)
    var c2 = b(0, 2, 0, 1, 0, 10, 0, 12, 0xFF, 0xFF)
    assert_equal(cov(c2, 9), -1)
    assert_equal(cov(c2, 12), 65537)
    assert_equal(cov(c2, 13), -1)
    assert_equal(cov(b(0, 2, 0, 1, 0, 9, 0, 3, 0, 0), 5), -1)

    assert_equal(Int(class_def(e, View.whole(e), 0)), 0)
    var f1 = b(0, 1, 0, 5, 0, 3, 0, 7, 0)
    assert_equal(Int(class_def(f1, View.whole(f1), 5)), 7)
    assert_equal(Int(class_def(f1, View.whole(f1), 6)), 0)
    var cd2 = b(0, 2, 0, 2, 0, 2, 0, 4, 0, 3, 0, 20, 0xFF, 0xFF, 0, 9)
    var w = View.whole(cd2)
    assert_equal(Int(class_def(cd2, w, 1)), 0)
    assert_equal(Int(class_def(cd2, w, 2)), 3)
    assert_equal(Int(class_def(cd2, w, 10)), 0)
    assert_equal(Int(class_def(cd2, w, 65535)), 9)


def test_legacy_kern_format0_override_and_saturation() raises:
    # MS format: version 0, 2 subtables: (1,2)=30000 ; (1,2)=30000 -> saturates to 32767.
    var d = List[UInt8]()
    d += b(0, 0, 0, 2)
    for _ in range(2):
        d += b(0, 0, 0, 20, 0, 1)  # version, length=6+8+6, coverage horizontal
        d += b(0, 1, 0, 0, 0, 0, 0, 0)  # nPairs=1 + search params
        d += b(0, 1, 0, 2, 0x75, 0x30)
    var k = Kern(d^)
    assert_equal(Int(k.pair_value(1, 2)), 32767)
    assert_equal(Int(k.pair_value(2, 1)), 0)
    assert_equal(Int(sat_add_i16(-30000, -30000)), -32768)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
