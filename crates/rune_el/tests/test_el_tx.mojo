# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/tx/wake_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Checks for the `Tx` core, `Commit`, `MotionSource` and `HoverSnapshot`. Ports the upstream
# wake test that needs no keyed wakes. The keyed-wake test needs `TxCold`, which is not ported yet
# (see the header of rune_el/el/tx.mojo). Upstream has no other `#[test]` in the tx tree.
from std.math import inf, nan
from std.testing import TestSuite, assert_true, assert_false, assert_equal

from rune_motion.curve import Anim
from rune_motion.spring import Spring

from rune_el.el.tx import Tx, WAKE_CLAMP_SECS
from rune_el.el.tx_commit import Commit, MotionSource
from rune_el.el.tx_hover import HoverSnapshot


def test_unrepresentable_deadline_never_panics() raises:
    # An infinite or NaN deadline can never fire.
    var tx = Tx()
    tx.wake_at(inf[DType.float64]())
    tx.wake_at(-inf[DType.float64]())
    tx.wake_at(nan[DType.float64]())
    assert_true(len(tx.wakes) == 0)

    # A finite deadline past the range waits a year instead of panicking.
    tx.wake_at(Float64(1.0e300))
    assert_equal(len(tx.wakes), 1)
    assert_equal(tx.wakes[0], WAKE_CLAMP_SECS)

    # A reachable deadline waits exactly as long as it asks.
    tx.wake_at(2.5)
    assert_equal(tx.wakes[1], 2.5)

    # A deadline already past wakes the next frame.
    tx.wake_at(-5.0)
    assert_equal(tx.wakes[2], 0.0)


def test_wake_delay_clamps_and_rejects_non_finite() raises:
    assert_false(Tx.wake_delay(inf[DType.float64](), 0.0))
    assert_equal(Tx.wake_delay(1.5, 1.0).value(), 0.5)
    assert_equal(Tx.wake_delay(0.5, 1.0).value(), 0.0)


def test_request_poll_again_and_wake_after() raises:
    var tx = Tx()
    tx.request_poll_again()
    assert_true(tx.request_poll)
    tx.wake_after(0.25)
    assert_equal(tx.wakes[0], 0.25)


def test_commit_requests_follow_last_call() raises:
    var tx = Tx()
    assert_equal(tx.commit.tag, Commit.ANIMATE)
    tx.instant()
    assert_equal(tx.commit.tag, Commit.INSTANT)
    assert_true(tx.commit.snaps())
    assert_false(tx.commit.lands())
    tx.settle()
    assert_equal(tx.commit.tag, Commit.SETTLE)
    assert_true(tx.commit.lands())
    assert_true(tx.commit.pins_bottom())
    tx.settle_keep_scroll()
    assert_equal(tx.commit.tag, Commit.SETTLE_KEEP_SCROLL)
    assert_false(tx.commit.pins_bottom())


def test_animated_sets_asked_motion() raises:
    var tx = Tx()
    tx.animated()
    assert_true(tx.asked_motion)
    assert_equal(tx.commit.tag, Commit.ANIMATE)


def test_commit_merge_and_new() raises:
    var animate = Commit(Commit.ANIMATE)
    var instant = Commit(Commit.INSTANT)
    var settle = Commit(Commit.SETTLE)
    assert_equal(animate.merge(animate).tag, Commit.ANIMATE)
    assert_equal(animate.merge(instant).tag, Commit.INSTANT)
    assert_equal(instant.merge(settle).tag, Commit.SETTLE)
    assert_equal(Commit.new(False, False).tag, Commit.ANIMATE)
    assert_equal(Commit.new(True, False).tag, Commit.INSTANT)
    assert_equal(Commit.new(True, True).tag, Commit.SETTLE)
    assert_equal(Commit.new(False, True).tag, Commit.SETTLE_ANIMATED)
    assert_equal(settle.trace_name(False), "settle")
    assert_equal(animate.trace_name(True), "unprompted")


def test_motion_request_sets_source() raises:
    var tx = Tx()
    var spring = Spring(0.3, 0.1)
    tx.motion(spring)
    assert_true(tx.motion_source)
    assert_false(tx.motion_source.value().is_curve)
    tx.motion_curve(Anim.from_spring(spring))
    assert_true(tx.motion_source.value().is_curve)


def test_strip_live_only_motion_clears_motion() raises:
    var tx = Tx()
    tx.motion(Spring(0.3, 0.1))
    tx.instant()
    tx.follow_edge_on()
    tx.strip_live_only_motion()
    assert_false(tx.motion_source)
    assert_false(tx.follow_edge)
    assert_equal(tx.commit.tag, Commit.ANIMATE)


def test_took_clears_local_flags_when_declined() raises:
    var tx = Tx()
    tx.set_live_only()
    assert_false(Tx.took(False, tx))
    assert_false(tx.stays_local())
    tx.set_local_only()
    assert_true(Tx.took(True, tx))
    assert_true(tx.stays_local())


def test_scale_falls_back_when_unusable() raises:
    var tx = Tx()
    assert_equal(tx.get_scale(), 1.0)
    tx.scale = 2.0
    assert_equal(tx.get_scale(), 2.0)
    tx.scale = Float32(-1.0)
    assert_equal(tx.get_scale(), 1.0)


def test_hovered_reads_keyed_hover_snapshot() raises:
    var tx = Tx()
    assert_false(tx.hovered())
    var h = HoverSnapshot()
    h.has_key = True
    h.key = "row-3"
    tx.hover = Optional[HoverSnapshot](h^)
    assert_equal(tx.hovered().value(), "row-3")


def test_motion_source_curve_stand_in_spring() raises:
    var src = MotionSource(Spring(0.4, 0.2))
    assert_false(src.is_curve)
    assert_equal(src.get_spring().duration, Float32(0.4))


def test_hover_snapshot_equality() raises:
    var a = HoverSnapshot()
    var b = HoverSnapshot()
    assert_true(a == b)
    b.paths.append("0/1")
    assert_false(a == b)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
