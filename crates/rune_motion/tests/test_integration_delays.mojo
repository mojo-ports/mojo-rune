# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/tests/integration/enter_delay.rs and exit_delay.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Integration tests on delayed entrances and exits, ported from tests/integration/enter_delay.rs
(8 upstream tests) and tests/integration/exit_delay.rs (9 upstream tests): 17 tests in all.

A delayed entrance (`insert_delayed`) holds the whole insertion effect, then plays every part of it
on one presence progress. A delayed exit (`remove_delayed`) holds a present node whole at rest,
then plays its removal effect as if removed when the delay ended.
Ported as value-only checks: every upstream assertion on offsets, opacity, phases, waiting times,
exit frames and stagger order is kept. Rust `panic!` in a match arm becomes a failing `assert_true`.
Not ported by name: none. Every upstream test has a counterpart below.
Adaptation notes: the Rust `f32::NAN` / `INFINITY` inputs are `nan` and `inf` from `std.math`;
`Option` asserts are `.value()` reads; `waiting_until` is read through the public `store` field.
"""
from std.testing import assert_true, assert_equal, TestSuite
from std.math import inf, nan
from rune_motion.curve import Anim, Curve
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.choreo import Stagger
from rune_motion.transition import Transition
from rune_motion.value import Rect


comptime HZ: Float64 = 120.0
comptime RISE: Float32 = 12.0


def spec() -> NodeSpec:
    return NodeSpec(Rect(0.0, 0.0, 100.0, 40.0)).with_transition(
        Transition.offset(0.0, RISE).combined(Transition.opacity())
    )


def slide_spec() -> NodeSpec:
    return NodeSpec(Rect(0.0, 0.0, 100.0, 40.0)).with_transition(Transition.offset(0.0, RISE))


def scene() raises -> Scene:
    var s = Scene()
    s.set_pixel_scale(8.0)
    _ = s.frame_at(0.0)
    return s^


def waiting(s: Scene) -> Optional[Float64]:
    return s.store.waiting_until()


def is_exiting(p: Optional[Phase], g: UInt32) -> Bool:
    if not p:
        return False
    return p.value() == Phase.Exiting(g)


def offset_progress(s: Scene, id: NodeId) raises -> Float32:
    return 1.0 - s.presented(id).value().rect.y / RISE


def trace(mut s: Scene, from_t: Float64, until: Float64, id: NodeId) raises -> List[Tuple[Float64, Float32, Float32]]:
    """(time, offset progress, opacity) of `id` from `from_t` to `until`."""
    var out = List[Tuple[Float64, Float32, Float32]]()
    var t = from_t
    while t <= until + 1e-9:
        _ = s.frame_at(t)
        var p = s.presented(id).value()
        out.append((t, 1.0 - p.rect.y / RISE, p.opacity))
        t += 1.0 / HZ
    return out^


# ---- enter_delay.rs ----


def test_enter_holds_the_insertion_effect_then_moves_every_part_together() raises:
    var s = scene()
    var id = NodeId(1)
    s.insert_delayed(id, spec(), Mount.Animated, 0.3)
    for item in trace(s, 0.0, 0.29, id):
        assert_true(item[1] == 0.0 and item[2] == 0.0, "waits at the insertion effect")
    var after = trace(s, 0.3, 1.5, id)
    var entered = False
    for item in after:
        if item[1] > 0.5:
            entered = True
    assert_true(entered, "it enters")
    for item in after:
        assert_true(abs(item[1] - item[2]) < 2e-3, "offset and opacity share one progress")
    assert_true(s.presented(id).value().phase == Phase.Present(), "present at the end")


def test_enter_only_waiting_isnt_running() raises:
    var s = scene()
    s.insert_delayed(NodeId(1), spec(), Mount.Animated, 0.3)
    _ = s.frame_at(0.1)
    assert_true(abs(waiting(s).value() - 0.3) < 1e-6, "waiting until 0.3")
    _ = s.frame_at(0.31)
    assert_true(not waiting(s), "the entrance moves")


def test_enter_a_node_clock_stretches_the_delay() raises:
    var s = scene()
    var id = NodeId(1)
    s.insert_delayed(id, spec(), Mount.Animated, 0.3)
    s.set_time_scale(id, 0.5)
    _ = s.frame_at(0.1)
    assert_true(abs(waiting(s).value() - 0.6) < 1e-6, "0.3 s at half speed")
    _ = s.frame_at(0.59)
    assert_equal(s.presented(id).value().opacity, 0.0)
    _ = s.frame_at(0.7)
    assert_true(s.presented(id).value().opacity > 0.0, "entering after 0.6 s")


def test_enter_removed_while_waiting_unseen_goes_at_once() raises:
    var s = scene()
    var id = NodeId(1)
    s.insert_delayed(id, spec(), Mount.Animated, 0.3)
    _ = s.frame_at(0.1)
    s.remove(id)
    var out = s.frame_at(0.11)
    var gone = False
    for e in out.exited:
        if e == id:
            gone = True
    assert_true(gone, "nothing showed, so there is no exit to play")
    assert_true(not s.frame_at(0.5).animating, "the cancelled start never runs")


def test_enter_a_visible_insertion_effect_fades_out_from_where_it_waits() raises:
    var s = scene()
    var id = NodeId(1)
    s.insert_delayed(id, slide_spec(), Mount.Animated, 0.3)
    _ = s.frame_at(0.1)
    assert_equal(s.presented(id).value().rect.y, RISE)
    assert_equal(s.presented(id).value().opacity, 1.0)
    s.remove(id)
    var last: Float32 = 1.0
    for item in trace(s, 0.1, 0.25, id):
        assert_equal(item[1], 0.0)
        assert_true(item[2] <= last, "fades out")
        last = item[2]
    assert_true(last < 1.0, "faded")


def test_enter_now_lands_a_waiting_entrance() raises:
    var s = scene()
    var id = NodeId(1)
    s.insert_delayed(id, spec(), Mount.Animated, 0.3)
    _ = s.frame_at(0.1)
    s.land_waiting(id)
    var out = s.frame_at(0.11)
    assert_true(not out.animating, "landed")
    var p = s.presented(id).value()
    assert_equal(p.rect.y, 0.0)
    assert_equal(p.opacity, 1.0)
    assert_true(p.phase == Phase.Present(), "present")


def test_enter_reduce_motion_keeps_the_delay_and_only_fades() raises:
    var s = scene()
    s.set_reduced_motion(True)
    var id = NodeId(1)
    s.insert_delayed(id, spec(), Mount.Animated, 0.3)
    var steps = trace(s, 0.0, 1.0, id)
    var shown: Float64 = -1.0
    for item in steps:
        assert_equal(item[1], 1.0, "nothing travels")
        if item[0] < 0.3 - 1e-9:
            assert_equal(item[2], 0.0, "the fade waits")
        if shown < 0.0 and item[2] >= 1.0:
            shown = item[0]
    assert_true(shown > 0.3 and shown < 0.6, "the short fade, after the delay")


def test_enter_a_staggered_list_of_five_enters_in_order() raises:
    var s = scene()
    var stagger = Stagger(0.05)
    for i in range(5):
        s.insert_delayed(NodeId(UInt64(i + 1)), spec(), Mount.Animated, stagger.delay(i, 5))
    var starts = List[Float64]()
    for _ in range(5):
        starts.append(-1.0)
    var t: Float64 = 0.0
    while t < 1.5:
        _ = s.frame_at(t)
        for i in range(5):
            var p = s.presented(NodeId(UInt64(i + 1))).value()
            var offset = 1.0 - p.rect.y / RISE
            assert_true(abs(offset - p.opacity) < 2e-3, "row offset matches opacity")
            if p.opacity > 0.0 and starts[i] < 0.0:
                starts[i] = t
        t += 1.0 / HZ
    for i in range(4):
        assert_true(starts[i] >= 0.0 and starts[i + 1] >= 0.0, "every row enters")
        assert_true(abs(starts[i + 1] - starts[i] - 0.05) < 1.5 / HZ, "row starts 50 ms after the previous")


# ---- exit_delay.rs ----


def test_exit_holds_whole_then_matches_plain_remove_frame_for_frame() raises:
    var s = scene()
    var delayed = NodeId(1)
    var plain = NodeId(2)
    s.insert(delayed, spec(), Mount.Initial)
    s.insert(plain, spec(), Mount.Initial)
    _ = s.frame_at(0.0)

    s.remove_delayed(delayed, 0.25)

    var t: Float64 = 0.0
    while t < 0.25 - 1e-9:
        var out = s.frame_at(t)
        assert_true(len(out.exited) == 0, "not exited yet")
        var p = s.presented(delayed).value()
        assert_true(is_exiting(Optional[Phase](p.phase), 1), "phase is exiting")
        assert_equal(p.rect.y, 0.0)
        assert_equal(p.opacity, 1.0)
        assert_true(abs(waiting(s).value() - 0.25) < 1e-6, "due at 0.25")
        t += 1.0 / HZ

    s.set_time(0.25)
    s.remove(plain)
    var saw_moving = False
    for step in range(180):
        var now = 0.25 + Float64(step) / HZ
        var out = s.frame_at(now)
        var d_exited = False
        var p_exited = False
        for e in out.exited:
            if e == delayed:
                d_exited = True
            if e == plain:
                p_exited = True
        assert_true(d_exited == p_exited, "delayed and plain exits retire on the same frame")
        var a = s.presented(delayed)
        var b = s.presented(plain)
        if a and b:
            var av = a.value()
            var bv = b.value()
            assert_true(abs(av.rect.y - bv.rect.y) < 1e-5, "y matches plain remove")
            assert_true(abs(av.opacity - bv.opacity) < 1e-5, "opacity matches plain remove")
            assert_true(abs(av.transform.scale.x - bv.transform.scale.x) < 1e-5, "scale matches plain remove")
            if av.opacity < 0.9:
                saw_moving = True
        elif not a and not b:
            break
        else:
            assert_true(False, "presence diverged")
    assert_true(saw_moving, "exit actually played")
    assert_true(not s.contains(delayed) and not s.contains(plain), "both nodes retired")
    assert_true(not waiting(s), "no waiting left")


def test_exit_only_waiting_reports_waiting_until_and_clears_when_exit_starts() raises:
    var s = scene()
    var id = NodeId(1)
    s.insert(id, spec(), Mount.Initial)
    _ = s.frame_at(0.0)
    s.remove_delayed(id, 0.25)
    _ = s.frame_at(0.1)
    assert_true(abs(waiting(s).value() - 0.25) < 1e-6, "waiting until 0.25")
    _ = s.frame_at(0.26)
    assert_true(not waiting(s), "the exit moves")
    assert_true(not s.frame_at(2.0).animating, "settled after the exit finishes")
    assert_true(not s.contains(id), "gone")


def test_exit_node_clock_stretches_the_exit_delay() raises:
    var s = scene()
    var id = NodeId(1)
    s.insert(id, spec(), Mount.Initial)
    _ = s.frame_at(0.0)
    s.set_time_scale(id, 0.5)
    s.remove_delayed(id, 0.3)
    _ = s.frame_at(0.1)
    assert_true(abs(waiting(s).value() - 0.6) < 1e-6, "0.3 s at half speed")
    _ = s.frame_at(0.59)
    var held = s.presented(id).value()
    assert_true(held.rect.y == 0.0 and held.opacity == 1.0, "still waiting at 0.59 s")
    _ = s.frame_at(0.7)
    var leaving = s.presented(id).value()
    assert_true(leaving.opacity < 1.0 and leaving.rect.y > 0.0, "leaving after 0.6 s")


def test_exit_reduce_motion_keeps_delay_and_only_fades() raises:
    var s = scene()
    s.set_reduced_motion(True)
    var id = NodeId(1)
    s.insert(id, spec(), Mount.Initial)
    _ = s.frame_at(0.0)
    s.remove_delayed(id, 0.3)
    var gone: Float64 = -1.0
    var t: Float64 = 0.0
    while t <= 1.0 + 1e-9:
        var out = s.frame_at(t)
        var exited = False
        for e in out.exited:
            if e == id:
                exited = True
        var p = s.presented(id)
        if p:
            assert_equal(p.value().rect.y, 0.0, "nothing travels under Reduce Motion")
            if t < 0.3 - 1e-9:
                assert_equal(p.value().opacity, 1.0, "the fade waits")
        if exited:
            gone = t
            break
        t += 1.0 / HZ
    assert_true(gone > 0.3 and gone < 0.6, "short fade ends after the delay")


def test_exit_reinsert_while_waiting_cancels_exit_cleanly() raises:
    var s = scene()
    var id = NodeId(1)
    s.insert(id, spec(), Mount.Initial)
    _ = s.frame_at(0.0)
    s.remove_delayed(id, 0.25)
    _ = s.frame_at(0.1)
    assert_true(is_exiting(s.phase(id), 1), "exiting while waiting")
    assert_true(abs(waiting(s).value() - 0.25) < 1e-6, "waiting until 0.25")
    s.insert(id, spec(), Mount.Animated)
    assert_true(s.phase(id).value() == Phase.Present(), "revived while waiting lands present")
    assert_true(len(s.exiting()) == 0, "no exiting nodes")
    assert_true(not waiting(s), "waiting cleared")
    for tt in [0.11, 0.25, 0.5]:
        var out = s.frame_at(tt)
        assert_true(not out.animating, "nothing animates after cancelling the waiting exit")
        assert_true(len(out.exited) == 0, "cancelled exit never runs")
        var p = s.presented(id).value()
        assert_true(p.rect.y == 0.0 and p.opacity == 1.0 and p.phase == Phase.Present(), "present")


def test_exit_removing_while_entering_ignores_exit_delay() raises:
    var s = scene()
    var delayed = NodeId(1)
    var plain = NodeId(2)
    s.insert(delayed, spec(), Mount.Animated)
    s.insert(plain, spec(), Mount.Animated)
    _ = s.frame_at(0.05)
    var before = s.presented(delayed).value().opacity
    assert_true(before > 0.0 and before < 1.0, "mid-entrance")
    assert_true(abs(s.presented(plain).value().opacity - before) < 1e-6, "plain matches")

    s.remove_delayed(delayed, 0.3)
    s.remove(plain)
    assert_true(not waiting(s), "mid-entrance removal ignores exit_delay")
    assert_true(is_exiting(s.phase(delayed), 1), "delayed exiting")
    assert_true(is_exiting(s.phase(plain), 1), "plain exiting")

    # Skipping the exit delay matches plain `remove` frame for frame, then fades to retirement
    # well ahead of the skipped 0.3 s delay.
    var prev_opacity = before
    var turning_down = False
    var fell_below: Float64 = -1.0
    var retired: Float64 = -1.0
    for step in range(180):
        var now = 0.05 + Float64(step) / HZ
        var out = s.frame_at(now)
        var d_exited = False
        var p_exited = False
        for e in out.exited:
            if e == delayed:
                d_exited = True
            if e == plain:
                p_exited = True
        assert_true(d_exited == p_exited, "delayed and plain mid-entrance exits retire on the same frame")
        var a = s.presented(delayed)
        var b = s.presented(plain)
        if a and b:
            var av = a.value()
            var bv = b.value()
            assert_true(av.phase == bv.phase, "phase matches")
            assert_true(abs(av.rect.y - bv.rect.y) < 1e-5, "y matches plain remove")
            assert_true(abs(av.opacity - bv.opacity) < 1e-5, "opacity matches plain remove")
            assert_true(abs(av.transform.scale.x - bv.transform.scale.x) < 1e-5, "scale matches plain remove")
            if step > 0:
                if av.opacity < prev_opacity:
                    turning_down = True
                elif turning_down:
                    assert_true(av.opacity <= prev_opacity + 1e-6, "opacity does not climb back after turnaround")
                if fell_below < 0.0 and av.opacity < before - 1e-3:
                    fell_below = now
            prev_opacity = av.opacity
        elif not a and not b:
            assert_true(d_exited and p_exited, "retirement frame reports both nodes exited")
            retired = now
            break
        else:
            assert_true(False, "presence diverged")
    assert_true(turning_down, "exiting spring reversed cleanly past the C1 turnaround")
    assert_true(fell_below >= 0.0 and fell_below < 0.15, "dropped below the removal opacity promptly")
    assert_true(retired >= 0.0 and retired < 0.05 + 0.3, "retired before the skipped delay would have ended")
    assert_true(not s.contains(delayed) and not s.contains(plain), "both nodes retired")
    assert_true(not waiting(s), "no waiting left")

    var s2 = scene()
    var unseen = NodeId(3)
    s2.insert_delayed(unseen, spec(), Mount.Animated, 0.3)
    _ = s2.frame_at(0.1)
    s2.remove_delayed(unseen, 0.3)
    var out2 = s2.frame_at(0.11)
    var u_gone = False
    for e in out2.exited:
        if e == unseen:
            u_gone = True
    assert_true(u_gone, "unseen waiting entrance unmounts at once")


def test_exit_non_positive_and_non_finite_delays_start_immediately() raises:
    var bads: List[Float32] = [0.0, -0.5, nan[DType.float32](), inf[DType.float32](), -inf[DType.float32]()]
    for k in range(len(bads)):
        var s = scene()
        var id = NodeId(1)
        s.insert(id, spec(), Mount.Initial)
        _ = s.frame_at(0.0)
        s.remove_delayed(id, bads[k])
        assert_true(not waiting(s), "delay must not wait")
        _ = s.frame_at(0.05)
        assert_true(s.presented(id).value().opacity < 1.0, "starts exiting at once")


def test_exit_staggered_list_of_five_leaves_in_order() raises:
    var s = scene()
    for i in range(5):
        s.insert(NodeId(UInt64(i + 1)), spec(), Mount.Initial)
    _ = s.frame_at(0.0)
    var stagger = Stagger(0.05)
    for i in range(5):
        s.remove_delayed(NodeId(UInt64(i + 1)), stagger.delay(i, 5))
    var starts = List[Float64]()
    for _ in range(5):
        starts.append(-1.0)
    var t: Float64 = 0.0
    while t < 1.5:
        _ = s.frame_at(t)
        for i in range(5):
            var p = s.presented(NodeId(UInt64(i + 1)))
            if p:
                var pv = p.value()
                var offset = 1.0 - pv.rect.y / RISE
                assert_true(abs(offset - pv.opacity) < 2e-3, "row offset matches opacity")
                if pv.opacity < 1.0 and starts[i] < 0.0:
                    starts[i] = t
        t += 1.0 / HZ
    for i in range(4):
        assert_true(starts[i] >= 0.0 and starts[i + 1] >= 0.0, "every row leaves")
        assert_true(abs(starts[i + 1] - starts[i] - 0.05) < 1.5 / HZ, "row leaves 50 ms after the previous")
    for i in range(5):
        assert_true(not s.contains(NodeId(UInt64(i + 1))), "row retired")
    assert_true(not waiting(s), "no waiting left")


def test_exit_split_opacity_motion_honors_exit_delay_and_cancels_on_reinsert() raises:
    var s = scene()
    var id = NodeId(1)
    s.set_transition_opacity_motion(id, Anim.from_curve(Curve.linear(0.2)), Anim.from_curve(Curve.linear(0.2)))
    s.insert(id, spec(), Mount.Initial)
    _ = s.frame_at(0.0)

    s.remove_delayed(id, 0.2)
    _ = s.frame_at(0.1)
    assert_true(abs(waiting(s).value() - 0.2) < 1e-6, "waiting until 0.2")
    assert_equal(s.presented(id).value().opacity, 1.0)

    # Re-inserting while both spatial and opacity tracks wait cancels both cleanly.
    s.insert(id, spec(), Mount.Animated)
    assert_true(s.phase(id).value() == Phase.Present(), "present")
    assert_true(not waiting(s), "waiting cleared")
    assert_true(not s.frame_at(0.11).animating, "nothing moves at 0.11")
    assert_true(not s.frame_at(0.5).animating, "nothing moves at 0.5")

    # Removing again plays both tracks after the delay.
    s.remove_delayed(id, 0.2)
    _ = s.frame_at(0.69)
    var held = s.presented(id).value()
    assert_true(held.rect.y == 0.0 and held.opacity == 1.0, "held whole before the delay ends")
    _ = s.frame_at(0.8)
    var mid = s.presented(id).value()
    assert_true(mid.rect.y > 0.0 and abs(mid.opacity - 0.5) < 0.05, "mid exit")
    _ = s.frame_at(1.2)
    assert_true(not s.contains(id), "retired")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
