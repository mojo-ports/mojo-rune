# Ported from Rune (https://github.com/anomalyco/rune), crates/procwatch/tests/no_allocator.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""A binary without procwatch::alloc::Counting installed: counters are unknown."""
from std.testing import TestSuite, assert_equal, assert_true
from procwatch.alloc.mod import thread_allocations, thread_allocated_bytes, thread_dealloc_bytes, thread_traffic, live_bytes, heap


def test_counters_are_unknown_without_the_allocator() raises:
    assert_equal(thread_allocations(), 0)
    assert_true(not thread_allocated_bytes())
    assert_true(not thread_dealloc_bytes())
    assert_true(not thread_traffic())
    assert_true(not live_bytes())
    assert_true(not heap())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
