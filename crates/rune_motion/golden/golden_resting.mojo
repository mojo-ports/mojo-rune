# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/resting.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden output for the resting tier (mirror of the Rust scratch crate `g58`); float bits compared."""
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
        var sp = String("- - - - - -")
        var spo = s.exact_scroll_pose(id)
        if spo:
            var t = spo.value()
            sp = String(b(t[0].x), " ", b(t[0].y), " ", b(t[0].w), " ", b(t[0].h), " ", t[1].to_bits[DType.uint64](), " ", b(t[2]))
        var op = String("-")
        var og = s.get(id, prop_OPACITY())
        if og:
            op = String(b(og.value().v))
        var fr = String("- - - -")
        var fg = s.get(id, prop_FRAME())
        if fg:
            fr = rect_s(Optional[Rect](fg.value()))
        var at = 1 if s.is_resting_at(id, Rect(8.0, 20.0, 50.0, 20.0)) else 0
        print(
            String(
                "Q ", k, " ", i, " ", 1 if s.contains(id) else 0, " ", 1 if s.is_resting(id) else 0, " ",
                1 if s.is_pose_settled(id) else 0, " ", at, " | ", rect_s(s.rest(id)), " | ",
                rect_s(s.exact_rect(id)), " | ", rect_s(s.world(id)), " | ", sp, " | ", op, " | ", fr, " | ",
                1 if s.presented(id) else 0,
            )
        )


def spec(x: Float32, y: Float32, w: Float32, h: Float32) -> NodeSpec:
    return NodeSpec(Rect(x, y, w, h))


def lazy(mut s: Scene, id: UInt64, par: Optional[UInt64], r: Rect, op: Float32, rad: Float32, t: Optional[Transition]):
    var p = Optional[NodeId]()
    if par:
        p = Optional[NodeId](NodeId(par.value()))
    _ = s.insert_lazy_resting(NodeId(id), p, Optional[UInt32](), r, op, Corners.all(rad), Color.TRANSPARENT(), t, False, 0.0)


def sm() -> Anim:
    return Anim.from_spring(SMOOTH())


