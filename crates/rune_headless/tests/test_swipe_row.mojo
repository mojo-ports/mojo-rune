# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-headless/src/swipe_row_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Upstream ids are u32 or &str; they are Int here (a Mojo id must be ImplicitlyCopyable).
from std.math import inf, nan
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_core.machine import Effects
from rune_headless.grip import Point
from rune_headless.swipe_row import (
    DEFAULT_OVERSWIPE_LIMIT,
    SwipeConfig,
    SwipeEffect,
    SwipeEvent,
    SwipeRowBounds,
    SwipeSide,
    SwipeState,
)


def bounds_for(leading: Int, trailing: Int, cfg: SwipeConfig) -> SwipeRowBounds:
    return SwipeRowBounds.make(360.0, leading, trailing, cfg)


def expect_fx(fx: Effects[SwipeEffect[Int]], expected: List[SwipeEffect[Int]]) raises:
    assert_equal(len(fx), len(expected))
    for i in range(len(expected)):
        assert_true(fx.items[i] == expected[i])


def expect_none(fx: Effects[SwipeEffect[Int]]) raises:
    assert_equal(len(fx), 0)


def expect_open(s: SwipeState[Int], id: Int, side: SwipeSide) raises:
    assert_true(Bool(s.open_row()))
    assert_true(s.open_row().value() == id)
    assert_true(s.open_side().value() == side)


def expect_no_open(s: SwipeState[Int]) raises:
    assert_false(Bool(s.open_row()))


def test_leading_and_trailing_reveal_threshold_snaps_open_or_closed() raises:
    var s = SwipeState[Int]()
    var b = bounds_for(1, 2, s.config)  # leading = 76, trailing = 152

    # Leading below threshold (45% of 76 = 34.2) snaps closed.
    _ = s.step(SwipeEvent[Int].drag_start(1, b, 0.0))
    _ = s.step(SwipeEvent[Int].drag_move(1, 25.0, b, 0.5))
    assert_equal(s.offset_for(1), 25.0)
    expect_none(s.step(SwipeEvent[Int].drag_end(1, 25.0, b, 0.8)))
    expect_no_open(s)
    assert_equal(s.offset_for(1), 0.0)

    # Leading past threshold snaps open to 76.0.
    _ = s.step(SwipeEvent[Int].drag_start(1, b, 1.0))
    _ = s.step(SwipeEvent[Int].drag_move(1, 50.0, b, 1.5))
    expect_fx(s.step(SwipeEvent[Int].drag_end(1, 50.0, b, 1.8)), [SwipeEffect[Int].opened(1, SwipeSide.leading())])
    expect_open(s, 1, SwipeSide.leading())
    assert_equal(s.offset_for(1), 76.0)
    assert_equal(s.physical_offset_for(1, False), 76.0)
    assert_equal(s.physical_offset_for(1, True), -76.0)

    # Starting a drag on row 2 automatically closes row 1.
    expect_fx(s.step(SwipeEvent[Int].drag_start(2, b, 2.0)), [SwipeEffect[Int].closed(1)])
    assert_false(s.is_open(1))

    # Trailing past threshold (45% of 152 = 68.4) snaps open to -152.0.
    _ = s.step(SwipeEvent[Int].drag_move(2, -90.0, b, 2.5))
    expect_fx(s.step(SwipeEvent[Int].drag_end(2, -90.0, b, 2.8)), [SwipeEffect[Int].opened(2, SwipeSide.trailing())])
    expect_open(s, 2, SwipeSide.trailing())
    assert_equal(s.offset_for(2), -152.0)


