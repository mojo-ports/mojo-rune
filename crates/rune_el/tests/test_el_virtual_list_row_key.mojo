# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/virtual_list/row_key.rs (inline tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Upstream inline test for `el/virtual_list/row_key`, ported onto `RowKey`.

Rust `assert_eq!(rk, rk.clone())` becomes `==` on `RowKey`. The Rust `ptr_eq` check on a
cloned spilled key is `ArcPointer` identity, so it holds only for spilled keys.
"""
from std.testing import TestSuite, assert_true, assert_false

from rune_el.el.virtual_list.row_key import INLINE_CAP, RowKey


def _pattern(n: Int, flip_at: Int) -> String:
    """ASCII pattern `a..z` repeated to `n` bytes, with byte `flip_at` xor-ed by 1 when set."""
    var out = String()
    for i in range(n):
        var code = 97 + i % 26
        if i == flip_at:
            code = code ^ 1
        out += chr(code)
    return out


def test_eq_str_and_eq_cover_short_inline_cold_and_spilled_lengths() raises:
    var lengths = List[Int]()
    lengths.append(0)
    lengths.append(1)
    lengths.append(7)
    lengths.append(8)
    lengths.append(16)
    lengths.append(17)
    lengths.append(INLINE_CAP)
    lengths.append(INLINE_CAP + 1)
    lengths.append(64)
    for n in lengths:
        var s = _pattern(n, -1)
        var rk = RowKey(s)
        assert_true(rk.is_inline() == (n <= INLINE_CAP))
        assert_true(rk.eq_str(s))
        assert_true(rk == RowKey(s))
        var cloned = rk.copy()
        assert_true(rk == cloned)
        assert_true(rk.ptr_eq(cloned) == (n > INLINE_CAP))
        assert_false(rk.ptr_eq(RowKey(s)))

        var longer = s + "!"
        assert_false(rk.eq_str(longer))
        assert_false(rk == RowKey(longer))
        if n > 0:
            var shorter = _pattern(n - 1, -1)
            assert_false(rk.eq_str(shorter))
            assert_false(rk == RowKey(shorter))
            for pos in [0, n // 2, n - 1]:
                var diff = _pattern(n, pos)
                assert_false(rk.eq_str(diff))
                assert_false(rk == RowKey(diff))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
