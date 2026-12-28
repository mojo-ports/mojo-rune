# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-wgsl/src/check/eval.rs (shared-type tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, TestSuite
from rune_wgsl.check.shared_types_103_3 import MAX_CHECK_DEPTH


def test_max_check_depth() raises:
    assert_equal(Int(MAX_CHECK_DEPTH), 256)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