def test_full_swipe_arms_haptic_latch_once_disarms_with_hysteresis_and_commits() raises:
    var s = SwipeState[Int]()
    var b = bounds_for(1, 1, s.config)  # row = 360, arm = 223.2, disarm = 201.6
    var arm = b.full_swipe_distance(s.config, SwipeSide.trailing())
    var disarm = b.full_swipe_disarm_distance(s.config, SwipeSide.trailing())
    assert_true(abs(arm - 223.2) < 0.1)
    assert_true(disarm < arm)

    _ = s.step(SwipeEvent[Int].drag_start(1, b, 0.0))
    # Below arm: no effect.
    expect_none(s.step(SwipeEvent[Int].drag_move(1, -180.0, b, 0.05)))
    assert_false(Bool(s.armed_side(1)))

    # Cross past arm: emits FullSwipeArmed once.
    expect_fx(
        s.step(SwipeEvent[Int].drag_move(1, -230.0, b, 0.10)),
        [SwipeEffect[Int].full_swipe_armed(1, SwipeSide.trailing())],
    )
    assert_true(s.armed_side(1).value() == SwipeSide.trailing())

    # Moving further or hovering inside hysteresis band does NOT re-emit or disarm.
    expect_none(s.step(SwipeEvent[Int].drag_move(1, -260.0, b, 0.15)))
    expect_none(s.step(SwipeEvent[Int].drag_move(1, -(arm - 5.0), b, 0.20)))
    assert_true(s.armed_side(1).value() == SwipeSide.trailing())

    # Pulling back below disarm threshold disarms once.
    expect_fx(
        s.step(SwipeEvent[Int].drag_move(1, -(disarm - 10.0), b, 0.25)),
        [SwipeEffect[Int].full_swipe_disarmed(1, SwipeSide.trailing())],
    )
    assert_false(Bool(s.armed_side(1)))

    # Crossing again re-arms once, then releasing commits first trailing action and closes row.
    expect_fx(
        s.step(SwipeEvent[Int].drag_move(1, -245.0, b, 0.30)),
        [SwipeEffect[Int].full_swipe_armed(1, SwipeSide.trailing())],
    )
    expect_fx(
        s.step(SwipeEvent[Int].drag_end(1, -245.0, b, 0.35)),
        [SwipeEffect[Int].committed(1, SwipeSide.trailing())],
    )
    expect_no_open(s)
    assert_equal(s.offset_for(1), 0.0)


def test_side_without_actions_does_not_slide_and_disabled_full_swipe_rubber_bands() raises:
    var cfg = SwipeConfig.default().with_leading_full_swipe(False)
    var s = SwipeState[Int].with_config(cfg)
    var b = bounds_for(1, 0, s.config)  # leading only, no full swipe

    _ = s.step(SwipeEvent[Int].drag_start(7, b, 0.0))
    # Swiping toward empty trailing side clamps to 0.
    _ = s.step(SwipeEvent[Int].drag_move(7, -120.0, b, 0.1))
    assert_equal(s.offset_for(7), 0.0)

    # Overswiping leading without full-swipe rubber-bands past 76.0 and snaps open (never commits).
    expect_none(s.step(SwipeEvent[Int].drag_move(7, 300.0, b, 0.2)))
    var off = s.offset_for(7)
    assert_true(off > 76.0 and off < 76.0 + DEFAULT_OVERSWIPE_LIMIT)
    expect_fx(s.step(SwipeEvent[Int].drag_end(7, 300.0, b, 0.5)), [SwipeEffect[Int].opened(7, SwipeSide.leading())])
    assert_equal(s.offset_for(7), 76.0)


def test_fast_flick_opens_and_closes_already_open_row() raises:
    var s = SwipeState[Int]()
    var b = bounds_for(2, 0, s.config)  # leading = 152

    # Fast flick open (+20 pt in 0.03 s = 666 pt/s >= 300) even though below 45% of 152.
    _ = s.step(SwipeEvent[Int].drag_start(3, b, 0.0))
    _ = s.step(SwipeEvent[Int].drag_move(3, 20.0, b, 0.03))
    expect_fx(s.step(SwipeEvent[Int].drag_end(3, 20.0, b, 0.04)), [SwipeEffect[Int].opened(3, SwipeSide.leading())])
    assert_equal(s.offset_for(3), 152.0)

    # Fast flick back closed (-30 pt in 0.03 s = -1000 pt/s).
    _ = s.step(SwipeEvent[Int].drag_start(3, b, 1.0))
    _ = s.step(SwipeEvent[Int].drag_move(3, -30.0, b, 1.03))
    expect_fx(s.step(SwipeEvent[Int].drag_end(3, -30.0, b, 1.04)), [SwipeEffect[Int].closed(3)])
    expect_no_open(s)


