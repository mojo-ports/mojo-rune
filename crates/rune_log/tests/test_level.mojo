# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-log/src/level.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false
from rune_log.level import Level, LevelFilter


def test_level_round_trip() raises:
    assert_equal(Level.from_str("wArN").as_str(), "WARN")
    assert_equal(Level.Debug.to_level_filter().as_str(), "DEBUG")
    assert_equal(LevelFilter.from_str("INFO").to_level().value().as_str(), "INFO")
    assert_false(Bool(LevelFilter.Off.to_level()))
    assert_equal(Level.max().as_str(), "TRACE")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
