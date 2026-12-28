# Mojo counterpart of golden/lottie_corpus/rust_driver. For each corpus file it parses the
# Lottie JSON with the ported path (parse_lottie_slice), samples the lowered scene at frames
# 0..30 and prints the same text dump as the Rust driver (Rust `{:?}` field order and float
# formatting, see `_rs_fmt`).
#
# Run from the repo root:
#   pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
#     crates/rune_vector/golden/lottie_corpus/mojo_driver/main.mojo
#
# Dump notes: `Shape`, `Op` and `Gradient` are written with the field names of the upstream
# Rust enum variants (rune-shape lib.rs). The Mojo `Op` is one flat struct, so each kind writes
# only the fields its Rust variant has. `Area` prints as Rust's `Inner` (Flat or SameAsVerts
# contours, OnceLock always uninit, as the Rust driver leaves it).

from std.pathlib import Path

from rune_core.color import Color
from rune_shape.shape import Shape, Op, OP_STROKE, OP_FILL, OP_FILL_COMPOUND, OP_FILL_AREA, OP_RECT
from rune_shape.shape import OP_FILL_GRADIENT, OP_FILL_COMPOUND_GRADIENT, OP_FILL_AREA_GRADIENT
from rune_shape.shape import OP_RECT_GRADIENT
from rune_shape.shape_area import Area
from rune_shape.shape_gradient import Gradient, KIND_LINEAR, F2, F4
from rune_shape.stroke_core import FillRule, LineCap
from rune_vector.lottie.anim import LottieAnimation
from rune_vector.lottie.limits import LottieError, LottieLimits
from rune_vector.lottie.lower.mod import parse_lottie_slice

comptime CORPUS = "crates/rune_vector/golden/lottie_corpus/corpus/"
comptime FRAMES = 30
comptime FILE_COUNT = 100


# ---- Rust-style float formatting ------------------------------------------------------------
#
# Rust `{:?}` for f32/f64 prints the shortest round-trip digits. Decimal form when
# 1e-4 <= |x| < 1e16 (always with a fractional part, e.g. `60.0`), otherwise `d.ddde<exp>`
# with no `+` and no zero padding (e.g. `7.739938e-5`, `1e20`).
# Mojo's `String(float)` also yields shortest round-trip digits, so the digits are taken from it
# and only the layout is rewritten.


def _find(s: String, c: String) -> Int:
    var o = s.find(c)
    if o:
        return o.value()
    return -1


def _sub(s: String, a: Int, b: Int) -> String:
    # Raw UTF-8 byte range [a, b) of an ASCII string.
    return String(s[byte=a:b])


def _rs_fmt(repr: String) -> String:
    if repr == "nan":
        return "NaN"
    if repr == "inf":
        return "inf"
    if repr == "-inf":
        return "-inf"
    var s = repr
    var neg = False
    if s.startswith("-"):
        neg = True
        s = _sub(s, 1, s.byte_length())
    var sign = String("-") if neg else String("")
    var exp10 = 0
    var epos = _find(s, "e")
    var mantissa = s
    if epos >= 0:
        mantissa = _sub(s, 0, epos)
        var e = _sub(s, epos + 1, s.byte_length())
        var e_neg = False
        if e.startswith("-"):
            e_neg = True
            e = _sub(e, 1, e.byte_length())
        elif e.startswith("+"):
            e = _sub(e, 1, e.byte_length())
        var acc = 0
        for c in e.as_bytes():
            acc = acc * 10 + Int(c) - 48
        exp10 = acc
        if e_neg:
            exp10 = -exp10
    var dot = _find(mantissa, ".")
    var int_part = mantissa
    var frac_part = String("")
    if dot >= 0:
        int_part = _sub(mantissa, 0, dot)
        frac_part = _sub(mantissa, dot + 1, mantissa.byte_length())
    var digits = int_part + frac_part
    var point = int_part.byte_length() + exp10
    while digits.byte_length() > 1 and digits.startswith("0"):
        digits = _sub(digits, 1, digits.byte_length())
        point -= 1
    while digits.byte_length() > 1 and digits.endswith("0"):
        digits = _sub(digits, 0, digits.byte_length() - 1)
    if digits == "0":
        return sign + "0.0"
    var e_sci = point - 1
    if e_sci < -4 or e_sci >= 16:
        var m = _sub(digits, 0, 1)
        if digits.byte_length() > 1:
            m += "." + _sub(digits, 1, digits.byte_length())
        return sign + m + "e" + String(e_sci)
    if point <= 0:
        var z = String("")
        for _ in range(-point):
            z += "0"
        return sign + "0." + z + digits
    if point >= digits.byte_length():
        var z = String("")
        for _ in range(point - digits.byte_length()):
            z += "0"
        return sign + digits + z + ".0"
    return sign + _sub(digits, 0, point) + "." + _sub(digits, point, digits.byte_length())


# Mojo's `String(Float32)` and Rust's shortest-digit printer agree on the digit count but not on
# exact ties. When the f32 value lies exactly halfway between two shortest candidates (e.g.
# 304.515625 is halfway between 304.51562 and 304.51563), Rust prints the upper one and Mojo the
# lower one. `_tie_up_repr` moves to the upper candidate in that case only, and only when it still
# round-trips to the same f32.