def scenario(tag: String, scale: Float32):
    print(String("S ", tag))
    var s = Scene()
    s.set_pixel_scale(scale)
    var ids: List[UInt64] = [1, 2, 3, 4, 5, 6, 7, 10, 11, 12, 13, 14, 20, 21, 22, 23, 24, 30, 31]
    var none = Optional[Transition]()
    lazy(s, 1, Optional[UInt64](), Rect(0.0, 0.0, 400.0, 300.0), 1.0, 0.0, none)
    lazy(s, 2, Optional[UInt64](1), Rect(10.3, 10.7, 100.0, 50.0), 1.0, 6.0, none)
    lazy(s, 3, Optional[UInt64](1), Rect(130.0, 10.0, 100.0, 50.0), 0.8, 0.0, none)
    lazy(s, 4, Optional[UInt64](1), Rect(8.0, 20.0, 50.0, 20.0), 1.0, 0.0, none)
    lazy(s, 5, Optional[UInt64](2), Rect(4.0, 6.0, 40.0, 16.0), 1.0, 2.0, none)
    lazy(s, 6, Optional[UInt64](2), Rect(4.0, 26.0, 40.0, 16.0), 1.0, 0.0, none)
    lazy(s, 7, Optional[UInt64](5), Rect(1.5, 1.5, 10.0, 10.0), 1.0, 0.0, none)
    s.insert(NodeId(10), spec(0.0, 300.0, 400.0, 200.0), Mount.Initial)
    for k in range(3):
        lazy(s, UInt64(11 + k), Optional[UInt64](10), Rect(8.0, 10.0 + 30.0 * Float32(k), 200.0, 18.0), 1.0, 0.0, none)
    lazy(s, 14, Optional[UInt64](11), Rect(2.0, 2.0, 20.0, 10.0), 1.0, 0.0, none)
    lazy(s, 20, Optional[UInt64](), Rect(500.0, 0.0, 100.0, 100.0), 1.0, 0.0, none)
    lazy(s, 21, Optional[UInt64](20), Rect(5.0, 5.0, 30.0, 30.0), 1.0, 0.0, Optional[Transition](Transition.scale(0.9)))
    lazy(s, 22, Optional[UInt64](20), Rect(40.0, 5.0, 30.0, 30.0), 1.0, 0.0, Optional[Transition](Transition.identity()))
    lazy(s, 23, Optional[UInt64](20), Rect(5.0, 40.0, 30.0, 30.0), 1.0, 0.0, Optional[Transition](Transition.scale_anchor(0.9, Vec2(0.0, 0.0))))
    print(String("N a ", s.resting_len(), " ", s.materialized_len()))
    for k in range(151):
        var t = Float64(k) / 60.0
        s.set_time(t)
        if k == 2:
            s.set_frame(NodeId(4), Rect(20.0, 20.0, 50.0, 20.0), LayoutAnim.INSTANT())
            print(String("N pre-q ", 1 if s.is_resting_at(NodeId(4), Rect(20.0, 20.0, 50.0, 20.0)) else 0))
        elif k == 3:
            s.land_frame(NodeId(3), Rect(131.0, 11.0, 100.0, 50.0))
            s.set_frame(NodeId(6), Rect(4.0, 26.0, 50.0, 16.0), LayoutAnim.INSTANT())
        elif k == 4:
            s.set_frame(NodeId(10), Rect(0.0, 300.0, 500.0, 260.0), LayoutAnim.INSTANT())
        elif k == 6:
            s.animate(NodeId(3), prop_OPACITY(), F32(0.8), sm())
            s.animate(NodeId(4), prop_SCALE(), F32(1.0), sm())
        elif k == 8:
            s.animate(NodeId(4), prop_OPACITY(), F32(0.5), sm())
        elif k == 10:
            s.set_frame(NodeId(2), Rect(60.0, 40.0, 160.0, 90.0), LayoutAnim.from_spring(SMOOTH()))
        elif k == 12:
            s.set_frame(NodeId(10), Rect(0.0, 310.0, 500.0, 260.0), LayoutAnim.from_spring(SMOOTH()))
        elif k == 20:
            s.set(NodeId(12), prop_OPACITY(), F32(0.5))
            s.snap(NodeId(13), prop_RADIUS(), Corners.all(3.0))
        elif k == 25:
            s.set_transition(NodeId(22), Transition.scale(0.8))
            s.set_transition(NodeId(21), Transition.scale(0.9))
        elif k == 30:
            s.set_transition(NodeId(24), Transition.identity())
            s.set_transition(NodeId(23), Transition.opacity())
        elif k == 35:
            s.remove(NodeId(6))
            s.unmount(NodeId(3))
        elif k == 38:
            lazy(s, 24, Optional[UInt64](20), Rect(60.0, 60.0, 20.0, 20.0), 1.0, 0.0, none)
        elif k == 40:
            s.set_pixel_scale(scale + 1.0)
        elif k == 45:
            s.set_ride_trailing(NodeId(13), False)
            s.set_ride_vertical(NodeId(12), 0.0)
            s.set_ride_trailing(NodeId(13), True)
        elif k == 50:
            _ = s.store_mut().animate(NodeId(24), prop_OPACITY(), F32(0.2), sm())
        elif k == 60:
            s.match_geometry(NodeId(21), NodeId(22), LayoutAnim.from_spring(SMOOTH()))
        elif k == 70:
            s.insert(NodeId(30), spec(1.0, 1.0, 10.0, 10.0).with_parent(NodeId(1)), Mount.Initial)
            lazy(s, 31, Optional[UInt64](30), Rect(0.0, 0.0, 5.0, 5.0), 1.0, 0.0, none)
        elif k == 72:
            s.set_frame(NodeId(1), Rect(0.0, 0.0, 420.0, 300.0), LayoutAnim.INSTANT())
        elif k == 75:
            s.set_frame(NodeId(1), Rect(3.0, 0.0, 420.0, 300.0), LayoutAnim.INSTANT())
        elif k == 80:
            s.reenter(NodeId(14))
        elif k == 90:
            s.unmount(NodeId(10))
        elif k == 100:
            s.set_pixel_scale(scale)
        var out = s.frame()
        print(String("F ", k, " ", len(out.changed), " ", len(out.exited), " ", len(out.events), " ", 1 if out.animating else 0, " ", s.resting_len(), " ", s.materialized_len()))
        for j in range(len(out.changed)):
            dump_p(k, out.changed[j])
        for j in range(len(out.exited)):
            print(String("X ", k, " ", out.exited[j].v))
        var pc = s.paint_changed()
        for j in range(len(pc)):
            print(String("C ", k, " ", pc[j].v))
        dump_q(k, s, ids)


def rnd(mut x: UInt64) -> UInt64:
    x = x * 6364136223846793005 + 1442695040888963407
    return x >> 33


def rrect(mut x: UInt64) -> Rect:
    var a = Float32(rnd(x) % 80) * 0.25
    var b2 = Float32(rnd(x) % 80) * 0.25
    var w = Float32(rnd(x) % 40 + 4) * 0.5
    var h = Float32(rnd(x) % 40 + 4) * 0.5
    return Rect(a, b2, w, h)


