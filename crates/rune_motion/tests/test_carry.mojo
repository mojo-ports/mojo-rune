# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/carry.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_equal, TestSuite
from rune_motion.carry import Carry


def test_each_item_is_reported_by_exactly_one_frame() raises:
    var c = Carry[Int]()
    c.push(1)
    c.begin()
    c.push(2)
    c.end()
    assert_equal(c.len(), 2)
    assert_equal(c.items[0], 1)
    assert_equal(c.items[1], 2)
    c.push(3)
    assert_equal(c.len(), 3)
    assert_equal(c.items[2], 3)
    c.begin()
    assert_equal(c.len(), 1)
    assert_equal(c.items[0], 3)
    c.end()
    c.begin()
    c.end()
    assert_true(c.len() == 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