def _bump_last(s: String) -> String:
    # Adds one unit in the last decimal place of a plain "int.frac" digit string (carry included).
    var bs = List[UInt8]()
    for c in s.as_bytes():
        bs.append(c)
    var i = len(bs) - 1
    while i >= 0:
        if bs[i] == 46:  # '.'
            i -= 1
            continue
        if bs[i] == 57:  # '9'
            bs[i] = 48
            i -= 1
            continue
        bs[i] += 1
        break
    if i < 0:
        bs.insert(0, 49)  # leading '1' after a carry out of the top digit
    var out = String("")
    for b in bs:
        out += String(chr(Int(b)))
    return out


def _dec_to_f64(s: String) -> Float64:
    try:
        return Float64(s)
    except:
        return -1.0  # magnitudes are never negative: the caller treats this as "no tie fix"


def _tie_up_repr(x: Float32, repr: String) -> String:
    if _find(repr, "e") >= 0 or _find(repr, "n") >= 0 or _find(repr, "i") >= 0:
        return repr
    var neg = repr.startswith("-")
    var mag = _sub(repr, 1, repr.byte_length()) if neg else repr
    var ax = abs(x)
    var ax64 = Float64(ax)
    var up = _bump_last(mag)
    var rl = _dec_to_f64(mag)
    var rh = _dec_to_f64(up)
    if rl < 0.0 or rh < 0.0:
        return repr
    if rl >= ax64:
        return repr
    var dl = ax64 - rl
    var dh = rh - ax64
    var gap = rh - rl
    var diff = dl - dh
    if diff < 0.0:
        diff = -diff
    if diff > 1e-6 * gap:
        return repr
    if Float32(rh) != ax:
        return repr
    return (String("-") if neg else String("")) + up


def fmt32(x: Float32) -> String:
    return _rs_fmt(_tie_up_repr(x, String(x)))


def fmt64(x: Float64) -> String:
    return _rs_fmt(String(x))


# ---- Debug writers ----------------------------------------------------------------------------


def put_f2(mut s: String, p: F2):
    s += "[" + fmt32(p[0]) + ", " + fmt32(p[1]) + "]"


def put_f4(mut s: String, r: F4):
    s += "[" + fmt32(r[0]) + ", " + fmt32(r[1]) + ", " + fmt32(r[2]) + ", " + fmt32(r[3]) + "]"


def put_points(mut s: String, pts: List[F2]):
    s += "["
    for i in range(len(pts)):
        if i > 0:
            s += ", "
        put_f2(s, pts[i])
    s += "]"


def put_contours(mut s: String, contours: List[List[F2]]):
    s += "["
    for i in range(len(contours)):
        if i > 0:
            s += ", "
        put_points(s, contours[i])
    s += "]"


def put_color(mut s: String, c: Color):
    s += (
        "Color { r: " + fmt32(c.r) + ", g: " + fmt32(c.g) + ", b: " + fmt32(c.b)
        + ", a: " + fmt32(c.a) + " }"
    )


def put_cap(mut s: String, cap: LineCap):
    if cap == LineCap.Butt:
        s += "Butt"
    elif cap == LineCap.Square:
        s += "Square"
    else:
        s += "Round"


def put_rule(mut s: String, rule: FillRule):
    if rule == FillRule.EvenOdd:
        s += "EvenOdd"
    else:
        s += "NonZero"


def put_bool(mut s: String, b: Bool):
    s += "true" if b else "false"


def put_area(mut s: String, area: Area):
    # Rust: Area(Arc<Inner>) -> Inner { contours, rule, bounds, verts, tris, rect }.
    s += "Area(Inner { contours: "
    var n = len(area.ends)
    if n == 0:
        s += "Empty"
    else:
        var same = n == 1 and len(area.pts) == len(area.verts)
        if same:
            for i in range(len(area.pts)):
                if area.pts[i][0] != area.verts[i][0] or area.pts[i][1] != area.verts[i][1]:
                    same = False
                    break
        if same:
            s += "SameAsVerts"
        else:
            s += "Flat { pts: "
            put_points(s, area.pts)
            s += ", ends: ["
            for i in range(n):
                if i > 0:
                    s += ", "
                s += String(area.ends[i])
            s += "], cached: OnceLock(<uninit>) }"
    s += ", rule: "
    put_rule(s, area.rule)
    s += ", bounds: "
    if area.has_bounds:
        s += "Some("
        put_f4(s, area.bounds_v)
        s += ")"
    else:
        s += "None"
    s += ", verts: "
    put_points(s, area.verts)
    s += ", tris: ["
    for i in range(len(area.tris)):
        if i > 0:
            s += ", "
        var t = area.tris[i].copy()
        s += "([" + String(t.a) + ", " + String(t.b) + ", " + String(t.c) + "], " + String(t.mask) + ")"
    s += "], rect: "
    if area.has_rect:
        s += "Some(("
        put_f4(s, area.rect)
        s += ", "
        put_f4(s, area.radii)
        s += "))"
    else:
        s += "None"
    s += " })"


