# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/metal (104.2 shared types)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_false, assert_true, TestSuite

from rune_gpu.metal.shared_types_104_2 import (
    GROUPS,
    IN_FLIGHT,
    MAX_IMMEDIATE_SIZE,
    RING_MAX_SLICE,
    Direction,
    DrainOutcome,
    Span,
    WriteError,
    active_group_mask,
)


def test_constants_match_upstream() raises:
    assert_equal(Int(MAX_IMMEDIATE_SIZE), 4096)
    assert_equal(Int(RING_MAX_SLICE), 2 * 1024 * 1024)
    assert_equal(IN_FLIGHT, 2)
    assert_equal(GROUPS, 8)


def test_active_group_mask_covers_and_clamps() raises:
    assert_equal(Int(active_group_mask(0)), 0)
    assert_equal(Int(active_group_mask(1)), 1)
    assert_equal(Int(active_group_mask(3)), 7)
    assert_equal(Int(active_group_mask(8)), 255)
    assert_equal(Int(active_group_mask(9)), 255)
    assert_equal(Int(active_group_mask(-1)), 0)


def test_drain_outcome_and_direction_are_distinct() raises:
    assert_true(DrainOutcome.Drained == DrainOutcome.Drained)
    assert_false(DrainOutcome.Drained == DrainOutcome.DeviceLost)
    assert_false(DrainOutcome.ExternalWait == DrainOutcome.DeviceLost)
    assert_false(Direction.BufferToTexture == Direction.TextureToBuffer)


def test_span_rebased_starts_at_zero() raises:
    var s = Span(10, 30, 4, 64)
    var r = s.rebased()
    assert_equal(r.offset, 0)
    assert_equal(r.end, 20)
    assert_equal(r.row, 4)
    assert_equal(r.image, 64)


def test_span_rebased_to_moves_into_staging() raises:
    var s = Span(10, 30, 4, 64)
    var moved = s.rebased_to(100)
    assert_true(Bool(moved))
    assert_equal(moved.value().offset, 100)
    assert_equal(moved.value().end, 120)


def test_span_rebased_to_refuses_overflow() raises:
    var s = Span(0, 16, 0, 0)
    assert_false(Bool(s.rebased_to(Int.max - 8)))
    assert_false(Bool(s.rebased_to(-1)))


def test_span_packed_is_zero_based() raises:
    var p = Span.packed(48, 12, 24)
    assert_equal(p.offset, 0)
    assert_equal(p.end, 48)
    assert_equal(p.row, 12)
    assert_equal(p.image, 24)


def test_write_error_variants_compare() raises:
    assert_true(WriteError.QueryRange == WriteError.QueryRange)
    assert_false(WriteError.Format == WriteError.Mip)
    assert_false(WriteError.UnalignedOffset == WriteError.UnalignedBytesPerRow)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