def test_drag_cancel_disarms_latch_and_restores_previous_state() raises:
    var s = SwipeState[Int]()
    var b = bounds_for(1, 1, s.config)

    # Cancel from closed armed drag returns to Closed without committing.
    _ = s.step(SwipeEvent[Int].drag_start(1, b, 0.0))
    _ = s.step(SwipeEvent[Int].drag_move(1, 260.0, b, 0.1))
    assert_true(s.armed_side(1).value() == SwipeSide.leading())
    expect_fx(s.step(SwipeEvent[Int].drag_cancel(1)), [SwipeEffect[Int].full_swipe_disarmed(1, SwipeSide.leading())])
    expect_no_open(s)

    # Cancel from open row restores Open on that side.
    _ = s.step(SwipeEvent[Int].open(1, SwipeSide.trailing(), 76.0))
    _ = s.step(SwipeEvent[Int].drag_start(1, b, 1.0))
    _ = s.step(SwipeEvent[Int].drag_move(1, 50.0, b, 1.1))
    expect_none(s.step(SwipeEvent[Int].drag_cancel(1)))
    expect_open(s, 1, SwipeSide.trailing())
    assert_equal(s.offset_for(1), -76.0)


def test_context_menu_closes_open_swipe_and_vice_versa() raises:
    var s = SwipeState[Int]()
    var b = bounds_for(1, 1, s.config)

    _ = s.step(SwipeEvent[Int].open(1, SwipeSide.leading(), 76.0))
    expect_fx(
        s.open_context_menu(2, Point(120.0, 240.0)),
        [SwipeEffect[Int].closed(1), SwipeEffect[Int].context_menu_opened(2)],
    )
    expect_no_open(s)
    assert_true(s.context_menu_for(2).value() == Point(120.0, 240.0))

    # Opening a swipe drag dismisses the open context menu.
    expect_fx(s.step(SwipeEvent[Int].drag_start(3, b, 0.0)), [SwipeEffect[Int].context_menu_closed(2)])
    assert_false(Bool(s.context_menu()))

    # Closing empty context menu is a no-op.
    expect_none(s.close_context_menu())


def test_jump_past_full_swipe_on_drag_end_arms_and_commits() raises:
    var s = SwipeState[Int]()
    var b = bounds_for(1, 0, s.config)
    _ = s.step(SwipeEvent[Int].drag_start(5, b, 0.0))
    expect_fx(
        s.step(SwipeEvent[Int].drag_end(5, 280.0, b, 0.1)),
        [
            SwipeEffect[Int].full_swipe_armed(5, SwipeSide.leading()),
            SwipeEffect[Int].committed(5, SwipeSide.leading()),
        ],
    )
    expect_no_open(s)


def test_record_velocity_ignores_non_monotonic_timestamps() raises:
    var s = SwipeState[Int]()
    var b = bounds_for(1, 0, s.config)
    _ = s.step(SwipeEvent[Int].drag_start(1, b, 1.0))
    _ = s.step(SwipeEvent[Int].drag_move(1, 20.0, b, 1.02))
    var v_before = s.phase.velocity
    assert_true(abs(v_before - 1000.0) < 1e-2)
    assert_equal(s.last_time, 1.02)
    assert_equal(s.last_dx, 20.0)

    _ = s.step(SwipeEvent[Int].drag_move(1, 35.0, b, 0.5))
    _ = s.step(SwipeEvent[Int].drag_move(1, 40.0, b, nan[DType.float64]()))
    assert_equal(s.last_time, 1.02)
    assert_equal(s.last_dx, 20.0)
    var v_after = s.phase.velocity
    assert_equal(v_after, v_before)
    assert_equal(s._record_velocity(50.0, nan[DType.float64](), v_before), v_before)
    assert_equal(s.last_time, 1.02)


