# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/virtual_list/extent_index/gens_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Upstream tests for `el/virtual_list/extent_index/gens`, ported onto `LeafGens` helpers.

`assert_eq!` on `LeafGens` becomes `leaf_gens_equal` (Mojo union has no derived equality).
`heap_bytes` is checked only for zero, which matches Rust for `Uniform` payloads.
"""
from std.testing import TestSuite, assert_true

from rune_el.el.virtual_list.extent_index.gens import (
    LeafGens,
    leaf_gens_append_from,
    leaf_gens_equal,
    leaf_gens_heap_bytes,
)


def _assert_gens(actual: LeafGens, expected: LeafGens) raises:
    assert_true(leaf_gens_equal(actual, expected), "LeafGens mismatch")


def _mixed(var v: List[UInt32]) -> LeafGens:
    return LeafGens.Mixed(v^)


def test_append_from_empty_skip_first_collapses_uniform_tail_without_shifting() raises:
    var dst = LeafGens.Uniform(0)
    leaf_gens_append_from(dst, 0, _mixed([1, 7, 7, 7]), 4, True)
    _assert_gens(dst, LeafGens.Uniform(7))
    assert_true(leaf_gens_heap_bytes(dst) == 0)

    var dst_two = LeafGens.Uniform(0)
    leaf_gens_append_from(dst_two, 0, _mixed([1, 9]), 2, True)
    _assert_gens(dst_two, LeafGens.Uniform(9))
    assert_true(leaf_gens_heap_bytes(dst_two) == 0)

    var dst_mixed = LeafGens.Uniform(0)
    leaf_gens_append_from(dst_mixed, 0, _mixed([1, 7, 8, 7]), 4, True)
    _assert_gens(dst_mixed, _mixed([7, 8, 7]))

    var dst_uniform = LeafGens.Uniform(0)
    leaf_gens_append_from(dst_uniform, 0, LeafGens.Uniform(12), 5, True)
    _assert_gens(dst_uniform, LeafGens.Uniform(12))


def test_append_from_empty_handles_short_and_non_skipped_inputs() raises:
    var unchanged_one = LeafGens.Uniform(99)
    leaf_gens_append_from(unchanged_one, 0, _mixed([5]), 1, True)
    _assert_gens(unchanged_one, LeafGens.Uniform(99))

    var unchanged_empty = LeafGens.Uniform(99)
    leaf_gens_append_from(unchanged_empty, 0, _mixed([]), 0, True)
    _assert_gens(unchanged_empty, LeafGens.Uniform(99))

    # Guard against mismatched callers passing `v.len() <= 1` while `other_len > 1`.
    var short_empty = LeafGens.Uniform(99)
    leaf_gens_append_from(short_empty, 0, _mixed([]), 2, True)
    _assert_gens(short_empty, _mixed([]))

    var short_one = LeafGens.Uniform(99)
    leaf_gens_append_from(short_one, 0, _mixed([5]), 2, True)
    _assert_gens(short_one, _mixed([]))

    var keep_uniform = LeafGens.Uniform(0)
    leaf_gens_append_from(keep_uniform, 0, _mixed([4, 4, 4]), 3, False)
    _assert_gens(keep_uniform, LeafGens.Uniform(4))

    var keep_mixed = LeafGens.Uniform(0)
    leaf_gens_append_from(keep_mixed, 0, _mixed([4, 5]), 2, False)
    _assert_gens(keep_mixed, _mixed([4, 5]))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
