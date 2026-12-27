# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-knobs/src/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.math import inf, nan
from std.memory import bitcast
from std.testing import TestSuite, assert_equal
from rune_knobs.knob import Knob

def test_clamp() raises:
    var k = Knob.new("shift", 5.0, 2.0, 3.0)
    assert_equal(k.clamp(4.0), 5.0)
    k.min = nan[DType.float32]()
    assert_equal(k.clamp(4.0), 2.0)
    k.min = 0.0
    assert_equal(k.clamp(nan[DType.float32]()), 0.0)
    k.step = 0.5
    assert_equal(k.clamp(1.25), 1.5)
    k.min = -inf[DType.float32]()
    k.max = inf[DType.float32]()
    assert_equal(k.clamp(6.0), 6.0)

def test_choice_index_and_value() raises:
    var labels: List[String] = ["low", "mid", "high"]
    var k = Knob.choice("shift", labels^, 0)
    k.min = 10.0
    k.max = 12.0
    assert_equal(k.choice_index(10.5), 1)
    assert_equal(k.choice_index(99.0), 2)
    assert_equal(k.choice_index(inf[DType.float32]()), 0)
    assert_equal(k.choice_value(4), 12.0)

def test_clamp_preserves_signed_zero() raises:
    var k = Knob.new("shift", -1.0, -0.0, 0.0)
    assert_equal(bitcast[DType.uint32](k.clamp(0.0)), UInt32(0))
    assert_equal(bitcast[DType.uint32](k.clamp(1.0)), UInt32(0x80000000))

def test_choice_index_immediately_below_half() raises:
    var labels: List[String] = ["low", "high"]
    var k = Knob.choice("shift", labels^, 0)
    k.min = bitcast[DType.float32](UInt32(0x24800000)) # 2^-54
    assert_equal(k.choice_index(0.5), 0)

def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
