# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/icon/anim/ (golden driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the size constants, estimated_bytes and DashArray helpers for 1200 random CompiledAnims
and 1100 dash arrays, for diff against rust/main.rs. Inputs are exact multiples of 1/16 in [-60, 60),
and the xorshift64 generator and call order match the Rust driver.

Usage: sh crates/rune_text_raster/golden/shared_anim_parse_types/run.sh"""
from std.memory import bitcast
from rune_svg.geom import Transform
from rune_text_raster.icon.convex.geom import V
from rune_text_raster.shared.anim_parse_types import (
    AttrKind, BaseGeom, CompiledAnim, DashArray, El, KeyVal, Op, PaintProps, Spline, Track, TrackValues,
    ATTR_R, ATTR_CX, ATTR_CY, ATTR_RX, ATTR_RY, ATTR_X, ATTR_Y, ATTR_WIDTH, ATTR_HEIGHT, ATTR_X1, ATTR_Y1,
    ATTR_X2, ATTR_Y2, ATTR_OPACITY, ATTR_FILL_OPACITY, ATTR_STROKE_OPACITY, ATTR_STROKE_WIDTH,
    ATTR_STROKE_DASHOFFSET, ATTR_STROKE_DASHARRAY, ATTR_TRANSFORM,
    TK_TRANSLATE, TK_SCALE, TK_ROTATE, TK_SKEW_X, TK_SKEW_Y,
    CALC_LINEAR, CALC_DISCRETE, CALC_SPLINE, CALC_PACED,
    OP_DRAW_SHAPE, GEOM_PATH,
    CAP_BUTT, CAP_SQUARE, CAP_ROUND, JOIN_BEVEL, JOIN_MITER, JOIN_ROUND, FILL_NON_ZERO, FILL_EVEN_ODD,
    SIZE_COMPILED_ANIM, SIZE_OP, SIZE_TRACK, SIZE_EL, SIZE_KEYVAL, SIZE_DASH, SIZE_SPLINE, SIZE_F32,
)


struct Rng(Movable):
    var st: UInt64

    def __init__(out self, seed: UInt64):
        self.st = seed

    def next(mut self) -> UInt64:
        var x = self.st
        x = x ^ (x << 13)
        x = x ^ (x >> 7)
        x = x ^ (x << 17)
        self.st = x
        return x

    def below(mut self, n: Int) -> Int:
        return Int(self.next() % UInt64(n))

    def f(mut self) -> Float32:
        return Float32(self.below(2000)) / 16.0 - 60.0


def opt_f(mut r: Rng) -> Optional[Float32]:
    if r.below(2) == 1:
        return Optional[Float32](r.f())
    return None


def rand_v(mut r: Rng) -> V:
    var x = r.f()
    var y = r.f()
    return V(x, y)


def rand_el(mut r: Rng) -> El:
    var k = r.below(6)
    if k == 0:
        return El.move_to(rand_v(r))
    if k == 1:
        return El.line_to(rand_v(r))
    if k == 2:
        var a = rand_v(r)
        var b = rand_v(r)
        return El.quad_to(a, b)
    if k == 3:
        var a = rand_v(r)
        var b = rand_v(r)
        var c = rand_v(r)
        return El.cubic_to(a, b, c)
    if k == 4:
        var a = rand_v(r)
        var b = rand_v(r)
        var w = r.f()
        return El.conic_to(a, b, w)
    return El.close()


def rand_dash(mut r: Rng) -> DashArray:
    if r.below(4) == 0:
        return DashArray.none()
    var n = 2 * (1 + r.below(16))
    var d = DashArray.zeros(n)
    for i in range(n):
        d.vals[i] = r.f()
    return d^


def rand_transform(mut r: Rng) -> Transform:
    var xx = r.f()
    var xy = r.f()
    var yx = r.f()
    var yy = r.f()
    var x = r.f()
    var y = r.f()
    return Transform(xx, xy, yx, yy, x, y)


def opt_bool(mut r: Rng) -> Optional[Bool]:
    if r.below(2) == 1:
        return Optional[Bool](r.below(2) == 1)
    return None


def rand_paint(mut r: Rng) -> PaintProps:
    var fill = opt_bool(r)
    var stroke = opt_bool(r)
    var stroke_width = opt_f(r)
    var fill_rule: Optional[Int] = None
    if r.below(2) == 1:
        var e = r.below(2) == 1
        fill_rule = Optional[Int](FILL_EVEN_ODD if e else FILL_NON_ZERO)
    var cap: Optional[Int] = None
    if r.below(2) == 1:
        var c = r.below(3)
        cap = Optional[Int](CAP_BUTT if c == 0 else (CAP_SQUARE if c == 1 else CAP_ROUND))
    var join: Optional[Int] = None
    if r.below(2) == 1:
        var j = r.below(3)
        join = Optional[Int](JOIN_BEVEL if j == 0 else (JOIN_MITER if j == 1 else JOIN_ROUND))
    var miter_limit = opt_f(r)
    var fill_opacity = opt_f(r)
    var stroke_opacity = opt_f(r)
    var stroke_dasharray: Optional[DashArray] = None
    if r.below(2) == 1:
        stroke_dasharray = Optional[DashArray](rand_dash(r))
    var stroke_dashoffset = opt_f(r)
    return PaintProps(
        fill, stroke, stroke_width, fill_rule, cap, join, miter_limit, fill_opacity,
        stroke_opacity, stroke_dasharray^, stroke_dashoffset,
    )


def attr_at(k: Int) -> AttrKind:
    if k == 0:
        return AttrKind.plain(ATTR_R)
    if k == 1:
        return AttrKind.plain(ATTR_CX)
    if k == 2:
        return AttrKind.plain(ATTR_CY)
    if k == 3:
        return AttrKind.plain(ATTR_RX)
    if k == 4:
        return AttrKind.plain(ATTR_RY)
    if k == 5:
        return AttrKind.plain(ATTR_X)
    if k == 6:
        return AttrKind.plain(ATTR_Y)
    if k == 7:
        return AttrKind.plain(ATTR_WIDTH)
    if k == 8:
        return AttrKind.plain(ATTR_HEIGHT)
    if k == 9:
        return AttrKind.plain(ATTR_X1)
    if k == 10:
        return AttrKind.plain(ATTR_Y1)
    if k == 11:
        return AttrKind.plain(ATTR_X2)
    if k == 12:
        return AttrKind.plain(ATTR_Y2)
    if k == 13:
        return AttrKind.plain(ATTR_OPACITY)
    if k == 14:
        return AttrKind.plain(ATTR_FILL_OPACITY)
    if k == 15:
        return AttrKind.plain(ATTR_STROKE_OPACITY)
    if k == 16:
        return AttrKind.plain(ATTR_STROKE_WIDTH)
    if k == 17:
        return AttrKind.plain(ATTR_STROKE_DASHOFFSET)
    return AttrKind.plain(ATTR_STROKE_DASHARRAY)


def rand_track(mut r: Rng) -> Track:
    var target = r.below(1000)
    var k = r.below(20)
    var attr: AttrKind
    if k < 19:
        attr = attr_at(k)
    else:
        var tk = r.below(5)
        var kind = TK_TRANSLATE if tk == 0 else (TK_SCALE if tk == 1 else (TK_ROTATE if tk == 2 else (TK_SKEW_X if tk == 3 else TK_SKEW_Y)))
        attr = AttrKind.transform(kind)
    var begin = r.f()
    var dur = opt_f(r)
    var repeat = opt_f(r)
    var freeze = r.below(2) == 1
    var additive_sum = r.below(2) == 1
    var is_set = r.below(2) == 1
    var ck = r.below(4)
    var calc_mode = CALC_LINEAR if ck == 0 else (CALC_DISCRETE if ck == 1 else (CALC_SPLINE if ck == 2 else CALC_PACED))
    var values: TrackValues
    if r.below(3) == 0:
        var n = r.below(5)
        var sv = List[KeyVal]()
        for _ in range(n):
            var len = 1 + r.below(3)
            var a = r.f()
            var b = r.f()
            var c = r.f()
            sv.append(KeyVal(a, b, c, len))
        values = TrackValues(sv^, List[DashArray](), False)
    else:
        var n = r.below(4)
        var dv = List[DashArray]()
        for _ in range(n):
            dv.append(rand_dash(r))
        values = TrackValues(List[KeyVal](), dv^, True)
    var nk = r.below(6)
    var key_times = List[Float32]()
    for _ in range(nk):
        key_times.append(r.f())
    var ns = r.below(4)
    var key_splines = List[Spline]()
    for _ in range(ns):
        var a = r.f()
        var b = r.f()
        var c = r.f()
        var d = r.f()
        key_splines.append(Spline(a, b, c, d))
    return Track(
        target, attr, begin, dur, repeat, freeze, additive_sum, is_set, calc_mode,
        values^, key_times^, key_splines^,
    )


def rand_geom(mut r: Rng) -> BaseGeom:
    var k = r.below(5)
    if k == 0:
        var cx = r.f()
        var cy = r.f()
        var rr = r.f()
        return BaseGeom.circle(cx, cy, rr)
    if k == 1:
        var cx = r.f()
        var cy = r.f()
        var rx = r.f()
        var ry = r.f()
        return BaseGeom.ellipse(cx, cy, rx, ry)
    if k == 2:
        var x = r.f()
        var y = r.f()
        var w = r.f()
        var h = r.f()
        var rx = opt_f(r)
        var ry = opt_f(r)
        return BaseGeom.rect(x, y, w, h, rx, ry)
    if k == 3:
        var x1 = r.f()
        var y1 = r.f()
        var x2 = r.f()
        var y2 = r.f()
        return BaseGeom.line(x1, y1, x2, y2)
    var n = r.below(6)
    var els = List[El]()
    for _ in range(n):
        els.append(rand_el(r))
    return BaseGeom.path(els^)


def rand_op(mut r: Rng) -> Op:
    var k = r.below(3)
    if k == 0:
        var node_id = r.below(100)
        var transform = rand_transform(r)
        var opacity = r.f()
        var display_none = r.below(2) == 1
        var paint = rand_paint(r)
        var has_opacity_anim = r.below(2) == 1
        return Op.push_group(node_id, transform, opacity, display_none, paint^, has_opacity_anim)
    if k == 1:
        return Op.pop_group()
    var node_id = r.below(100)
    var geom = rand_geom(r)
    var transform = rand_transform(r)
    var opacity = r.f()
    var display_none = r.below(2) == 1
    var paint = rand_paint(r)
    var path_length = opt_f(r)
    var non_scaling_stroke = r.below(2) == 1
    return Op.draw_shape(node_id, geom^, transform, opacity, display_none, paint^, path_length, non_scaling_stroke)


def rand_anim(mut r: Rng) -> CompiledAnim:
    var view_box = List[Float32]()
    for _ in range(4):
        view_box.append(r.f())
    var nops = r.below(7)
    var ops = List[Op]()
    for _ in range(nops):
        ops.append(rand_op(r))
    var ntr = r.below(5)
    var tracks = List[Track]()
    for _ in range(ntr):
        tracks.append(rand_track(r))
    var node_count = r.below(200)
    var has_indefinite = r.below(2) == 1
    return CompiledAnim(view_box^, ops^, tracks^, node_count, has_indefinite)


def int_of(v: Float32) -> Int:
    return Int((v + 60.0) * 16.0)


def bits_of(v: Float32) -> UInt64:
    return UInt64(bitcast[DType.uint32](v))


def main():
    print(
        "sizes compiled_anim=" + String(SIZE_COMPILED_ANIM) + " op=" + String(SIZE_OP)
        + " track=" + String(SIZE_TRACK) + " el=" + String(SIZE_EL) + " keyval=" + String(SIZE_KEYVAL)
        + " dash=" + String(SIZE_DASH) + " spline=" + String(SIZE_SPLINE) + " f32=" + String(SIZE_F32)
    )
    var r = Rng(88172645463325252)
    for i in range(1200):
        var anim = rand_anim(r)
        var path_els = 0
        for j in range(len(anim.ops)):
            if anim.ops[j].kind == OP_DRAW_SHAPE and anim.ops[j].geom.kind == GEOM_PATH:
                path_els += len(anim.ops[j].geom.els)
        var vals = 0
        var total: Int = 0
        for j in range(len(anim.tracks)):
            vals += anim.tracks[j].values.len()
            if anim.tracks[j].values.is_dash:
                for d in range(len(anim.tracks[j].values.dashes)):
                    var sl = anim.tracks[j].values.dashes[d].as_slice()
                    for x in sl:
                        total += int_of(x)
            else:
                for s in range(len(anim.tracks[j].values.scalars)):
                    var kv = anim.tracks[j].values.scalars[s]
                    for q in range(kv.len):
                        var x = kv.v0 if q == 0 else (kv.v1 if q == 1 else kv.v2)
                        total += int_of(x)
            for k in range(len(anim.tracks[j].key_times)):
                total += int_of(anim.tracks[j].key_times[k])
            for k in range(len(anim.tracks[j].key_splines)):
                var sp = anim.tracks[j].key_splines[k]
                total += int_of(sp.x1) + int_of(sp.y1) + int_of(sp.x2) + int_of(sp.y2)
        var indef = 1 if anim.has_indefinite else 0
        print(
            "anim " + String(i) + " bytes=" + String(anim.estimated_bytes()) + " ops=" + String(len(anim.ops))
            + " tracks=" + String(len(anim.tracks)) + " path_els=" + String(path_els) + " vals=" + String(vals)
            + " node_count=" + String(anim.node_count) + " indef=" + String(indef) + " sum=" + String(total)
            + " vb=" + String(int_of(anim.view_box[0]) + int_of(anim.view_box[3]))
        )
    var dr = Rng(1234567)
    for i in range(1100):
        var d: DashArray
        if i < 32:
            d = DashArray.zeros(i)
        else:
            d = rand_dash(dr)
        var sl = d.as_slice()
        var acc: UInt64 = 0
        for x in sl:
            acc = acc * 31 + bits_of(x)
        var none = 1 if d.is_none() else 0
        print(
            "dash " + String(i) + " none=" + String(none) + " len=" + String(d.len) + " slice=" + String(len(sl))
            + " bits=" + String(acc)
        )
    var nn = DashArray.none()
    print("dash_none none=" + String(1 if nn.is_none() else 0) + " len=" + String(nn.len))
