# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/color/brush_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.memory import bitcast
from std.testing import assert_equal, assert_true, TestSuite
from rune_font.color.brush import sort_stops, tan_pi
from rune_font.color.paint import ColorStop


def stop(off: Float32, pal: UInt16) -> ColorStop:
    return ColorStop(off, pal, 1.0)


def test_sort_stops_is_stable_and_treats_signed_zeros_as_equal() raises:
    var small = List[ColorStop]()
    small.append(stop(0.5, 0))
    small.append(stop(-0.0, 1))
    small.append(stop(0.0, 2))
    small.append(stop(-0.0, 3))
    small.append(stop(0.5, 4))
    small.append(stop(-0.25, 5))
    small.append(stop(0.0, 6))
    small.append(stop(-0.25, 7))
    sort_stops(small)
    var ids = List[UInt16]()
    for s in small:
        ids.append(s.palette_index)
    var want: List[UInt16] = [5, 7, 1, 2, 3, 6, 0, 4]
    for i in range(len(want)):
        assert_equal(ids[i], want[i])
    # Zero bits in positions 2..6 keep their original (signed) values in stable order.
    assert_equal(UInt32(small[2].stop_offset.to_bits()), UInt32(Float32(-0.0).to_bits()))
    assert_equal(UInt32(small[3].stop_offset.to_bits()), UInt32(Float32(0.0).to_bits()))
    assert_equal(UInt32(small[4].stop_offset.to_bits()), UInt32(Float32(-0.0).to_bits()))
    assert_equal(UInt32(small[5].stop_offset.to_bits()), UInt32(Float32(0.0).to_bits()))


def test_tan_pi_pole_and_zero() raises:
    assert_equal(tan_pi(0.5), 0.0)
    assert_equal(tan_pi(-0.5), 0.0)
    var near_pole = bitcast[DType.float32](UInt32(Float32(0.5).to_bits()) - 1)
    var d = tan_pi(near_pole) - 10_680_707.0
    if d < 0.0:
        d = -d
    assert_true(d < 16.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
