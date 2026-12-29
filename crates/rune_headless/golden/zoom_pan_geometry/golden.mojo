# Golden driver for the zoom/pan geometry port (step 133.31). Mirrors golden_rust.rs line for line:
# same generator, same call order, same output format. Floats are printed as f32 bit patterns
# (NaN as `nan`). Run by run.sh in this directory.
from std.math import isnan, inf, nan
from rune_headless.zoom_pan.geometry import (
    BOUNDED,
    BOUNDED_TO_VIEWPORT,
    UNBOUNDED,
    FIT_CONTAIN,
    FIT_COVER,
    Placed,
    QuarterTurn,
    Xy,
    Xywh,
    ZoomPanGeom,
    ZoomPanView,
    clamp_axis,
)


struct G(Movable):
    var s: UInt64

    def __init__(out self, seed: UInt64):
        self.s = seed

    def n(mut self) -> UInt64:
        self.s = (self.s * 1103515245 + 12345) % 2147483648
        return self.s

    def v(mut self) -> Float32:
        var k = self.n() % 24
        if k == 0:
            return 0.0
        if k == 1:
            var z = Float32(0.0)
            return -z
        if k == 2:
            return nan[DType.float32]()
        if k == 3:
            return inf[DType.float32]()
        if k == 4:
            return -inf[DType.float32]()
        var m = self.n() % 4001
        return (Float32(Int(m)) - 2000.0) / 16.0


def b(x: Float32) -> String:
    if isnan(x):
        return "nan"
    return String(x.to_bits[DType.uint32]())


def xy(p: Xy) -> String:
    return b(p.x) + " " + b(p.y)


def xywh(r: Xywh) -> String:
    return b(r.x) + " " + b(r.y) + " " + b(r.w) + " " + b(r.h)


def pl(p: Placed) -> String:
    return b(p.scale) + " " + xy(p.pan)


def opt(p: Optional[Placed]) -> String:
    if Bool(p):
        return "S " + pl(p.value())
    return "none"


def bo(x: Bool) -> String:
    if x:
        return "1"
    return "0"


def main():
    var g = G(20260102)
    for _ in range(1500):
        var content = Xy(g.v(), g.v())
        var viewport = Xy(g.v(), g.v())
        var padding = g.v()
        var min_scale = g.v()
        var max_scale = g.v()
        var grows = g.n() % 2 == 0
        var bk = g.n() % 3
        var bounds = BOUNDED
        if bk == 1:
            bounds = BOUNDED_TO_VIEWPORT
        elif bk != 0:
            bounds = UNBOUNDED
        var geom = ZoomPanGeom(content, viewport, padding, min_scale, max_scale, grows, bounds)
        var scale = g.v()
        var pan = Xy(g.v(), g.v())
        var at = Xy(g.v(), g.v())
        var target = g.v()
        var anchor = Xy(g.v(), g.v())
        var from_pan = Xy(g.v(), g.v())
        var from_scale = g.v()
        var world = Xywh(g.v(), g.v(), g.v(), g.v())
        var tk = Int(g.n() % 6) - 2
        var turn = QuarterTurn.from_turns(tk)
        var mode = FIT_CONTAIN
        if g.n() % 2 != 0:
            mode = FIT_COVER
        var view = ZoomPanView.fit()
        if g.n() % 2 != 0:
            view = ZoomPanView.held_at(scale, pan)
        var turn2 = QuarterTurn.from_turns(Int(g.n() % 7) - 3)
        var sz = Xy(g.v(), g.v())
        var off = g.v()
        var size = g.v()
        var vp = g.v()

        var ub = ZoomPanGeom.unbounded(viewport)
        print("unbounded " + xy(ub.room()) + " " + b(ub.fit_scale()))
        print("room " + xy(geom.room()))
        print("rotated " + xy(geom.rotated_content(turn)))
        print("clamp_scale " + b(geom.clamp_scale(scale)))
        print("fit_scale " + b(geom.fit_scale()))
        print("fit_scale_with " + b(geom.fit_scale_with(mode, turn)))
        print("fit_rect " + pl(geom.fit_rect(world)))
        print("fit_rect_rotated " + pl(geom.fit_rect_rotated(world, turn)))
        print("clamp_pan " + xy(geom.clamp_pan(scale, pan)))
        print("clamp_pan_rotated " + xy(geom.clamp_pan_rotated(scale, pan, turn)))
        print("resolve " + pl(geom.resolve(view)))
        print("resolve_with " + pl(geom.resolve_with(view, mode, turn)))
        print("content_origin " + xy(geom.content_origin(scale)))
        print("content_origin_rotated " + xy(geom.content_origin_rotated(scale, turn)))
        print("content_rect " + xywh(geom.content_rect(scale, pan)))
        print("content_rect_rotated " + xywh(geom.content_rect_rotated(scale, pan, turn)))
        print("screen_to_world " + xy(geom.screen_to_world(scale, pan, at)))
        print("screen_to_world_rotated " + xy(geom.screen_to_world_rotated(scale, pan, at, turn)))
        print("world_to_screen " + xy(geom.world_to_screen(scale, pan, at)))
        print("world_to_screen_rotated " + xy(geom.world_to_screen_rotated(scale, pan, at, turn)))
        print("zoom_about " + opt(geom.zoom_about(from_scale, from_pan, target, anchor)))
        print(
            "zoom_about_rotated "
            + opt(geom.zoom_about_rotated(from_scale, from_pan, target, anchor, turn))
        )
        print("overflows " + bo(geom.overflows(scale)))
        print("overflows_rotated " + bo(geom.overflows_rotated(scale, turn)))
        print("clamp_axis " + b(clamp_axis(off, size, vp)))
        print(
            "turn "
            + String(turn.turns())
            + " "
            + String(turn.cw().turns())
            + " "
            + String(turn.ccw().turns())
            + " "
            + String(turn.inverse().turns())
            + " "
            + String(turn.delta_to(turn2).turns())
        )
        print(
            "turn_deg "
            + b(turn.degrees())
            + " "
            + b(turn.radians())
            + " "
            + bo(turn.swaps_axes())
        )
        print("turn_rotated_size " + xy(turn.rotated_size(sz)))
        print("turn_rotate_vec " + xy(turn.rotate_vec(at)))
        print("turn2_rotate_vec " + xy(turn2.rotate_vec(pan)))