def fuzz(seed: UInt64):
    print(String("S fuzz", seed))
    var x = seed
    var s = Scene()
    var all = List[UInt64]()
    var next_id = UInt64(1)
    for k in range(220):
        s.set_time(Float64(k) / 60.0)
        var nops = rnd(x) % 4
        for _ in range(Int(nops)):
            var op = rnd(x) % 20
            var pick = UInt64(0)
            if len(all) > 0:
                pick = all[Int(rnd(x)) % len(all)]
            var par = Optional[UInt64]()
            if not (len(all) == 0 or rnd(x) % 5 == 0):
                par = Optional[UInt64](all[Int(rnd(x)) % len(all)])
            print(String("O ", k, " ", op, " ", pick))
            if op == 0 or op == 1 or op == 2 or op == 12:
                var r = rrect(x)
                var id = next_id
                next_id += 1
                all.append(id)
                if op == 12:
                    var sp = NodeSpec(r)
                    if par:
                        sp = sp^.with_parent(NodeId(par.value()))
                    s.insert(NodeId(id), sp, Mount.Initial)
                else:
                    var t = Optional[Transition]()
                    var tc = rnd(x) % 4
                    if tc == 0:
                        t = Optional[Transition](Transition.identity())
                    elif tc == 1:
                        t = Optional[Transition](Transition.scale(0.9))
                    var pp = Optional[NodeId]()
                    if par:
                        pp = Optional[NodeId](NodeId(par.value()))
                    _ = s.insert_lazy_resting(NodeId(id), pp, Optional[UInt32](), r, 1.0, Corners.all(1.0), Color.TRANSPARENT(), t, False, 0.0)
            elif op == 3:
                var r = rrect(x)
                s.set_frame(NodeId(pick), r, LayoutAnim.INSTANT())
            elif op == 4:
                var r = rrect(x)
                s.land_frame(NodeId(pick), r)
            elif op == 5:
                var r = rrect(x)
                s.set_frame(NodeId(pick), r, LayoutAnim.from_spring(SMOOTH()))
            elif op == 6:
                var v = Float32(1.0) if rnd(x) % 2 == 0 else Float32(0.5)
                s.animate(NodeId(pick), prop_OPACITY(), F32(v), sm())
            elif op == 7:
                var v = Float32(1.0) if rnd(x) % 2 == 0 else Float32(0.25)
                s.set(NodeId(pick), prop_OPACITY(), F32(v))
            elif op == 8:
                s.remove(NodeId(pick))
            elif op == 9:
                if rnd(x) % 3 == 0:
                    s.unmount(NodeId(pick))
            elif op == 10:
                var tc = rnd(x) % 3
                if tc == 0:
                    s.set_transition(NodeId(pick), Transition.identity())
                elif tc == 1:
                    s.set_transition(NodeId(pick), Transition.scale(0.9))
                else:
                    s.set_transition(NodeId(pick), Transition.opacity())
            elif op == 13:
                s.reenter(NodeId(pick))
            elif op == 14:
                var p2 = UInt64(0)
                if len(all) > 0:
                    p2 = all[Int(rnd(x)) % len(all)]
                s.match_geometry(NodeId(pick), NodeId(p2), LayoutAnim.from_spring(SMOOTH()))
            elif op == 15:
                s.set_ride_trailing(NodeId(pick), rnd(x) % 2 == 0)
            elif op == 16:
                var f = Float32(0.0) if rnd(x) % 2 == 0 else Float32(0.5)
                s.set_ride_vertical(NodeId(pick), f)
            elif op == 17:
                _ = s.store_mut().animate(NodeId(pick), prop_OPACITY(), F32(0.3), sm())
            elif op == 18:
                s.animate(NodeId(pick), prop_RADIUS(), Corners.all(2.0), sm())
            elif op == 19:
                var r = rrect(x)
                s.set_frame(NodeId(pick), r, LayoutAnim.from_spring(SMOOTH()).screen())
            elif op == 11:
                var sc = Float32(1.0) if rnd(x) % 2 == 0 else Float32(2.0)
                s.set_pixel_scale(sc)
        var out = s.frame()
        print(String("F ", k, " ", len(out.changed), " ", len(out.exited), " ", len(out.events), " ", 1 if out.animating else 0, " ", s.resting_len(), " ", s.materialized_len()))
        for j in range(len(out.changed)):
            dump_p(k, out.changed[j])
        for j in range(len(out.exited)):
            print(String("X ", k, " ", out.exited[j].v))
        var pc = s.paint_changed()
        for j in range(len(pc)):
            print(String("C ", k, " ", pc[j].v))
        if k % 10 == 0:
            dump_q(k, s, all)


def main():
    scenario("a2", 2.0)
    scenario("a1", 1.0)
    for sd in range(1, 61):
        fuzz(UInt64(sd) * 7919)
