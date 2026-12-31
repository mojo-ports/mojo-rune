# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/compile/canvas.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Browser Canvas 2D draw-plan exporter built on IconPlan / CompiledSvg.

Number text follows Rust: `{:.4}` is the exact decimal of the binary value rounded half-to-even to
4 places (fmt_fixed below uses an exact base-10^9 bignum, so no float error enters the output).
"""

from rune_svg.blit_stub import BM_NORMAL
from rune_svg.aaa_stub import RULE_EVENODD, RULE_NONZERO
from rune_svg.compile_defs import GRAD_LINEAR, GRAD_RADIAL, UNITS_OBJECT_BBOX, bbox_to_user_tf
from rune_svg.compile_ir import (
    Arena,
    CMD_DRAW_IMAGE,
    CMD_DRAW_PATH,
    CMD_POP_LAYER,
    CMD_PUSH_LAYER,
    ClipPlan,
    CompiledSvg,
    DrawCmd,
    IconPlan,
    MaskPlan,
    NONE_IDX,
    PK_CURRENT,
    PK_GRADIENT,
    PK_PATTERN,
    PK_SOLID,
    Paint,
)
from rune_svg.compile_defs import GradientDef, GradientStop, MASK_ALPHA
from rune_svg.compile_mod import resolve_render_transform
from rune_svg.compile_shapes import concat_tf, invert_tf, map_pt, transform_rect_aabb, viewport_diag
from rune_svg.geom import CAP_BUTT, JOIN_MITER, Transform
from rune_svg.path_data import PathBuf, SEG_CLOSE, SEG_CONIC, SEG_CUBIC, SEG_LINE, SEG_MOVE, SEG_QUAD

comptime MAX_EXPORT_GRADIENT_STOPS: Int = 65536
comptime CP_COLOR: Int = 0
comptime CP_LINEAR: Int = 1
comptime CP_RADIAL: Int = 2


# ---------------------------------------------------------------------------
# Exact decimal formatting (Rust `{:.N}` for finite f64).
# ---------------------------------------------------------------------------


def _big_from_u64(v: UInt64) -> List[UInt64]:
    """Base 10^9 little-endian limbs of v."""
    var out = List[UInt64]()
    var x = v
    if x == 0:
        out.append(0)
        return out^
    while x > 0:
        out.append(x % 1000000000)
        x = x // 1000000000
    return out^


def _big_mul_small(mut a: List[UInt64], m: UInt64):
    var carry: UInt64 = 0
    for i in range(len(a)):
        var cur = a[i] * m + carry
        a[i] = cur % 1000000000
        carry = cur // 1000000000
    while carry > 0:
        a.append(carry % 1000000000)
        carry = carry // 1000000000


def _big_to_string(a: List[UInt64]) -> String:
    var i = len(a) - 1
    while i > 0 and a[i] == 0:
        i -= 1
    var s = String(a[i])
    i -= 1
    while i >= 0:
        var part = String(a[i])
        var pad = 9 - part.byte_length()
        var zeros = String("")
        for _ in range(pad):
            zeros += "0"
        s += zeros + part
        i -= 1
    return s


def _decompose(v: Float64) -> Tuple[UInt64, Int]:
    """Returns (mant, exp2) with |v| == mant * 2^exp2 exactly, mant < 2^53."""
    var m = abs(v)
    var e = 0
    while m != Float64(Int(m)) and m < 9007199254740992.0:
        m *= 2.0
        e -= 1
    # m is now an integer-valued double below 2^53, or an integer at least 2^53 (e >= 0 side).
    while m >= 9007199254740992.0:
        m /= 2.0
        e += 1
    return (UInt64(m), e)


def fmt_fixed(v: Float64, prec: Int) -> String:
    """Rust format!("{:.prec}", v) for finite v, exact and half-to-even on the binary value."""
    var neg = v < 0.0 or (v == 0.0 and (1.0 / v) < 0.0)
    var dec = _decompose(v)
    var mant = dec[0]
    var e2 = dec[1]
    var body: String
    if mant == 0:
        body = "0"
        if prec > 0:
            body += "."
            for _ in range(prec):
                body += "0"
        return ("-" if neg else "") + body
    if e2 >= 0:
        var big = _big_from_u64(mant)
        var k = e2
        while k >= 13:
            _big_mul_small(big, 8192)
            k -= 13
        if k > 0:
            var p = 1
            for _ in range(k):
                p *= 2
            _big_mul_small(big, UInt64(p))
        body = _big_to_string(big)
        if prec > 0:
            body += "."
            for _ in range(prec):
                body += "0"
        return ("-" if neg else "") + body

    # value = mant / 2^k = mant * 5^k / 10^k
    var kk = -e2
    var big2 = _big_from_u64(mant)
    var rem = kk
    while rem >= 13:
        _big_mul_small(big2, 1220703125)
        rem -= 13
    if rem > 0:
        var p5 = 1
        for _ in range(rem):
            p5 *= 5
        _big_mul_small(big2, UInt64(p5))
    var digits = _big_to_string(big2)
    # Pad so there are at least kk + 1 digits.
    while len(digits.as_bytes()) < kk + 1:
        var padded = String("0")
        padded += digits
        digits = padded
    var nd = len(digits.as_bytes())
    var int_part = String(unsafe_from_utf8=digits.as_bytes()[: nd - kk])
    var frac_all = String(unsafe_from_utf8=digits.as_bytes()[nd - kk :])
    # Keep `prec` fraction digits; decide rounding from the rest (half-to-even).
    var fb = frac_all.as_bytes()
    var kept = List[UInt8]()
    for i in range(len(fb)):
        if i < prec:
            kept.append(fb[i])
    while len(kept) < prec:
        kept.append(48)
    var round_up = False
    if len(fb) > prec:
        var first = fb[prec]
        var tail_nonzero = False
        for i in range(prec + 1, len(fb)):
            if fb[i] != 48:
                tail_nonzero = True
        if first > 53:
            round_up = True
        elif first == 53:
            if tail_nonzero:
                round_up = True
            else:
                var last_digit: UInt8
                if prec > 0:
                    last_digit = kept[prec - 1]
                else:
                    last_digit = int_part.as_bytes()[len(int_part.as_bytes()) - 1]
                round_up = (Int(last_digit) - 48) % 2 == 1
    # Integer digits as a list (for carry), then the fraction digits.
    var ip = List[UInt8]()
    for b in int_part.as_bytes():
        ip.append(b)
    if round_up:
        var carry = True
        var i = prec - 1
        # Increment the kept fraction digits first, then the integer part.
        while carry and i >= 0:
            if kept[i] == 57:
                kept[i] = 48
            else:
                kept[i] += 1
                carry = False
            i -= 1
        var j = len(ip) - 1
        while carry and j >= 0:
            if ip[j] == 57:
                ip[j] = 48
            else:
                ip[j] += 1
                carry = False
            j -= 1
        if carry:
            ip.insert(0, 49)
    var out = String("")
    if neg:
        out += "-"
    out += String(unsafe_from_utf8=ip)
    if prec > 0:
        out += "."
        out += String(unsafe_from_utf8=kept)
    return out


def _fmt4(v: Float32) -> String:
    return fmt_fixed(Float64(v), 4)


# ---------------------------------------------------------------------------
# Canvas plan types.
# ---------------------------------------------------------------------------


struct CanvasStop(Copyable, Movable):
    var offset: Float32
    var color: String

    def __init__(out self, offset: Float32, var color: String):
        self.offset = offset
        self.color = color^


struct CanvasPaint(Copyable, Movable):
    var kind: Int
    var color: String
    var x0: Float64
    var y0: Float64
    var r0: Float64
    var x1: Float64
    var y1: Float64
    var r1: Float64
    var stops: List[CanvasStop]

    def __init__(out self):
        self.kind = CP_COLOR
        self.color = String("")
        self.x0 = 0.0
        self.y0 = 0.0
        self.r0 = 0.0
        self.x1 = 0.0
        self.y1 = 0.0
        self.r1 = 0.0
        self.stops = List[CanvasStop]()


struct CanvasClipOp(Copyable, Movable):
    var path: String
    var rule: Int

    def __init__(out self, var path: String, rule: Int):
        self.path = path^
        self.rule = rule


struct CanvasFill(Copyable, Movable):
    var paint: CanvasPaint
    var rule: Int
    var alpha: Float64

    def __init__(out self, var paint: CanvasPaint, rule: Int, alpha: Float64):
        self.paint = paint^
        self.rule = rule
        self.alpha = alpha


struct CanvasStroke(Copyable, Movable):
    var paint: CanvasPaint
    var width: Float64
    var cap: Int
    var join: Int
    var miter_limit: Float64
    var dash: List[Float64]
    var dash_offset: Float64
    var alpha: Float64
    var has_non_scaling_path: Bool
    var non_scaling_path: String

    def __init__(out self):
        self.paint = CanvasPaint()
        self.width = 0.0
        self.cap = CAP_BUTT
        self.join = JOIN_MITER
        self.miter_limit = 4.0
        self.dash = List[Float64]()
        self.dash_offset = 0.0
        self.alpha = 1.0
        self.has_non_scaling_path = False
        self.non_scaling_path = String("")


struct CanvasDrawOp(Copyable, Movable):
    var ctm: List[Float64]
    var path: String
    var clips: List[CanvasClipOp]
    var has_fill: Bool
    var fill: CanvasFill
    var has_stroke: Bool
    var stroke: CanvasStroke

    def __init__(out self):
        self.ctm = List[Float64]()
        self.path = String("")
        self.clips = List[CanvasClipOp]()
        self.has_fill = False
        self.fill = CanvasFill(CanvasPaint(), RULE_NONZERO, 1.0)
        self.has_stroke = False
        self.stroke = CanvasStroke()


struct CanvasIconPlan(Copyable, Movable):
    var px: UInt32
    var ops: List[CanvasDrawOp]

    def __init__(out self, px: UInt32, var ops: List[CanvasDrawOp]):
        self.px = px
        self.ops = ops^


# ---------------------------------------------------------------------------
# Path and paint text.
# ---------------------------------------------------------------------------


def _fin(v: Float32) -> Bool:
    return v == v and abs(v) <= Float32(3.4028234663852886e38)


def _fin64(v: Float64) -> Bool:
    return v == v and abs(v) <= 1.7976931348623157e308


def _tf_finite(t: Transform) -> Bool:
    return _fin(t.xx) and _fin(t.xy) and _fin(t.yx) and _fin(t.yy) and _fin(t.x) and _fin(t.y)


def _round_half_away32(x: Float32) -> Float32:
    if abs(x) >= Float32(9.0e18):
        return x
    var t = Float32(Int(x))
    var frac = x - t
    if frac >= 0.5:
        return t + 1.0
    if frac <= -0.5:
        return t - 1.0
    return t


def _push_num(mut out: String, v: Float32):
    """Rust push_num: integers as integers, others with 4 decimals and trailing zeros removed."""
    var clean = Float32(0.0) if abs(v) < 1e-6 else v
    if not _fin(clean):
        out += "0"
        return
    var r = _round_half_away32(clean)
    if abs(clean - r) < 1e-4:
        if abs(clean) < Float32(9.0e18):
            out += String(Int(r))
        else:
            out += fmt_fixed(Float64(clean), 0)
    else:
        out += fmt_fixed(Float64(clean), 4)
        var keep = out.byte_length()
        var kept_bytes = List[UInt8]()
        for b in out.as_bytes():
            kept_bytes.append(b)
        while keep > 0 and kept_bytes[keep - 1] == 48:
            keep -= 1
        if keep > 0 and kept_bytes[keep - 1] == 46:
            keep -= 1
        var trimmed = List[UInt8]()
        for i in range(keep):
            trimmed.append(kept_bytes[i])
        out = String(unsafe_from_utf8=trimmed)


def _rect_path_d(r: SIMD[DType.float32, 4], tf: Transform) -> Optional[String]:
    var p0 = map_pt(tf, r[0], r[1])
    var p1 = map_pt(tf, r[2], r[1])
    var p2 = map_pt(tf, r[2], r[3])
    var p3 = map_pt(tf, r[0], r[3])
    var xs = List[Float32]()
    xs.append(p0[0])
    xs.append(p1[0])
    xs.append(p2[0])
    xs.append(p3[0])
    var ys = List[Float32]()
    ys.append(p0[1])
    ys.append(p1[1])
    ys.append(p2[1])
    ys.append(p3[1])
    for i in range(4):
        if not _fin(xs[i]) or not _fin(ys[i]):
            return None
    var out = String("M")
    _push_num(out, xs[0])
    out += " "
    _push_num(out, ys[0])
    for i in range(1, 4):
        out += "L"
        _push_num(out, xs[i])
        out += " "
        _push_num(out, ys[i])
    out += "Z"
    return Optional(out)


def _format_path_d(path: PathBuf, has_tf: Bool, tf: Transform) -> Optional[String]:
    """Path data text; None when any coordinate is non-finite (Rust format_path_d)."""
    var out = String("")
    var it = path.segments()
    while True:
        var so = it.next()
        if not so:
            break
        var seg = so.value()
        if seg.kind == SEG_MOVE or seg.kind == SEG_LINE:
            var m = _map(has_tf, tf, seg.p0.x, seg.p0.y)
            if not m[0]:
                return None
            out += "M" if seg.kind == SEG_MOVE else "L"
            _push_num(out, m[1])
            out += " "
            _push_num(out, m[2])
        elif seg.kind == SEG_QUAD or seg.kind == SEG_CONIC:
            var c = _map(has_tf, tf, seg.p0.x, seg.p0.y)
            var p = _map(has_tf, tf, seg.p1.x, seg.p1.y)
            if not c[0] or not p[0]:
                return None
            out += "Q"
            _push_num(out, c[1])
            out += " "
            _push_num(out, c[2])
            out += " "
            _push_num(out, p[1])
            out += " "
            _push_num(out, p[2])
        elif seg.kind == SEG_CUBIC:
            var c1 = _map(has_tf, tf, seg.p0.x, seg.p0.y)
            var c2 = _map(has_tf, tf, seg.p1.x, seg.p1.y)
            var p = _map(has_tf, tf, seg.p2.x, seg.p2.y)
            if not c1[0] or not c2[0] or not p[0]:
                return None
            out += "C"
            _push_num(out, c1[1])
            out += " "
            _push_num(out, c1[2])
            out += " "
            _push_num(out, c2[1])
            out += " "
            _push_num(out, c2[2])
            out += " "
            _push_num(out, p[1])
            out += " "
            _push_num(out, p[2])
        elif seg.kind == SEG_CLOSE:
            out += "Z"
    return Optional(out)


def _map(has_tf: Bool, tf: Transform, x: Float32, y: Float32) -> Tuple[Bool, Float32, Float32]:
    var mx = x
    var my = y
    if has_tf:
        var m = map_pt(tf, x, y)
        mx = m[0]
        my = m[1]
    if _fin(mx) and _fin(my):
        return (True, mx, my)
    return (False, mx, my)


def _format_rgba(c: SIMD[DType.uint8, 4], extra: Float32) -> String:
    var ex = extra
    if ex < 0.0:
        ex = 0.0
    if ex > 1.0:
        ex = 1.0
    var eff_a = (Float32(Int(c[3])) / 255.0) * ex
    if abs(eff_a - 1.0) <= 1e-4:
        return "#" + _hex2(c[0]) + _hex2(c[1]) + _hex2(c[2])
    if eff_a <= 0.0 and c[0] == 0 and c[1] == 0 and c[2] == 0:
        return "rgba(0,0,0,0)"
    return "rgba(" + String(Int(c[0])) + "," + String(Int(c[1])) + "," + String(Int(c[2])) + "," + _fmt4(eff_a) + ")"


def _hex2(v: UInt8) -> String:
    comptime DIGITS = "0123456789abcdef"
    var hi = Int(v) // 16
    var lo = Int(v) % 16
    return String(unsafe_from_utf8=DIGITS.as_bytes()[hi : hi + 1]) + String(unsafe_from_utf8=DIGITS.as_bytes()[lo : lo + 1])


def _build_canvas_stops(
    stops: List[GradientStop],
    current_color: SIMD[DType.uint8, 4],
    mut remaining: Int,
) raises -> List[CanvasStop]:
    var next = remaining - len(stops)
    if next < 0:
        raise Error("StopBudgetExceeded")
    remaining = next
    var out = List[CanvasStop]()
    for s in stops:
        var op = Float32(1.0)
        if _fin(s.stop_opacity):
            op = s.stop_opacity
            if op < 0.0:
                op = 0.0
            if op > 1.0:
                op = 1.0
        var color: String
        if s.is_current_color:
            color = _format_rgba(current_color, op)
        else:
            var r = s.color[0]
            var g = s.color[1]
            var b = s.color[2]
            var a = s.color[3]
            var scaled = _round_half_away32(255.0 * op)
            if scaled < 0.0:
                scaled = 0.0
            if scaled > 255.0:
                scaled = 255.0
            if a == 255:
                color = "#" + _hex2(r) + _hex2(g) + _hex2(b)
            elif a == 0 and r == 0 and g == 0 and b == 0 and abs(op - 1.0) <= 1e-4:
                color = "rgba(0,0,0,0)"
            elif abs(op - 1.0) > 1e-4 and Int(a) == Int(scaled):
                color = "rgba(" + String(Int(r)) + "," + String(Int(g)) + "," + String(Int(b)) + "," + _fmt4(op) + ")"
            else:
                var eff_a = Float32(Int(a)) / 255.0
                color = "rgba(" + String(Int(r)) + "," + String(Int(g)) + "," + String(Int(b)) + "," + _fmt4(eff_a) + ")"
        var off = s.offset
        if off < 0.0:
            off = 0.0
        if off > 1.0:
            off = 1.0
        out.append(CanvasStop(off, color^))
    return out^


def _resolve_canvas_paint(
    paint: Paint,
    grads: List[GradientDef],
    object_bbox: SIMD[DType.float32, 4],
    vp: SIMD[DType.float32, 2],
    current_color: SIMD[DType.uint8, 4],
    has_extra: Bool,
    extra_tf: Transform,
    mut remaining: Int,
) raises -> Tuple[Bool, CanvasPaint]:
    """(has_value, paint). Raises on the stop budget; (False, _) when the paint is not exported."""
    var empty = CanvasPaint()
    if paint.kind == PK_CURRENT:
        var p = CanvasPaint()
        p.kind = CP_COLOR
        p.color = _format_rgba(current_color, 1.0)
        return (True, p^)
    if paint.kind == PK_SOLID:
        var p = CanvasPaint()
        p.kind = CP_COLOR
        p.color = _format_rgba(paint.color, 1.0)
        return (True, p^)
    if paint.kind == PK_PATTERN:
        return (False, empty^)
    var g = grads[paint.idx].copy()
    if g.kind == GRAD_LINEAR:
        var base_tf: Transform
        if g.units == UNITS_OBJECT_BBOX:
            var bw = object_bbox[2] - object_bbox[0]
            var bh = object_bbox[3] - object_bbox[1]
            if bw <= 0.0 or bh <= 0.0:
                return (False, empty^)
            base_tf = bbox_to_user_tf(object_bbox, g.transform)
        else:
            base_tf = g.transform
        var grad_to_user = base_tf
        if has_extra:
            grad_to_user = concat_tf(extra_tf, base_tf)
        var rw = Float32(1.0)
        var rh = Float32(1.0)
        if g.units != UNITS_OBJECT_BBOX:
            rw = vp[0]
            rh = vp[1]
        var a = map_pt(grad_to_user, g.x1.resolve(rw, 12.0), g.y1.resolve(rh, 12.0))
        var b = map_pt(grad_to_user, g.x2.resolve(rw, 12.0), g.y2.resolve(rh, 12.0))
        if not (_fin(a[0]) and _fin(a[1]) and _fin(b[0]) and _fin(b[1])):
            return (False, empty^)
        var stops = _build_canvas_stops(g.stops, current_color, remaining)
        if len(stops) == 0:
            return (False, empty^)
        var p = CanvasPaint()
        p.kind = CP_LINEAR
        p.x0 = Float64(a[0])
        p.y0 = Float64(a[1])
        p.x1 = Float64(b[0])
        p.y1 = Float64(b[1])
        p.stops = stops^
        return (True, p^)
    # Radial.
    var rbase_tf: Transform
    if g.units == UNITS_OBJECT_BBOX:
        var bw2 = object_bbox[2] - object_bbox[0]
        var bh2 = object_bbox[3] - object_bbox[1]
        if bw2 <= 0.0 or bh2 <= 0.0:
            return (False, empty^)
        rbase_tf = bbox_to_user_tf(object_bbox, g.transform)
    else:
        rbase_tf = g.transform
    var rgrad_to_user = rbase_tf
    if has_extra:
        rgrad_to_user = concat_tf(extra_tf, rbase_tf)
    var rw2 = Float32(1.0)
    var rh2 = Float32(1.0)
    var rdiag = Float32(1.0)
    if g.units != UNITS_OBJECT_BBOX:
        rw2 = vp[0]
        rh2 = vp[1]
        rdiag = viewport_diag(vp)
    var cx = g.cx.resolve(rw2, 12.0)
    var cy = g.cy.resolve(rh2, 12.0)
    var r1_raw = max(g.r.resolve(rdiag, 12.0), Float32(0.0))
    var fx = cx
    if g.has_fx:
        fx = g.fx.resolve(rw2, 12.0)
    var fy = cy
    if g.has_fy:
        fy = g.fy.resolve(rh2, 12.0)
    var r0_raw = max(g.fr.resolve(rdiag, 12.0), Float32(0.0))
    var p0 = map_pt(rgrad_to_user, fx, fy)
    var p1 = map_pt(rgrad_to_user, cx, cy)
    var sx = sqrt_f32(rgrad_to_user.xx * rgrad_to_user.xx + rgrad_to_user.xy * rgrad_to_user.xy)
    var sy = sqrt_f32(rgrad_to_user.yx * rgrad_to_user.yx + rgrad_to_user.yy * rgrad_to_user.yy)
    var scale = sqrt_f32(sx * sy)
    var r0 = r0_raw * scale
    var r1 = r1_raw * scale
    if not (_fin(p0[0]) and _fin(p0[1]) and _fin(p1[0]) and _fin(p1[1]) and _fin(r0) and _fin(r1)):
        return (False, empty^)
    var rstops = _build_canvas_stops(g.stops, current_color, remaining)
    if len(rstops) == 0:
        return (False, empty^)
    var rp = CanvasPaint()
    rp.kind = CP_RADIAL
    rp.x0 = Float64(p0[0])
    rp.y0 = Float64(p0[1])
    rp.r0 = Float64(r0)
    rp.x1 = Float64(p1[0])
    rp.y1 = Float64(p1[1])
    rp.r1 = Float64(r1)
    rp.stops = rstops^
    return (True, rp^)


def sqrt_f32(x: Float32) -> Float32:
    from std.math import sqrt

    return sqrt(x)


# Clip/mask result codes: 1 = pushed, 0 = skipped (Rust Some(false)), -1 = refuse whole plan (Rust None).
comptime PUSH_OK: Int = 1
comptime PUSH_SKIP: Int = 0
comptime PUSH_FAIL: Int = -1


def _push_clip_plan(
    arena: Arena, idx: Int, root_tf: Transform, mut out: List[CanvasClipOp]
) -> Int:
    var plan = arena.clips[idx].copy()
    if plan.parent_clip != NONE_IDX:
        var pr = _push_clip_plan(arena, plan.parent_clip, root_tf, out)
        if pr != PUSH_OK:
            return pr
    if len(plan.shapes) == 0:
        return PUSH_SKIP
    var clip_base: Transform
    if plan.units == UNITS_OBJECT_BBOX:
        if not plan.has_owner_bbox:
            return PUSH_SKIP
        var bbox = plan.owner_bbox
        var bw = bbox[2] - bbox[0]
        var bh = bbox[3] - bbox[1]
        if not (_fin(bw) and _fin(bh)) or bw <= 0.0 or bh <= 0.0:
            return PUSH_SKIP
        clip_base = concat_tf(concat_tf(root_tf, plan.owner_ctm), bbox_to_user_tf(bbox, plan.clip_tf))
    else:
        clip_base = concat_tf(concat_tf(root_tf, plan.owner_ctm), plan.clip_tf)
    if not _tf_finite(clip_base):
        return PUSH_FAIL
    var rule = plan.shapes[0].rule
    if len(plan.shapes) > 1:
        for sh in plan.shapes:
            if sh.rule == RULE_EVENODD or sh.rule != rule or sh.child_clip != NONE_IDX:
                return PUSH_FAIL
    var combined = String("")
    for i in range(len(plan.shapes)):
        var tf = concat_tf(clip_base, plan.shapes[i].ctm)
        if not _tf_finite(tf):
            return PUSH_FAIL
        var seg = _format_path_d(plan.shapes[i].path, True, tf)
        if seg:
            var txt = seg.value()
            if combined.byte_length() > 0 and txt.byte_length() > 0:
                combined += " "
            combined += txt
    if combined.byte_length() == 0:
        return PUSH_SKIP
    out.append(CanvasClipOp(combined^, rule))
    if len(plan.shapes) == 1 and plan.shapes[0].child_clip != NONE_IDX:
        var sub_r = _push_clip_plan(arena, plan.shapes[0].child_clip, root_tf, out)
        if sub_r != PUSH_OK:
            return sub_r
    return PUSH_OK


def _push_silhouette_mask(
    arena: Arena,
    idx: Int,
    root_tf: Transform,
    current_color: SIMD[DType.uint8, 4],
    mut out: List[CanvasClipOp],
) raises -> Int:
    var plan = arena.masks[idx].copy()
    if plan.parent_mask != NONE_IDX:
        var pr = _push_silhouette_mask(arena, plan.parent_mask, root_tf, current_color, out)
        if pr != PUSH_OK:
            return pr
    var has_rb = False
    var rb = SIMD[DType.float32, 4](0.0)
    if plan.has_rect_user:
        var ru = plan.rect_user
        var rx = ru[0]
        var ry = ru[1]
        var rw = ru[2]
        var rh = ru[3]
        var x1 = rx + rw
        var y1 = ry + rh
        if not (_fin(rx) and _fin(ry) and _fin(rw) and _fin(rh) and _fin(x1) and _fin(y1) and rw > 0.0 and rh > 0.0):
            return PUSH_SKIP
        has_rb = True
        rb = SIMD[DType.float32, 4](rx, ry, x1, y1)
    var inv_ok = False
    var inv_owner = Transform.identity()
    if has_rb:
        var inv = invert_tf(plan.owner_ctm)
        if inv:
            inv_ok = True
            inv_owner = inv.value()
    var needs_rect_clip = has_rb and not inv_ok
    var combined = String("")
    var rule = RULE_NONZERO
    for cmd in plan.cmds:
        if cmd.kind != CMD_DRAW_PATH or not cmd.has_fill:
            continue
        if cmd.fill.opacity <= 0.0:
            continue
        var bright = True
        if cmd.fill.paint.kind == PK_SOLID or cmd.fill.paint.kind == PK_CURRENT:
            var c = cmd.fill.paint.color
            if cmd.fill.paint.kind == PK_CURRENT:
                c = current_color
            if c[3] == 0:
                bright = False
            elif plan.mask_type == MASK_ALPHA:
                bright = True
            else:
                bright = Int(c[0]) + Int(c[1]) + Int(c[2]) > 0
        if not bright:
            continue
        if not needs_rect_clip and inv_ok and has_rb:
            var local_tf = concat_tf(inv_owner, cmd.ctm)
            var pb = cmd.path.bounds
            var bb = transform_rect_aabb(local_tf, SIMD[DType.float32, 4](pb.left, pb.top, pb.right, pb.bottom))
            if (
                not _tf_finite(local_tf)
                or not (_fin(bb[0]) and _fin(bb[1]) and _fin(bb[2]) and _fin(bb[3]))
                or bb[0] < rb[0]
                or bb[1] < rb[1]
                or bb[2] > rb[2]
                or bb[3] > rb[3]
            ):
                needs_rect_clip = True
        if combined.byte_length() == 0:
            rule = cmd.fill.rule
        var tf = concat_tf(root_tf, cmd.ctm)
        if not _tf_finite(tf):
            return PUSH_FAIL
        var seg = _format_path_d(cmd.path, True, tf)
        if seg:
            var txt = seg.value()
            if combined.byte_length() > 0 and txt.byte_length() > 0:
                combined += " "
            combined += txt
    if combined.byte_length() == 0:
        return PUSH_SKIP
    if needs_rect_clip and has_rb:
        var rect_tf = concat_tf(root_tf, plan.owner_ctm)
        if not _tf_finite(rect_tf):
            return PUSH_FAIL
        var rp = _rect_path_d(rb, rect_tf)
        if not rp:
            return PUSH_FAIL
        out.append(CanvasClipOp(rp.value(), RULE_NONZERO))
    out.append(CanvasClipOp(combined^, rule))
    return PUSH_OK


struct LayerState(Copyable, Movable):
    var opacity: Float64
    var clips_len: Int
    var suppressed: Bool

    def __init__(out self, opacity: Float64, clips_len: Int, suppressed: Bool):
        self.opacity = opacity
        self.clips_len = clips_len
        self.suppressed = suppressed


def _build_inner(plan: IconPlan, root_tf: Transform) raises -> Optional[CanvasIconPlan]:
    var vp = plan.compiled.viewport_size
    var ops = List[CanvasDrawOp]()
    var clips = List[CanvasClipOp]()
    var layers = List[LayerState]()
    var cur_opacity = Float64(1.0)
    var suppressed = False
    var remaining = MAX_EXPORT_GRADIENT_STOPS
    var arena = plan.compiled.arena.copy()

    for cmd in plan.compiled.cmds:
        if cmd.kind == CMD_PUSH_LAYER:
            # Rust compile/canvas.rs: non-normal blend modes and filters are not exported.
            if cmd.blend_mode != BM_NORMAL or cmd.filter != NONE_IDX:
                return None
            layers.append(LayerState(cur_opacity, len(clips), suppressed))
            var op = Float64(min(max(cmd.opacity, Float32(0.0)), Float32(1.0)))
            cur_opacity *= op
            if cur_opacity <= 0.0:
                suppressed = True
            if not suppressed:
                if cmd.has_rect_clip:
                    var dev_tf = concat_tf(root_tf, cmd.rect_clip_tf)
                    if not _tf_finite(dev_tf):
                        return None
                    var rp = _rect_path_d(cmd.rect_clip, dev_tf)
                    if not rp:
                        return None
                    clips.append(CanvasClipOp(rp.value(), RULE_NONZERO))
                if cmd.clip != NONE_IDX:
                    var r = _push_clip_plan(arena, cmd.clip, root_tf, clips)
                    if r == PUSH_FAIL:
                        return None
                    if r == PUSH_SKIP:
                        suppressed = True
                if not suppressed and cmd.mask != NONE_IDX:
                    var rm = _push_silhouette_mask(arena, cmd.mask, root_tf, plan.current_color, clips)
                    if rm == PUSH_FAIL:
                        return None
                    if rm == PUSH_SKIP:
                        suppressed = True
        elif cmd.kind == CMD_POP_LAYER:
            if len(layers) > 0:
                var prev = layers.pop()
                cur_opacity = prev.opacity
                while len(clips) > prev.clips_len:
                    _ = clips.pop()
                suppressed = prev.suppressed
        elif cmd.kind == CMD_DRAW_IMAGE:
            # Rust canvas.rs: DrawImage has no Canvas 2D plan, so the whole export is None.
            return None
        elif cmd.kind == CMD_DRAW_PATH:
            if suppressed:
                continue
            var dev_tf = concat_tf(root_tf, cmd.ctm)
            if not _tf_finite(dev_tf):
                return None
            var path_d_opt = _format_path_d(cmd.path, False, Transform.identity())
            if not path_d_opt:
                continue
            var path_d = path_d_opt.value()
            if path_d.byte_length() == 0:
                continue
            var op = CanvasDrawOp()
            if cmd.has_fill:
                var alpha = cur_opacity * Float64(min(max(cmd.fill.opacity, Float32(0.0)), Float32(1.0)))
                if alpha > 0.0:
                    var fr = _resolve_canvas_paint(
                        cmd.fill.paint, arena.gradients, cmd.object_bbox, vp, plan.current_color, False,
                        Transform.identity(), remaining,
                    )
                    if fr[0]:
                        op.has_fill = True
                        op.fill = CanvasFill(fr[1].copy(), cmd.fill.rule, alpha)
            if cmd.has_stroke:
                var st = cmd.stroke.copy()
                var alpha_s = cur_opacity * Float64(min(max(st.opacity, Float32(0.0)), Float32(1.0)))
                var width = Float64(st.width)
                if not st.non_scaling:
                    width = Float64(st.width * plan.stroke_scale)
                if alpha_s > 0.0 and _fin64(width) and width > 0.0:
                    var sr = _resolve_canvas_paint(
                        st.paint, arena.gradients, cmd.object_bbox, vp, plan.current_color, st.non_scaling,
                        dev_tf, remaining,
                    )
                    if sr[0]:
                        var cs = CanvasStroke()
                        cs.paint = sr[1].copy()
                        cs.width = width
                        cs.cap = st.cap
                        cs.join = st.join
                        cs.miter_limit = Float64(st.miter_limit)
                        for d in st.dasharray:
                            cs.dash.append(Float64(d))
                        cs.dash_offset = Float64(st.dashoffset)
                        cs.alpha = alpha_s
                        if st.non_scaling:
                            var nsp = _format_path_d(cmd.path, True, dev_tf)
                            if nsp:
                                cs.has_non_scaling_path = True
                                cs.non_scaling_path = nsp.value()
                        op.has_stroke = True
                        op.stroke = cs^
            if not op.has_fill and not op.has_stroke:
                continue
            op.ctm = List[Float64]()
            op.ctm.append(Float64(dev_tf.xx))
            op.ctm.append(Float64(dev_tf.xy))
            op.ctm.append(Float64(dev_tf.yx))
            op.ctm.append(Float64(dev_tf.yy))
            op.ctm.append(Float64(dev_tf.x))
            op.ctm.append(Float64(dev_tf.y))
            op.path = path_d^
            op.clips = clips.copy()
            ops.append(op^)
    if len(ops) == 0:
        return None
    return CanvasIconPlan(plan.px, ops^)


def build_canvas_icon_plan(plan: IconPlan) -> Optional[CanvasIconPlan]:
    """Exports plan to a flat Canvas 2D op list; None when the icon is not expressible (Rust build_canvas_icon_plan)."""
    try:
        var rt = resolve_render_transform(plan.compiled, plan.px, plan.px)
        var root_tf = rt[2]
        if not _tf_finite(root_tf):
            return None
        return _build_inner(plan, root_tf)
    except:
        return None
