# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cpu-boot/src/drift_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for the part 75.2 drift module.

Run from the repository root:
    pixi run mojo run --Werror --fp-mode contract=off -I crates crates/rune_cpu_boot/tests/test_drift.mojo
"""
from std.testing import assert_equal, assert_true, TestSuite
from rune_cpu_boot.drift import Drift, DriftLog, Pixels, drift


def test_drift_reads_no_pixel_past_a_short_buffer() raises:
    """A frame whose size says more than its buffer holds compares what the buffer holds, as zeros
    past it, instead of reading past the end."""
    var cpu = List[UInt8](length=4 * 4 * 4, fill=255)
    var short = List[UInt8](length=4 * 4 * 2, fill=255)
    var log = DriftLog()
    var d = drift(Pixels.bgra(Span(cpu), 4, 4, 16), Pixels.rgba(Span(short), 4, 4, 16), log)
    assert_equal(d.pixels, 16)
    # The rows the short buffer lacks differ.
    assert_equal(d.differ, 8)
    # A stride that overflows the index arithmetic, and a size far past an empty buffer.
    var empty = List[UInt8]()
    d = drift(Pixels.bgra(Span(cpu), 4, 4, UInt64.max), Pixels.bgra(Span(empty), 4, 4, 16), log)
    # Only the first row, the one both strides reach, is read.
    assert_equal(d.differ, 4)
    # Every pixel the buffers do hold still counts as before.
    d = drift(Pixels.bgra(Span(cpu), 4, 4, 16), Pixels.bgra(Span(cpu), 4, 4, 16), log)
    assert_equal(d.pixels, 16)
    assert_equal(d.differ, 0)
    assert_equal(d.max, 0)
    assert_true(log.last.value() == d)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