def test_full_swipe_distance_in_points_replaces_fraction_and_tray_floor() raises:
    var cfg = SwipeConfig.default()
    var b = SwipeRowBounds.make(390.0, 1, 1, cfg)  # tray = 76, default arm = 241.8

    # Default behavior is unchanged when `full_swipe_distance` is unset.
    var default_state = SwipeState[Int].with_config(cfg)
    assert_false(Bool(default_state.full_swipe_distance))
    assert_equal(
        default_state.full_swipe_distance_for(b, SwipeSide.leading()),
        b.full_swipe_distance(cfg, SwipeSide.leading()),
    )
    assert_equal(
        default_state.full_swipe_disarm_distance_for(b, SwipeSide.leading()),
        b.full_swipe_disarm_distance(cfg, SwipeSide.leading()),
    )

    # 64 pt on a 390 pt row (even below the 76 pt tray width + 24 pt clearance floor).
    var s = SwipeState[Int].with_config(cfg).with_full_swipe_distance(64.0)
    assert_equal(s.full_swipe_distance.value(), 64.0)
    assert_equal(s.full_swipe_distance_for(b, SwipeSide.leading()), 64.0)
    var disarm = s.full_swipe_disarm_distance_for(b, SwipeSide.leading())
    assert_true(abs(disarm - 60.16) < 1e-3)

    # Below 64 pt (60 pt >= 45% of 76 = 34.2) does not arm and snaps tray open.
    _ = s.step(SwipeEvent[Int].drag_start(1, b, 0.0))
    expect_none(s.step(SwipeEvent[Int].drag_move(1, 60.0, b, 0.6)))
    expect_fx(s.step(SwipeEvent[Int].drag_end(1, 60.0, b, 0.8)), [SwipeEffect[Int].opened(1, SwipeSide.leading())])
    _ = s.close()

    # At 64 pt: arms once, holds inside hysteresis band (61 pt), disarms at 59 pt, commits at 64 pt.
    _ = s.step(SwipeEvent[Int].drag_start(1, b, 1.0))
    expect_fx(s.step(SwipeEvent[Int].drag_move(1, 64.0, b, 1.5)), [SwipeEffect[Int].full_swipe_armed(1, SwipeSide.leading())])
    expect_none(s.step(SwipeEvent[Int].drag_move(1, 61.0, b, 1.6)))
    expect_fx(s.step(SwipeEvent[Int].drag_move(1, 59.0, b, 1.7)), [SwipeEffect[Int].full_swipe_disarmed(1, SwipeSide.leading())])
    expect_fx(s.step(SwipeEvent[Int].drag_move(1, 64.0, b, 1.8)), [SwipeEffect[Int].full_swipe_armed(1, SwipeSide.leading())])
    expect_fx(s.step(SwipeEvent[Int].drag_end(1, 64.0, b, 2.0)), [SwipeEffect[Int].committed(1, SwipeSide.leading())])
    expect_no_open(s)

    # Clamps to row width; zero-width row returns infinity.
    var wide = SwipeState[Int]().with_full_swipe_distance(500.0)
    assert_equal(wide.full_swipe_distance_for(b, SwipeSide.leading()), 390.0)
    var zero_b = SwipeRowBounds.make(0.0, 1, 0, cfg)
    assert_equal(wide.full_swipe_distance_for(zero_b, SwipeSide.leading()), inf[DType.float32]())
    assert_equal(wide.full_swipe_disarm_distance_for(zero_b, SwipeSide.leading()), inf[DType.float32]())


