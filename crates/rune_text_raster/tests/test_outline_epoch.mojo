# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas/fill/outline_epoch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Outline epoch promotion state transitions."""

from std.testing import TestSuite, assert_equal, assert_true
from rune_paint.atlas import OUTLINE_MIN_ROWS, OUTLINE_WIDTH, OutlineBacking
from rune_text_raster.atlas.mod import Atlas, AtlasBacking
from rune_text_raster.atlas.fill.outline_epoch import (
    OutlineEpochEffect,
    OutlineEpochEvent,
    OutlineEpochState,
    step_outline_epoch,
)


def _settled(state: OutlineEpochState, expected: UInt8) -> Bool:
    match state:
        case OutlineEpochState.Settled(idle):
            return idle == expected
        case _:
            return False


def _empty(state: OutlineEpochState) -> Bool:
    match state:
        case OutlineEpochState.Empty():
            return True
        case _:
            return False


def test_settled_outlines_release_after_two_quiet_trims_or_idle_rest() raises:
    var state = OutlineEpochState.Empty()
    var fx = step_outline_epoch(state, OutlineEpochEvent.BeginFrame(False, False, True))
    assert_equal(len(fx), 0)
    assert_true(_settled(state, UInt8(0)))
    fx = step_outline_epoch(state, OutlineEpochEvent.TrimUnused(True))
    assert_equal(len(fx), 0)
    assert_true(_settled(state, UInt8(1)))
    fx = step_outline_epoch(state, OutlineEpochEvent.TrimUnused(True))
    assert_equal(len(fx), 1)
    match fx.items[0]:
        case OutlineEpochEffect.PromoteAndRelease:
            pass
    assert_true(_empty(state))

    state = OutlineEpochState.Settled(0)
    fx = step_outline_epoch(state, OutlineEpochEvent.Rest(True))
    assert_equal(len(fx), 1)
    assert_true(_empty(state))


def test_atlas_releases_gpu_outline_store_after_two_quiet_trims() raises:
    var atlas = Atlas.new()
    atlas.backing_value = AtlasBacking.Gpu
    _ = atlas.outlines.set_backing(OutlineBacking.Gpu)
    atlas.outlines.used = Int(OUTLINE_MIN_ROWS * OUTLINE_WIDTH) + 1
    atlas.outline_epoch = OutlineEpochState.Settled(0)

    atlas.trim_settled_outlines()
    assert_equal(atlas.outlines.rows(), OUTLINE_MIN_ROWS + 1)
    atlas.trim_settled_outlines()
    assert_equal(atlas.outlines.rows(), 0)
    assert_true(_empty(atlas.outline_epoch))


def test_pinned_epoch_ignores_fill_completion() raises:
    var state = OutlineEpochState.Pinned()
    _ = step_outline_epoch(state, OutlineEpochEvent.FillQueued())
    _ = step_outline_epoch(state, OutlineEpochEvent.FillsDrained(False))
    match state:
        case OutlineEpochState.Pinned():
            pass
        case _:
            assert_true(False)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
