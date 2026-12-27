# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden output for the Scene (mirror of the Rust scratch crate `golden_scene`); float bits compared."""
from rune_motion.curve import Anim
from rune_motion.props import *
from rune_motion.scene import Scene, FrameOutput
from rune_motion.scene_types import *
from rune_motion.tokens import SETTLE, POP, SMOOTH, DRIFT, SNAP, REFLOW
from rune_motion.transition import Transition, Edge
from rune_motion.value import Color, Corners, F32, Rect, Vec2


def b(x: Float32) -> UInt32:
    return x.to_bits[DType.uint32]()


def dump_p(k: Int, p: Presented):
    var pa: Int
    var ph = UInt32(0)
    match p.phase:
        case Phase.Present():
            pa = 0
        case Phase.Entering():
            pa = 1
        case Phase.Exiting(g):
            pa = 2
            ph = g
    var par = Int64(-1)
    if p.parent:
        par = Int64(p.parent.value().v)
    var line = String("P ", k, " ", p.node.v, " ", par)
    line += String(" ", b(p.rect.x), " ", b(p.rect.y), " ", b(p.rect.w), " ", b(p.rect.h), " ", b(p.opacity))
    line += String(" ", b(p.transform.translate.x), " ", b(p.transform.translate.y), " ", b(p.transform.scale.x))
    line += String(" ", b(p.transform.scale.y), " ", b(p.transform.rotate), " ", b(p.anchor.x), " ", b(p.anchor.y), " ", b(p.blur))
    for j in range(4):
        line += String(" ", b(p.radius.v[j]))
    line += String(" ", b(p.fill.r), " ", b(p.fill.g), " ", b(p.fill.b), " ", b(p.fill.a))
    for j in range(4):
        line += String(" ", b(p.mask.inset.v[j]))
    for j in range(4):
        line += String(" ", b(p.mask.feather.v[j]))
    line += String(" ", pa, " ", ph, " ", 1 if p.in_flow else 0, " ", p.flags, " ", b(p.draw), " 0 0 0")
    print(line)


def rect_s(r: Optional[Rect]) -> String:
    if r:
        var x = r.value()
        return String(b(x.x), " ", b(x.y), " ", b(x.w), " ", b(x.h))
    return "- - - -"


def dump_q(k: Int, s: Scene, ids: List[UInt64]):
    for j in range(len(ids)):
        var i = ids[j]
        var id = NodeId(i)
        print(
            String(
                "Q ", k, " ", i, " ", 1 if s.contains(id) else 0, " | ", rect_s(s.rest(id)), " | ",
                rect_s(s.exact_rect(id)), " | ", rect_s(s.world(id)),
            )
        )


def spec(x: Float32, y: Float32, w: Float32, h: Float32) -> NodeSpec:
    return NodeSpec(Rect(x, y, w, h))


def sm() -> Anim:
    return Anim.from_spring(SMOOTH())