def test_full_swipe_flick_commits_with_haptic_and_preserves_tray_open_below_threshold() raises:
    var cfg = SwipeConfig.default()
    var b = SwipeRowBounds.make(390.0, 1, 1, cfg)  # tray = 76, reveal = 34.2, flick_open = 300

    # Default state: flick-to-commit is disabled so a fast 1200 pt/s flick only opens the tray.
    var dflt = SwipeState[Int]()
    assert_false(Bool(dflt.full_swipe_flick_velocity))
    _ = dflt.step(SwipeEvent[Int].drag_start(1, b, 0.0))
    _ = dflt.step(SwipeEvent[Int].drag_move(1, 24.0, b, 0.02))
    expect_fx(dflt.step(SwipeEvent[Int].drag_end(1, 24.0, b, 0.03)), [SwipeEffect[Int].opened(1, SwipeSide.leading())])

    var s = SwipeState[Int]().with_full_swipe_flick(800.0, 24.0)
    assert_equal(s.full_swipe_flick_velocity.value(), 800.0)
    assert_equal(s.full_swipe_flick_min_distance, 24.0)

    # Quick leading flick (24 pt in 0.02 s = 1200 pt/s) arms (haptic) and commits on short drag.
    _ = s.step(SwipeEvent[Int].drag_start(1, b, 1.0))
    _ = s.step(SwipeEvent[Int].drag_move(1, 24.0, b, 1.02))
    expect_fx(
        s.step(SwipeEvent[Int].drag_end(1, 24.0, b, 1.03)),
        [
            SwipeEffect[Int].full_swipe_armed(1, SwipeSide.leading()),
            SwipeEffect[Int].committed(1, SwipeSide.leading()),
        ],
    )
    expect_no_open(s)

    # Quick trailing flick (-24 pt in 0.02 s = -1200 pt/s) commits trailing action.
    _ = s.step(SwipeEvent[Int].drag_start(1, b, 2.0))
    _ = s.step(SwipeEvent[Int].drag_move(1, -24.0, b, 2.02))
    expect_fx(
        s.step(SwipeEvent[Int].drag_end(1, -24.0, b, 2.03)),
        [
            SwipeEffect[Int].full_swipe_armed(1, SwipeSide.trailing()),
            SwipeEffect[Int].committed(1, SwipeSide.trailing()),
        ],
    )

    # Velocity below commit threshold (600 < 800) but >= 300 still snaps tray open.
    _ = s.step(SwipeEvent[Int].drag_start(1, b, 3.0))
    _ = s.step(SwipeEvent[Int].drag_move(1, 24.0, b, 3.04))
    expect_fx(s.step(SwipeEvent[Int].drag_end(1, 24.0, b, 3.05)), [SwipeEffect[Int].opened(1, SwipeSide.leading())])
    _ = s.close()

    # Travel below min_distance (16 < 24) at 800 pt/s snaps tray open instead of committing.
    _ = s.step(SwipeEvent[Int].drag_start(1, b, 4.0))
    _ = s.step(SwipeEvent[Int].drag_move(1, 16.0, b, 4.02))
    expect_fx(s.step(SwipeEvent[Int].drag_end(1, 16.0, b, 4.03)), [SwipeEffect[Int].opened(1, SwipeSide.leading())])

    # Tiny fast nudge (+8 pt) on an already-open row does not commit because travel < 24 pt.
    _ = s.step(SwipeEvent[Int].drag_start(1, b, 5.0))
    _ = s.step(SwipeEvent[Int].drag_move(1, 8.0, b, 5.008))
    expect_none(s.step(SwipeEvent[Int].drag_end(1, 8.0, b, 5.01)))
    expect_open(s, 1, SwipeSide.leading())

    # Fast reverse flick closes the open row instead of committing.
    _ = s.step(SwipeEvent[Int].drag_start(1, b, 6.0))
    _ = s.step(SwipeEvent[Int].drag_move(1, -30.0, b, 6.02))
    expect_fx(s.step(SwipeEvent[Int].drag_end(1, -30.0, b, 6.03)), [SwipeEffect[Int].closed(1)])

    # Stale velocity after pausing > 0.12 s before release does not flick-commit.
    _ = s.step(SwipeEvent[Int].drag_start(1, b, 7.0))
    _ = s.step(SwipeEvent[Int].drag_move(1, 24.0, b, 7.02))
    expect_none(s.step(SwipeEvent[Int].drag_end(1, 24.0, b, 7.25)))
    expect_no_open(s)

    # Side with full swipe disabled never flick-commits; snaps tray open instead.
    var no_full = SwipeRowBounds.make(390.0, 1, 0, SwipeConfig.default().with_leading_full_swipe(False))
    _ = s.step(SwipeEvent[Int].drag_start(1, no_full, 8.0))
    _ = s.step(SwipeEvent[Int].drag_move(1, 24.0, no_full, 8.02))
    expect_fx(
        s.step(SwipeEvent[Int].drag_end(1, 24.0, no_full, 8.03)),
        [SwipeEffect[Int].opened(1, SwipeSide.leading())],
    )