def put_gradient(mut s: String, g: Gradient):
    # Only linear gradients occur in the corpus; the Rust variant is `Linear { start, end }`.
    s += "Gradient { kind: Linear { start: "
    put_f2(s, g.start)
    s += ", end: "
    put_f2(s, g.end)
    s += " }, stops: ["
    for i in range(len(g.positions)):
        if i > 0:
            s += ", "
        s += "(" + fmt32(g.positions[i]) + ", "
        put_color(s, g.colors[i])
        s += ")"
    s += "] }"


def put_op(mut s: String, op: Op):
    var k = op.kind
    if k == OP_STROKE:
        s += "Stroke { points: "
        put_points(s, op.points)
        s += ", closed: "
        put_bool(s, op.closed)
        s += ", width: " + fmt32(op.width) + ", cap: "
        put_cap(s, op.cap)
        s += ", color: "
        put_color(s, op.color)
        s += " }"
    elif k == OP_FILL:
        s += "Fill { points: "
        put_points(s, op.points)
        s += ", color: "
        put_color(s, op.color)
        s += ", anti_alias: "
        put_bool(s, op.anti_alias)
        s += " }"
    elif k == OP_FILL_COMPOUND:
        s += "FillCompound { contours: "
        put_contours(s, op.contours)
        s += ", rule: "
        put_rule(s, op.rule)
        s += ", color: "
        put_color(s, op.color)
        s += ", anti_alias: "
        put_bool(s, op.anti_alias)
        s += " }"
    elif k == OP_FILL_AREA:
        s += "FillArea { area: "
        put_area(s, op.area)
        s += ", color: "
        put_color(s, op.color)
        s += ", anti_alias: "
        put_bool(s, op.anti_alias)
        s += " }"
    elif k == OP_RECT:
        s += "Rect { rect: "
        put_f4(s, op.rect)
        s += ", radius: " + fmt32(op.radius) + ", color: "
        put_color(s, op.color)
        s += " }"
    elif k == OP_FILL_GRADIENT:
        s += "FillGradient { points: "
        put_points(s, op.points)
        s += ", gradient: " + String(op.gradient) + " }"
    elif k == OP_FILL_COMPOUND_GRADIENT:
        s += "FillCompoundGradient { contours: "
        put_contours(s, op.contours)
        s += ", rule: "
        put_rule(s, op.rule)
        s += ", gradient: " + String(op.gradient) + " }"
    elif k == OP_FILL_AREA_GRADIENT:
        s += "FillAreaGradient { area: "
        put_area(s, op.area)
        s += ", gradient: " + String(op.gradient) + " }"
    elif k == OP_RECT_GRADIENT:
        s += "RectGradient { rect: "
        put_f4(s, op.rect)
        s += ", radii: "
        put_f4(s, op.radii)
        s += ", gradient: " + String(op.gradient) + " }"
    else:
        # Variants the corpus never produces (Segment, Hidden, StrokeStyled, RectCorners, Tris,
        # FillDiagram) are not dumped; the marker makes any such op show up in the diff.
        s += "UNSUPPORTED_KIND_" + String(k)


def dump_shape(shape: Shape) -> String:
    var s = String("Shape { ops: [")
    for i in range(len(shape.ops)):
        if i > 0:
            s += ", "
        put_op(s, shape.ops[i])
    s += "], gradients: ["
    for i in range(len(shape.gradients)):
        if i > 0:
            s += ", "
        put_gradient(s, shape.gradients[i])
    s += "], view_box: "
    if shape.has_view_box:
        s += "Some(["
        s += fmt32(shape.view_box_size[0]) + ", " + fmt32(shape.view_box_size[1]) + "])"
    else:
        s += "None"
    s += ", fixed_arity: "
    put_bool(s, shape.fixed_arity)
    s += " }"
    return s


def file_name(idx: Int) -> String:
    var d0 = idx // 100
    var d1 = (idx // 10) % 10
    var d2 = idx % 10
    return "lottie_" + String(d0) + String(d1) + String(d2) + ".json"


def main() raises:
    var failures = 0
    for idx in range(FILE_COUNT):
        var name = file_name(idx)
        var bytes = Path(CORPUS + name).read_bytes()
        var err = LottieError(0, String(""))
        var parsed = parse_lottie_slice(bytes, LottieLimits.default(), err)
        if not parsed:
            failures += 1
            print("file " + name + " ERROR " + err.message)
            continue
        var anim = parsed.value().copy()
        var fr = anim.frame_rate
        var ip = anim.in_frame
        print(
            "file " + name + " fr=" + fmt64(fr) + " ip=" + fmt64(ip) + " op="
            + fmt64(anim.out_frame) + " warnings=" + String(len(anim.warnings))
        )
        for frame in range(FRAMES):
            var t = (ip + Float64(frame)) / fr
            var shape = anim.sample_shape(t)
            print("frame " + String(frame) + " t=" + fmt64(t) + " " + dump_shape(shape))
    print("total files=" + String(FILE_COUNT) + " failures=" + String(failures))