def scenario(tag: String, scale: Float32, reduced: Bool):
    print(String("S ", tag))
    var s = Scene()
    s.set_pixel_scale(scale)
    s.set_reduced_motion(reduced)
    var ids: List[UInt64] = [1, 2, 3, 4, 5, 6, 7, 8]
    s.insert(NodeId(1), spec(0.0, 0.0, 400.0, 300.0), Mount.Initial)
    s.insert(
        NodeId(2),
        spec(10.3, 10.7, 100.0, 50.0).with_parent(NodeId(1)).with_fill(Color.hex(0xFF3B30)).with_radius(Corners.all(6.0)),
        Mount.Initial,
    )
    s.insert(NodeId(3), spec(130.0, 10.0, 100.0, 50.0).with_parent(NodeId(1)).with_transition(Transition.scale(0.9)), Mount.Animated)
    s.insert(NodeId(4), spec(5.0, 5.0, 40.0, 20.0).with_parent(NodeId(3)).with_transition(Transition.slide()), Mount.Animated)
    s.insert_delayed(
        NodeId(5),
        spec(10.0, 100.0, 200.0, 80.0).with_parent(NodeId(1)).with_transition(Transition.blur_replace()),
        Mount.Animated,
        0.1,
    )
    for k in range(331):
        var t = Float64(k) / 60.0
        s.set_time(t)
        if k == 10:
            s.set_frame(NodeId(2), Rect(60.0, 40.0, 160.0, 90.0), LayoutAnim.from_spring(SMOOTH()))
        elif k == 15:
            s.animate(NodeId(2), prop_OPACITY(), F32(0.4), Anim.from_spring(SETTLE()))
        elif k == 25:
            s.set_frame(NodeId(1), Rect(0.0, 0.0, 500.0, 320.0), LayoutAnim.from_spring(SMOOTH()))
        elif k == 40:
            s.remove(NodeId(3))
        elif k == 60:
            s.insert(
                NodeId(6),
                spec(300.0, 200.0, 80.0, 60.0).with_parent(NodeId(1)).with_transition(Transition.push(Edge.Leading)),
                Mount.Animated,
            )
        elif k == 70:
            s.remove(NodeId(5))
        elif k == 90:
            s.set_ride_trailing(NodeId(2), True)
        elif k == 95:
            s.set_frame(NodeId(1), Rect(0.0, 0.0, 600.0, 320.0), LayoutAnim.from_spring(SMOOTH()))
        elif k == 100:
            s.animate(NodeId(2), prop_ROTATION(), F32(1.2), Anim.from_spring(POP()))
        elif k == 105:
            s.animate(NodeId(2), prop_SCALE(), F32(1.3), Anim.from_spring(POP()))
        elif k == 110:
            s.animate(NodeId(2), prop_OFFSET(), Vec2(7.5, -3.25), Anim.from_spring(DRIFT()))
        elif k == 120:
            s.insert(
                NodeId(3),
                spec(130.0, 10.0, 100.0, 50.0).with_parent(NodeId(1)).with_transition(Transition.reveal(Edge.Leading)),
                Mount.Animated,
            )
        elif k == 130:
            s.remove(NodeId(6))
        elif k == 133:
            s.insert(
                NodeId(6),
                spec(300.0, 200.0, 80.0, 60.0).with_parent(NodeId(1)).with_transition(Transition.push(Edge.Leading)),
                Mount.Animated,
            )
        elif k == 150:
            s.insert(
                NodeId(7),
                spec(200.0, 150.0, 60.0, 60.0).with_parent(NodeId(1)).with_fill(Color.hex(0x007AFF)).with_radius(Corners.all(12.0)),
                Mount.Initial,
            )
        elif k == 155:
            s.match_geometry(NodeId(2), NodeId(7), LayoutAnim.from_spring(SMOOTH()).screen())
        elif k == 170:
            s.insert(NodeId(8), spec(20.0, 220.0, 50.0, 50.0).with_parent(NodeId(1)), Mount.Initial)
            s.launch(NodeId(8), Rect(300.0, 0.0, 20.0, 20.0), LayoutAnim.from_spring(SMOOTH()).screen())
        elif k == 175:
            s.set_frame(NodeId(1), Rect(0.0, 10.0, 500.0, 300.0), LayoutAnim.from_spring(REFLOW()))
        elif k == 200:
            s.set_frame(NodeId(8), Rect(60.0, 200.0, 70.0, 40.0), LayoutAnim.from_spring(SMOOTH()).screen())
        elif k == 210:
            s.set_frame(NodeId(7), Rect(220.0, 160.0, 80.0, 40.0), LayoutAnim.from_spring(SMOOTH()).width_leads())
        elif k == 220:
            s.set_frame(
                NodeId(7),
                Rect(260.0, 120.0, 80.0, 40.0),
                LayoutAnim.from_spring(SMOOTH()).with_lead(Anim.from_spring(SNAP()), Anim.from_spring(SETTLE())),
            )
        elif k == 250:
            s.set(NodeId(7), prop_OPACITY(), F32(0.5))
        elif k == 260:
            s.remove(NodeId(1))
        var out = s.frame()
        print(String("F ", k, " ", len(out.changed), " ", len(out.exited), " ", len(out.events), " ", 1 if out.animating else 0))
        for j in range(len(out.changed)):
            dump_p(k, out.changed[j])
        for j in range(len(out.exited)):
            print(String("X ", k, " ", out.exited[j].v))
        dump_q(k, s, ids)


def main():
    scenario("a2", 2.0, False)
    scenario("a3", 3.0, False)
    scenario("a1r", 1.0, True)