def test_full_swipe_distance_and_flick_guard_non_finite_zero_and_negative_inputs() raises:
    var s = SwipeState[Int]()
    var bads: List[Float32] = [nan[DType.float32](), inf[DType.float32](), -inf[DType.float32](), 0.0, -12.0]
    for i in range(len(bads)):
        var bad = bads[i]
        s.set_full_swipe_distance(Optional[Float32](64.0))
        s.set_full_swipe_distance(Optional[Float32](bad))
        assert_false(Bool(s.full_swipe_distance))

        s.set_full_swipe_flick(Optional[Float32](800.0), 20.0)
        s.set_full_swipe_flick(Optional[Float32](bad), 20.0)
        assert_false(Bool(s.full_swipe_flick_velocity))
        assert_equal(s.full_swipe_flick_min_distance, 0.0)

    var bad_mins: List[Float32] = [nan[DType.float32](), inf[DType.float32](), -inf[DType.float32]()]
    for i in range(len(bad_mins)):
        s.set_full_swipe_flick(Optional[Float32](800.0), bad_mins[i])
        assert_false(Bool(s.full_swipe_flick_velocity))

    s.set_full_swipe_flick(Optional[Float32](800.0), -10.0)
    assert_equal(s.full_swipe_flick_velocity.value(), 800.0)
    assert_equal(s.full_swipe_flick_min_distance, 0.0)


