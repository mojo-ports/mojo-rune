# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/frame_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver for the frame full-walk comparison (mirror of rust/src/main.rs, step for step).

Runs the script of upstream present_dirty_matches_full_walk on one scene, then a seeded 1,000-step tail
(set, animate, set_frame, land_frame, animate opacity, remove, insert, set_pixel_scale, shrink_to_live,
with present() every 5th step). Each step prints the changed list, and the per-id presented, exact, world
and rest values as f32 / f64 bit patterns in decimal. The JSONL motion trace is printed at the end. The
output must equal frame_full_walk.expected.txt, which is the Rust driver's output.
"""
from rune_motion.compact import shrink_to_live
from rune_motion.curve import Anim, Curve
from rune_motion.easing import Easing
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.spring import Spring
from rune_motion.trace import MotionTrace, TraceHeader
from rune_motion.value import Color, Corners, Rect


struct Lcg(Movable):
    var state: Int

    def __init__(out self, seed: Int):
        self.state = seed

    def next(mut self) -> Int:
        self.state = (self.state * 1103515245 + 12345) % 2147483648
        return self.state // 65536


def _b(x: Bool) -> String:
    if x:
        return "true"
    return "false"


def _u32(x: Float32) -> String:
    return String(x.to_bits[DType.uint32]())


def _rect_s(r: Rect) -> String:
    return _u32(r.x) + "," + _u32(r.y) + "," + _u32(r.w) + "," + _u32(r.h)


def _opt_rect_s(o: Optional[Rect]) -> String:
    if o:
        return _rect_s(o.value())
    return "-"


def _pres_s(p: Presented) -> String:
    return (
        String(p.node.v) + " " + _rect_s(p.rect) + " " + _u32(p.opacity) + " "
        + _u32(p.fill.r) + "," + _u32(p.fill.g) + "," + _u32(p.fill.b) + "," + _u32(p.fill.a) + " "
        + _u32(p.transform.scale.x) + "," + _u32(p.transform.rotate)
    )


def dump_ids(scene: Scene, label: String):
    for k in range(1, 31):
        var id = NodeId(UInt64(k))
        var ps = String("-")
        var p = scene.presented(id)
        if p:
            ps = _pres_s(p.value())
        print(
            label + " id " + String(k) + " contains " + _b(scene.contains(id)) + " presented " + ps
            + " exact " + _opt_rect_s(scene.exact_rect(id)) + " world " + _opt_rect_s(scene.world(id))
            + " rest " + _opt_rect_s(scene.rest(id))
        )


def step(mut scene: Scene, t: Float64, label: String, full: Bool) raises:
    var out = scene.frame_at(t)
    print("step " + label + " changed " + String(len(out.changed)))
    for c in range(len(out.changed)):
        print("changed " + _pres_s(out.changed[c]))
    if full:
        dump_ids(scene, label)


def build(mut s: Scene) raises:
    s.insert(NodeId(1), NodeSpec(Rect(0.0, 0.0, 500.0, 400.0)), Mount.Initial)
    s.insert(NodeId(2), NodeSpec(Rect(520.0, 0.0, 300.0, 400.0)), Mount.Initial)
    for p in range(3, 9):
        var root = NodeId(1) if p <= 6 else NodeId(2)
        s.insert(
            NodeId(UInt64(p)),
            NodeSpec(Rect(10.0, Float32(p - 3) * 50.0, 200.0, 40.0)).with_parent(root).with_transition(
                Transition.opacity()
            ),
            Mount.Initial,
        )
    for c in range(9, 21):
        var p = NodeId(UInt64(3 + ((c - 9) % 6)))
        s.insert(
            NodeId(UInt64(c)),
            NodeSpec(Rect(4.0, 4.0, 80.0, 16.0)).with_parent(p).with_fill(Color.rgba(0.2, 0.3, 0.4, 1.0)).with_radius(
                Corners.all(4.0)
            ),
            Mount.Initial,
        )
    for g in range(21, 31):
        var c = NodeId(UInt64(9 + ((g - 21) % 10)))
        s.insert(NodeId(UInt64(g)), NodeSpec(Rect(2.0, 2.0, 20.0, 10.0)).with_parent(c), Mount.Initial)
    s.set_ride_trailing(NodeId(9), True)
    s.set_ride_vertical(NodeId(10), 1.0)


def main() raises:
    var scene = Scene()
    build(scene)

    step(scene, 0.0, "initial_mount", True)
    step(scene, Float64(1.0) / Float64(120.0), "clean_frame_1", True)
    scene.present()
    print("clean_present changed " + String(len(scene.changed())))
    dump_ids(scene, "clean_present")

    scene.set(NodeId(12), prop_FILL(), Color.rgba(0.8, 0.1, 0.2, 1.0))
    scene.set(NodeId(9), prop_RADIUS(), Corners.all(8.0))
    step(scene, Float64(2.0) / Float64(120.0), "sparse_paint_only_set", True)

    scene.set(NodeId(9), prop_FILL(), Color.rgba(0.1, 0.9, 0.3, 1.0))
    scene.set_frame(NodeId(3), Rect(24.0, 0.0, 240.0, 48.0), LayoutAnim.from_spring(Spring.smooth()))
    step(scene, Float64(3.0) / Float64(120.0), "child_paint_dirty_before_parent_dirty", True)
    step(scene, Float64(4.0) / Float64(120.0), "cascading_spring_tick", True)

    var hdr = TraceHeader("test", 800.0, 600.0, 120.0, 1.0)
    scene.set_trace(Optional[MotionTrace](MotionTrace.in_memory(hdr)))
    step(scene, Float64(5.0) / Float64(120.0), "trace_enabled_dirty_all", True)
    scene.land_frame(NodeId(5), Rect(18.0, 102.0, 200.0, 40.0))
    scene.set(NodeId(14), prop_RADIUS(), Corners.all(6.0))
    scene.present()
    dump_ids(scene, "present_after_frame")

    for k in range(6, 120):
        step(scene, Float64(k) / Float64(120.0), "settling " + String(k), False)
    dump_ids(scene, "settled")
    scene.remove(NodeId(8))
    for k in range(40):
        step(scene, 1.1 + Float64(k) / Float64(120.0), "exit " + String(k), False)
    scene.unmount(NodeId(7))
    scene.set_pixel_scale(2.0)
    step(scene, 2.0, "unmount_pixel_scale", True)
    scene.set(NodeId(11), prop_FILL(), Color.rgba(0.5, 0.5, 0.5, 1.0))
    shrink_to_live(scene)
    step(scene, 2.01, "shrink_to_live", True)

    scene.animate(NodeId(11), prop_RADIUS(), Corners.all(12.0), Anim.from_curve(Curve.tween(0.1, Easing.ease_out())))
    step(scene, 2.02, "timed_radius_start", True)
    step(scene, 2.05, "timed_radius_mid", True)

    # Seeded tail. The branch order and the argument order of every call match rust/src/main.rs.
    var rng = Lcg(20261230)
    var scales = List[Float32]()
    scales.append(1.0)
    scales.append(1.5)
    scales.append(2.0)
    var live = List[Int]()
    for k in range(3, 31):
        live.append(k)
    var next_id = 31
    var spring = Spring(0.35, 0.0)
    var t = Float64(2.05)
    for i in range(1000):
        var r = rng.next() % 100
        var label = "tail " + String(i)
        if r < 15 and len(live) > 0:
            var k = rng.next() % len(live)
            var c0 = Float32(rng.next() % 100) / Float32(100.0)
            var c1 = Float32(rng.next() % 100) / Float32(100.0)
            var c2 = Float32(rng.next() % 100) / Float32(100.0)
            scene.set(NodeId(UInt64(live[k])), prop_FILL(), Color.rgba(c0, c1, c2, 1.0))
        elif r < 25 and len(live) > 0:
            var k = rng.next() % len(live)
            var v = Float32(rng.next() % 40)
            scene.animate(
                NodeId(UInt64(live[k])), prop_RADIUS(), Corners.all(v), Anim.from_curve(Curve.tween(0.2, Easing.ease_out()))
            )
        elif r < 35 and len(live) > 0:
            var k = rng.next() % len(live)
            var x = Float32(rng.next() % 700)
            var y = Float32(rng.next() % 500)
            scene.set_frame(NodeId(UInt64(live[k])), Rect(x, y, 120.0, 30.0), LayoutAnim.from_spring(spring))
        elif r < 45 and len(live) > 0:
            var k = rng.next() % len(live)
            var x = Float32(rng.next() % 700)
            var y = Float32(rng.next() % 500)
            scene.land_frame(NodeId(UInt64(live[k])), Rect(x, y, 120.0, 30.0))
        elif r < 50 and len(live) > 0:
            var k = rng.next() % len(live)
            var target = Float32(rng.next() % 100) / Float32(100.0)
            scene.animate(NodeId(UInt64(live[k])), prop_OPACITY(), F32(target), Anim.from_spring(spring))
        elif r < 55 and len(live) > 10:
            var k = rng.next() % len(live)
            var id = live[k]
            live[k] = live[len(live) - 1]
            _ = live.pop()
            scene.remove(NodeId(UInt64(id)))
        elif r < 62 and len(live) < 60:
            var id = next_id
            next_id += 1
            var x = Float32(rng.next() % 500)
            var y = Float32(rng.next() % 400)
            var w = Float32(20 + rng.next() % 100)
            var h = Float32(10 + rng.next() % 40)
            scene.insert(NodeId(UInt64(id)), NodeSpec(Rect(x, y, w, h)).with_parent(NodeId(1)), Mount.Initial)
            live.append(id)
        elif r < 65:
            scene.set_pixel_scale(scales[rng.next() % 3])
        elif r < 70:
            shrink_to_live(scene)
        t += Float64(1.0) / Float64(120.0)
        var full = i % 50 == 49
        step(scene, t, label, full)
        if i % 5 == 4:
            scene.present()
    dump_ids(scene, "tail_end")
    print(scene.trace.value().contents(), end="")
