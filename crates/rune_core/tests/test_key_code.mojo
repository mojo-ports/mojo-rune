# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/key_code.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Upstream has no tests for key_code; these check ordering and the variant count.
from std.testing import assert_true, assert_equal, TestSuite
from rune_core.key_code import KeyCode


def test_declaration_order_is_ord() raises:
    assert_true(KeyCode.Backquote < KeyCode.Backslash)
    assert_true(KeyCode.KeyA < KeyCode.KeyZ)
    assert_true(KeyCode.F1 < KeyCode.F35)
    assert_true(KeyCode.F35 >= KeyCode.F35)
    assert_equal(KeyCode.Backquote.ordinal(), 0)
    assert_equal(KeyCode.F35.ordinal(), KeyCode.COUNT - 1)


def test_count() raises:
    assert_equal(KeyCode.COUNT, 194)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