def test_closing_open_tray_never_arms_or_commits_when_full_swipe_distance_is_smaller() raises:
    var cfg = SwipeConfig.default()
    var b = SwipeRowBounds.make(390.0, 1, 1, cfg)  # tray = 76 pt > 64 pt full_swipe_distance
    var s = SwipeState[Int].with_config(cfg).with_full_swipe_distance(64.0)

    for k in range(2):
        var side = SwipeSide.leading() if k == 0 else SwipeSide.trailing()
        var sign: Float32 = 1.0 if k == 0 else -1.0
        _ = s.step(SwipeEvent[Int].open(1, side, 76.0))
        assert_equal(s.physical_offset_for(1, False), sign * 76.0)
        assert_equal(s.physical_offset_for(1, True), -sign * 76.0)

        # Dragging 10 pt toward closed (76 -> 66 pt, still >= 64 pt) must neither arm nor commit.
        _ = s.step(SwipeEvent[Int].drag_start(1, b, 0.0))
        expect_none(s.step(SwipeEvent[Int].drag_move(1, -sign * 10.0, b, 0.2)))
        assert_false(Bool(s.armed_side(1)))
        expect_none(s.step(SwipeEvent[Int].drag_end(1, -sign * 10.0, b, 0.4)))
        expect_open(s, 1, side)

        # Zero-delta release and 1 pt outward jitter must not arm or commit either.
        var jitters: List[Float32] = [0.0, sign * 1.0]
        for j in range(len(jitters)):
            var jitter = jitters[j]
            _ = s.step(SwipeEvent[Int].drag_start(1, b, 1.0))
            expect_none(s.step(SwipeEvent[Int].drag_move(1, jitter, b, 1.2)))
            expect_none(s.step(SwipeEvent[Int].drag_end(1, jitter, b, 1.4)))
            expect_open(s, 1, side)

        # Pulling inward past the reveal threshold closes the tray cleanly without committing.
        _ = s.step(SwipeEvent[Int].drag_start(1, b, 2.0))
        expect_none(s.step(SwipeEvent[Int].drag_move(1, -sign * 56.0, b, 2.2)))
        expect_fx(s.step(SwipeEvent[Int].drag_end(1, -sign * 56.0, b, 2.4)), [SwipeEffect[Int].closed(1)])
        expect_no_open(s)

        # Deliberate outward travel by a full 64 pt beyond the 76 pt open tray (to 140 pt) arms
        # and commits on release.
        _ = s.step(SwipeEvent[Int].open(1, side, 76.0))
        _ = s.step(SwipeEvent[Int].drag_start(1, b, 3.0))
        expect_none(s.step(SwipeEvent[Int].drag_move(1, sign * 50.0, b, 3.2)))
        expect_fx(s.step(SwipeEvent[Int].drag_move(1, sign * 64.0, b, 3.4)), [SwipeEffect[Int].full_swipe_armed(1, side)])
        expect_fx(s.step(SwipeEvent[Int].drag_end(1, sign * 64.0, b, 3.6)), [SwipeEffect[Int].committed(1, side)])
        expect_no_open(s)

        # When the open tray already fills the entire row width, no outward travel is possible.
        var full_b = SwipeRowBounds.make(76.0, 1, 1, cfg)
        _ = s.step(SwipeEvent[Int].open(1, side, 76.0))
        _ = s.step(SwipeEvent[Int].drag_start(1, full_b, 4.0))
        expect_none(s.step(SwipeEvent[Int].drag_move(1, -sign * 10.0, full_b, 4.2)))
        expect_none(s.step(SwipeEvent[Int].drag_end(1, sign * 10.0, full_b, 4.4)))
        _ = s.close()

    # Crossing from open Trailing (-76 pt) across 0 into Leading (+64 pt) still arms Leading.
    _ = s.step(SwipeEvent[Int].open(1, SwipeSide.trailing(), 76.0))
    _ = s.step(SwipeEvent[Int].drag_start(1, b, 5.0))
    expect_fx(
        s.step(SwipeEvent[Int].drag_move(1, 140.0, b, 5.2)),
        [SwipeEffect[Int].full_swipe_armed(1, SwipeSide.leading())],
    )
    _ = s.close()


def test_stale_velocity_after_pause_with_release_jitter_does_not_flick_commit() raises:
    var cfg = SwipeConfig.default()
    var b = SwipeRowBounds.make(390.0, 1, 1, cfg)  # reveal = 34.2 pt > 31 pt
    var s = SwipeState[Int].with_config(cfg).with_full_swipe_flick(800.0, 24.0)

    for k in range(2):
        var sign: Float32 = 1.0 if k == 0 else -1.0

        # Move 30 pt in 10 ms (3000 pt/s), pause 250 ms, release at 31 pt (1 pt lift jitter):
        # stale velocity must reset before blending so the release does not flick-commit.
        _ = s.step(SwipeEvent[Int].drag_start(1, b, 0.0))
        _ = s.step(SwipeEvent[Int].drag_move(1, sign * 30.0, b, 0.010))
        expect_none(s.step(SwipeEvent[Int].drag_end(1, sign * 31.0, b, 0.260)))
        expect_no_open(s)

        # Stationary intermediate moves during the 250 ms pause followed by 1 pt jitter 1 ms before
        # release must still produce zero velocity because `now - last_move_time` exceeded 120 ms.
        _ = s.step(SwipeEvent[Int].drag_start(1, b, 1.0))
        _ = s.step(SwipeEvent[Int].drag_move(1, sign * 30.0, b, 1.010))
        var ts: List[Float64] = [1.06, 1.11, 1.16, 1.21, 1.259]
        for t in range(len(ts)):
            _ = s.step(SwipeEvent[Int].drag_move(1, sign * 30.0, b, ts[t]))
        expect_none(s.step(SwipeEvent[Int].drag_end(1, sign * 31.0, b, 1.260)))
        expect_no_open(s)

        # 1 pt jitter arriving on DragMove after a 250 ms pause resets EMA before blending, so an
        # immediate DragEnd 5 ms later does not retain the prior 3000 pt/s velocity.
        _ = s.step(SwipeEvent[Int].drag_start(1, b, 2.0))
        _ = s.step(SwipeEvent[Int].drag_move(1, sign * 30.0, b, 2.010))
        _ = s.step(SwipeEvent[Int].drag_move(1, sign * 31.0, b, 2.260))
        expect_none(s.step(SwipeEvent[Int].drag_end(1, sign * 31.0, b, 2.265)))
        expect_no_open(s)


def test_legacy_tray_snap_preserves_120ms_cutoff_while_flick_commit_uses_80ms() raises:
    var cfg = SwipeConfig.default()
    var b = SwipeRowBounds.make(390.0, 1, 1, cfg)
    for k in range(2):
        var side = SwipeSide.leading() if k == 0 else SwipeSide.trailing()
        var sign: Float32 = 1.0 if k == 0 else -1.0

        # Default SwipeState (no new options): 20 pt flick in 20 ms (1000 pt/s) followed by a
        # 100 ms pause still snaps the tray open under the 120 ms legacy cutoff.
        var legacy = SwipeState[Int].with_config(cfg)
        _ = legacy.step(SwipeEvent[Int].drag_start(1, b, 0.0))
        _ = legacy.step(SwipeEvent[Int].drag_move(1, sign * 20.0, b, 0.020))
        expect_fx(legacy.step(SwipeEvent[Int].drag_end(1, sign * 20.0, b, 0.120)), [SwipeEffect[Int].opened(1, side)])
        expect_open(legacy, 1, side)

        # With flick-to-commit enabled, a 100 ms pause exceeds the 80 ms flick-commit cutoff so it
        # does not commit, while still opening the tray under the 120 ms legacy tray cutoff.
        var flick = SwipeState[Int].with_config(cfg).with_full_swipe_flick(500.0, 16.0)
        _ = flick.step(SwipeEvent[Int].drag_start(1, b, 0.0))
        _ = flick.step(SwipeEvent[Int].drag_move(1, sign * 20.0, b, 0.020))
        expect_fx(flick.step(SwipeEvent[Int].drag_end(1, sign * 20.0, b, 0.120)), [SwipeEffect[Int].opened(1, side)])
        expect_open(flick, 1, side)

        # 30 pt in 10 ms -> 100 ms pause -> 1 pt DragMove jitter -> release 5 ms later: the 80 ms
        # flick-commit velocity resets before blending (10 pt/s < 800 pt/s, no commit), while the
        # legacy 120 ms velocity still snaps the tray open.
        var jitter = SwipeState[Int].with_config(cfg).with_full_swipe_flick(800.0, 24.0)
        _ = jitter.step(SwipeEvent[Int].drag_start(1, b, 0.0))
        _ = jitter.step(SwipeEvent[Int].drag_move(1, sign * 30.0, b, 0.010))
        _ = jitter.step(SwipeEvent[Int].drag_move(1, sign * 31.0, b, 0.110))
        expect_fx(jitter.step(SwipeEvent[Int].drag_end(1, sign * 31.0, b, 0.115)), [SwipeEffect[Int].opened(1, side)])
        expect_open(jitter, 1, side)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
