# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/outline/build.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""One glyph's outline as the GPU reads it: quadratic Beziers in font units (y up), split into
xy-monotone pieces, CoreText's dilation pieces and bevel connectors, filed into row bands.

Deviations (correctness-only rule):
- `BuildScratch` (reusable thread-local buffers) is not ported: every call allocates fresh lists.
  The results are the same; only allocation churn differs.
- The bounded diagram builder lives in `outline/build/bounded.mojo` (Rust re-exports it here;
  Mojo cannot import a module that imports this one back, so callers import it directly).
- Element sorting uses an insertion sort with the same strict total order as upstream
  (x_max descending by `total_cmp`, then element index ascending), so the output order is
  identical to upstream's unstable sort, which cannot observe ties.
"""
from std.memory import bitcast
from std.math import cbrt, ceil, floor, sqrt
from rune_svg.geom import Command, CMD_MOVE_TO, CMD_LINE_TO, CMD_QUAD_TO, CMD_CURVE_TO, CMD_CLOSE

comptime Texel = SIMD[DType.uint32, 4]
comptime V4 = SIMD[DType.float32, 4]
# A flat quadratic in lanes 0..5: x0, y0, cx, cy, x1, y1 (lanes 6 and 7 unused, zero).
comptime Quad = SIMD[DType.float64, 8]

comptime TARGET_PER_BAND: Int = 10
comptime MAX_BANDS: Int = 64
comptime SORT_MIN: Int = 4
comptime CONNECTOR: UInt32 = 1 << 8
comptime CUBIC_TOLERANCE: Float64 = 0.1


def quad(a0: Float64, a1: Float64, a2: Float64, a3: Float64, a4: Float64, a5: Float64) -> Quad:
    return Quad(a0, a1, a2, a3, a4, a5, 0.0, 0.0)


@fieldwise_init
struct Span(Copyable, ImplicitlyCopyable):
    """A contour's slice `[start, end)` of the flat quad list (Rust `Range<usize>`)."""
    var start: Int
    var end: Int


@fieldwise_init
struct Element(Copyable, ImplicitlyCopyable):
    """One drawn element: a moved monotone piece, or a connector at `q[0..2]`."""
    var q: Quad
    var code: UInt32

    def connector(self) -> Bool:
        return (self.code & CONNECTOR) != 0

    def y_lo(self) -> Float64:
        return min(self.q[1], self.q[5])

    def y_hi(self) -> Float64:
        return max(self.q[1], self.q[5])

    def x_max(self) -> Float64:
        return max(self.q[0], max(self.q[2], self.q[4]))


@fieldwise_init
struct Built(Movable):
    """A built record, positions relative to its own first texel."""
    var texels: List[Texel]
    var bbox: V4
    var upem: Float32


def total_key(x: Float64) -> Int64:
    """Orders Float64 like `f64::total_cmp`: negative floats have their magnitude bits flipped."""
    var b = bitcast[DType.int64](x)
    if b < 0:
        b = b ^ 0x7FFFFFFFFFFFFFFF
    return b


def x_max_before(elements: List[Element], a: Int, c: Int) -> Bool:
    """`small_sort_unstable_by` predicate: `a` sorts before `c` (x_max descending, index ascending)."""
    var ka = total_key(elements[a].x_max())
    var kc = total_key(elements[c].x_max())
    if kc != ka:
        return kc < ka
    return a < c


def _sort_bucket(mut bucket: List[Int], elements: List[Element]):
    """Insertion sort; the predicate is a strict total order on distinct indices."""
    for i in range(1, len(bucket)):
        var item = bucket[i]
        var j = i
        while j > 0 and x_max_before(elements, item, bucket[j - 1]):
            bucket[j] = bucket[j - 1]
            j -= 1
        bucket[j] = item


def _sign(v: Float32) -> Int:
    if v > 0.0:
        return 1
    if v < 0.0:
        return -1
    return 0


def code(x: Int, y: Int) -> UInt32:
    """The move code of x step `x` (-1..=1) and y step `y` (0..=2): `x + 1` in bits 0-1, `y` in bits 2-3."""
    return UInt32((x + 1) | (y << 2))


def direction_code(q: Quad) -> UInt32:
    """CoreGraphics' move for a piece: x by the sign of its y travel, y up by r less r times the
    sign of its x travel, signs taken in f32 as upstream takes them."""
    var dx = Float32(q[4]) - Float32(q[0])
    var dy = Float32(q[5]) - Float32(q[1])
    return code(_sign(dy), 1 - _sign(dx))


def signed_area_quads(quads: List[Quad]) -> Float64:
    """Signed area over flattened quads: positive when outer contours run anticlockwise."""
    var total: Float64 = 0.0
    for q in quads:
        total += (
            2.0 * (q[0] * q[3] - q[1] * q[2])
            + (q[0] * q[5] - q[1] * q[4])
            + 2.0 * (q[2] * q[5] - q[3] * q[4])
        )
    return total / 6.0


def reverse_contours(mut quads: List[Quad], ranges: List[Span]):
    """Reverses every contour span in place so holes keep winding against the outer contours."""
    for r in ranges:
        var lo = r.start
        var hi = r.end - 1
        while lo < hi:
            var tmp = quads[lo]
            quads[lo] = quads[hi]
            quads[hi] = tmp
            lo += 1
            hi -= 1
        for i in range(r.start, r.end):
            var q = quads[i]
            quads[i] = Quad(q[4], q[5], q[2], q[3], q[0], q[1], 0.0, 0.0)


def extremum_t(p0: Float64, p1: Float64, p2: Float64) -> Optional[Float64]:
    var a = p0 - 2.0 * p1 + p2
    if a == 0.0:
        return None
    var t = (p0 - p1) / a
    if t > 0.0 and t < 1.0:
        return t
    return None


def subdivide(q: Quad, t: Float64) -> Tuple[Quad, Quad]:
    var x01 = q[0] + (q[2] - q[0]) * t
    var y01 = q[1] + (q[3] - q[1]) * t
    var x12 = q[2] + (q[4] - q[2]) * t
    var y12 = q[3] + (q[5] - q[3]) * t
    var xm = x01 + (x12 - x01) * t
    var ym = y01 + (y12 - y01) * t
    return (quad(q[0], q[1], x01, y01, xm, ym), quad(xm, ym, x12, y12, q[4], q[5]))


def monotone_array(q: Quad) -> Tuple[List[Quad], Int]:
    """`geometry.js` `pushMonotonePieces`: `q` split at its x and y extrema (at most 3 pieces)."""
    var tx = extremum_t(q[0], q[2], q[4])
    var ty = extremum_t(q[1], q[3], q[5])
    var first: Optional[Float64] = None
    var second: Optional[Float64] = None
    if tx and ty:
        first = min(tx.value(), ty.value())
        second = max(tx.value(), ty.value())
    elif tx:
        first = tx
    elif ty:
        first = ty
    var out: List[Quad] = [Quad(0.0), Quad(0.0), Quad(0.0)]
    var length = 0
    var rest = q
    var consumed: Float64 = 0.0
    for k in range(2):
        var maybe = first if k == 0 else second
        if not maybe:
            continue
        var t = maybe.value()
        var local = (t - consumed) / (1.0 - consumed)
        if not (local > 0.0 and local < 1.0):
            continue
        var halves = subdivide(rest, local)
        out[length] = halves[0]
        length += 1
        rest = halves[1]
        consumed = t
    out[length] = rest
    length += 1
    return (out^, length)


def cubic_quad_error(p: List[SIMD[DType.float64, 2]]) -> Float64:
    """The error of one quadratic is sqrt(3)/36 of the third difference."""
    var d0 = p[3][0] - 3.0 * p[2][0] + 3.0 * p[1][0] - p[0][0]
    var d1 = p[3][1] - 3.0 * p[2][1] + 3.0 * p[1][1] - p[0][1]
    return sqrt(d0 * d0 + d1 * d1) * sqrt(Float64(3.0)) / 36.0


def _at(p: List[SIMD[DType.float64, 2]], t: Float64) -> SIMD[DType.float64, 2]:
    var u = 1.0 - t
    var w0 = u * u * u
    var w1 = 3.0 * u * u * t
    var w2 = 3.0 * u * t * t
    var w3 = t * t * t
    var x = w0 * p[0][0] + w1 * p[1][0] + w2 * p[2][0] + w3 * p[3][0]
    var y = w0 * p[0][1] + w1 * p[1][1] + w2 * p[2][1] + w3 * p[3][1]
    return SIMD[DType.float64, 2](x, y)


def _tangent(p: List[SIMD[DType.float64, 2]], t: Float64) -> SIMD[DType.float64, 2]:
    var u = 1.0 - t
    var x = 3.0 * (u * u * (p[1][0] - p[0][0]) + 2.0 * u * t * (p[2][0] - p[1][0]) + t * t * (p[3][0] - p[2][0]))
    var y = 3.0 * (u * u * (p[1][1] - p[0][1]) + 2.0 * u * t * (p[2][1] - p[1][1]) + t * t * (p[3][1] - p[2][1]))
    return SIMD[DType.float64, 2](x, y)


def cubic_quads_step(p: List[SIMD[DType.float64, 2]], n: Int, mut out: List[Quad]):
    for i in range(n):
        var t0 = Float64(i) / Float64(n)
        var t1 = Float64(i + 1) / Float64(n)
        var a = _at(p, t0)
        var b = _at(p, t1)
        var ta = _tangent(p, t0)
        var tb = _tangent(p, t1)
        var den = ta[0] * tb[1] - ta[1] * tb[0]
        var c: SIMD[DType.float64, 2]
        if abs(den) > 1e-12:
            var s = ((b[0] - a[0]) * tb[1] - (b[1] - a[1]) * tb[0]) / den
            c = SIMD[DType.float64, 2](a[0] + ta[0] * s, a[1] + ta[1] * s)
        else:
            var m = _at(p, (t0 + t1) / 2.0)
            c = SIMD[DType.float64, 2](2.0 * m[0] - (a[0] + b[0]) / 2.0, 2.0 * m[1] - (a[1] + b[1]) / 2.0)
        # A control point far off the chord means an inflection: the midpoint fit is safer.
        var cdx = b[0] - a[0]
        var cdy = b[1] - a[1]
        var odx = c[0] - (a[0] + b[0]) / 2.0
        var ody = c[1] - (a[1] + b[1]) / 2.0
        var chord2 = cdx * cdx + cdy * cdy
        var off2 = odx * odx + ody * ody
        if not (abs(den) > 1e-12 and off2 <= chord2 * 4.0):
            var m = _at(p, (t0 + t1) / 2.0)
            c = SIMD[DType.float64, 2](2.0 * m[0] - (a[0] + b[0]) / 2.0, 2.0 * m[1] - (a[1] + b[1]) / 2.0)
        out.append(quad(a[0], a[1], c[0], c[1], b[0], b[1]))


def cubic_quads(p: List[SIMD[DType.float64, 2]], mut out: List[Quad]):
    """A cubic as quadratics, as many as keep the error under `CUBIC_TOLERANCE` font units."""
    var err = cubic_quad_error(p)
    var v = ceil(cbrt(err / CUBIC_TOLERANCE))
    var n = 1
    if v >= 1.0:
        n = 16 if v > 16.0 else Int(v)
    cubic_quads_step(p, n, out)


def _cubic_points(c0: SIMD[DType.float64, 2], c1: SIMD[DType.float64, 2], c2: SIMD[DType.float64, 2],
                  c3: SIMD[DType.float64, 2]) -> List[SIMD[DType.float64, 2]]:
    return [c0, c1, c2, c3]


def _pt(x: Float32, y: Float32, unit: Float64, skew: Float64) -> SIMD[DType.float64, 2]:
    """`rune_svg::Point` to font units: x sheared by `skew` times y, then scaled by `unit`."""
    var fx = Float64(x)
    var fy = Float64(y)
    return SIMD[DType.float64, 2]((fx + fy * skew) * unit, fy * unit)


def _close(mut quads: List[Quad], mut ranges: List[Span], cur: SIMD[DType.float64, 2], start: SIMD[DType.float64, 2]):
    if len(ranges) > 0 and ranges[len(ranges) - 1].start < ranges[len(ranges) - 1].end:
        quads.append(quad(cur[0], cur[1], (cur[0] + start[0]) / 2.0, (cur[1] + start[1]) / 2.0, start[0], start[1]))
        ranges[len(ranges) - 1].end = len(quads)


def contours_into(commands: List[Command], unit: Float64, skew: Float64,
                  mut quads: List[Quad], mut ranges: List[Span]):
    """Converts `commands` into flat quads and records each contour's slice span, with the same
    post-`Close` trailing-segment behaviour as upstream."""
    quads.clear()
    ranges.clear()
    var cur = SIMD[DType.float64, 2](0.0)
    var start = SIMD[DType.float64, 2](0.0)
    var open = False
    for cmd in commands:
        if cmd.kind == CMD_MOVE_TO:
            if open:
                _close(quads, ranges, cur, start)
            var a = _pt(cmd.p0.x, cmd.p0.y, unit, skew)
            cur = a
            start = a
            open = True
            var idx = len(quads)
            ranges.append(Span(idx, idx))
        elif cmd.kind == CMD_LINE_TO:
            var a = _pt(cmd.p0.x, cmd.p0.y, unit, skew)
            if len(ranges) > 0:
                quads.append(quad(cur[0], cur[1], (cur[0] + a[0]) / 2.0, (cur[1] + a[1]) / 2.0, a[0], a[1]))
                ranges[len(ranges) - 1].end = len(quads)
            cur = a
        elif cmd.kind == CMD_QUAD_TO:
            var c1 = _pt(cmd.p0.x, cmd.p0.y, unit, skew)
            var a = _pt(cmd.p1.x, cmd.p1.y, unit, skew)
            if len(ranges) > 0:
                quads.append(quad(cur[0], cur[1], c1[0], c1[1], a[0], a[1]))
                ranges[len(ranges) - 1].end = len(quads)
            cur = a
        elif cmd.kind == CMD_CURVE_TO:
            var c1 = _pt(cmd.p0.x, cmd.p0.y, unit, skew)
            var c2 = _pt(cmd.p1.x, cmd.p1.y, unit, skew)
            var a = _pt(cmd.p2.x, cmd.p2.y, unit, skew)
            if len(ranges) > 0:
                cubic_quads(_cubic_points(cur, c1, c2, a), quads)
                ranges[len(ranges) - 1].end = len(quads)
            cur = a
        elif cmd.kind == CMD_CLOSE:
            if open:
                _close(quads, ranges, cur, start)
            cur = start
            open = False
    if open:
        _close(quads, ranges, cur, start)


def dilation_elements(contour: List[Quad], lo: Int, hi: Int, mut out: List[Element]):
    """A contour's moved pieces and the bevels between them. The last piece is the closing line,
    or a point where the contour already ended on its start: CoreGraphics moves that point up by r
    alone, which shapes the bevel at the start."""
    if hi <= lo:
        return
    var pieces: List[Quad] = []
    var codes: List[UInt32] = []
    for i in range(lo, hi):
        var q = contour[i]
        if q[0] == q[4] and q[1] == q[5]:
            pieces.append(q)
            codes.append(code(0, 1))
            continue
        var split = monotone_array(q)
        for k in range(split[1]):
            var s = split[0][k]
            pieces.append(s)
            codes.append(direction_code(s))
    var n = len(pieces)
    for i in range(n):
        var q = pieces[i]
        var c = codes[i]
        if q[1] != q[3] or q[1] != q[5]:
            out.append(Element(q, c | (c << 4)))
        var nxt = codes[(i + 1) % n]
        if nxt != c:
            var p = quad(q[4], q[5], q[4], q[5], q[4], q[5])
            out.append(Element(p, c | (nxt << 4) | CONNECTOR))


def _f(v: Float64) -> UInt32:
    return bitcast[DType.uint32](Float32(v))


def bands_into(y0: Float64, y1: Float64, elements: List[Element], mut texels: List[Texel]):
    """Encodes the record's texels: header `[band base, band count, y0, 1 / band height]`, one texel
    per band `[first element, count]`, then each band's elements, two texels each: `[p0, p1]`,
    `[p2, code, right edge]`. Element and band offsets are relative to the header."""
    var n = len(elements)
    var r = 1 if n <= TARGET_PER_BAND else min((n + TARGET_PER_BAND - 1) // TARGET_PER_BAND, MAX_BANDS)
    var inv_h: Float64 = 0.0
    if r > 1 and y1 > y0:
        inv_h = Float64(r) / (y1 - y0)
    if inv_h == 0.0:
        r = 1
    var counts: List[Int] = []
    for _ in range(r):
        counts.append(0)
    # Pass 1: count per-band references.
    for e in elements:
        var b_lo = _band(e.y_lo(), y0, inv_h, r)
        if e.connector():
            counts[b_lo] += 1
            continue
        var b_hi = _band(e.y_hi(), y0, inv_h, r)
        for b in range(b_lo, b_hi + 1):
            counts[b] += 1
    var offsets: List[Int] = [0]
    var cursor = 0
    for b in range(r):
        cursor += counts[b]
        offsets.append(cursor)
    var total_refs = cursor
    # Pass 2: scatter element indices in ascending insertion order into the flat CSR buffer.
    var write: List[Int] = []
    for b in range(r):
        write.append(offsets[b])
    var items: List[Int] = []
    for _ in range(total_refs):
        items.append(0)
    for k in range(n):
        var e = elements[k]
        var b_lo = _band(e.y_lo(), y0, inv_h, r)
        if e.connector():
            items[write[b_lo]] = k
            write[b_lo] += 1
            continue
        var b_hi = _band(e.y_hi(), y0, inv_h, r)
        for b in range(b_lo, b_hi + 1):
            items[write[b]] = k
            write[b] += 1
    texels.clear()
    texels.append(Texel(1, UInt32(r), _f(y0), bitcast[DType.uint32](Float32(inv_h))))
    for _ in range(r):
        texels.append(Texel(0, 0, 0, 0))
    for b in range(r):
        var lo = offsets[b]
        var hi = offsets[b + 1]
        var bucket: List[Int] = []
        for i in range(lo, hi):
            bucket.append(items[i])
        if len(bucket) > SORT_MIN:
            _sort_bucket(bucket, elements)
        texels[1 + b] = Texel(UInt32(len(texels)), UInt32(len(bucket)), 0, 0)
        for k in bucket:
            var e = elements[k]
            texels.append(Texel(_f(e.q[0]), _f(e.q[1]), _f(e.q[2]), _f(e.q[3])))
            texels.append(Texel(_f(e.q[4]), _f(e.q[5]), e.code, _f(e.x_max())))


def _band(y: Float64, y0: Float64, inv_h: Float64, r: Int) -> Int:
    """Band of `y`; NaN and negatives map to band 0 as `f64::max(0.0)` does upstream."""
    if inv_h == 0.0:
        return 0
    var v = floor((y - y0) * inv_h)
    if not (v > 0.0):
        return 0
    if v >= Float64(r - 1):
        return r - 1
    return Int(v)


def build_into(commands: List[Command], unit: Float64, skew: Float64) -> Optional[Built]:
    """Builds `commands` (y up, `unit` font units each) leaning `skew` (tan of the oblique angle)."""
    var quads: List[Quad] = []
    var ranges: List[Span] = []
    contours_into(commands, unit, skew, quads, ranges)
    if len(quads) == 0:
        return None
    if signed_area_quads(quads) < 0.0:
        reverse_contours(quads, ranges)
    var elements: List[Element] = []
    for r in ranges:
        dilation_elements(quads, r.start, r.end, elements)
    var lo_x = Float64(1.7976931348623157e308)
    var lo_y = lo_x
    var hi_x = -lo_x
    var hi_y = -lo_x
    for q in quads:
        lo_x = min(lo_x, min(q[0], min(q[2], q[4])))
        lo_y = min(lo_y, min(q[1], min(q[3], q[5])))
        hi_x = max(hi_x, max(q[0], max(q[2], q[4])))
        hi_y = max(hi_y, max(q[1], max(q[3], q[5])))
    if not (hi_x >= lo_x and hi_y >= lo_y):
        return None
    var texels: List[Texel] = []
    bands_into(lo_y, hi_y, elements, texels)
    var bbox = V4(Float32(lo_x), Float32(lo_y), Float32(hi_x), Float32(hi_y))
    return Built(texels^, bbox, 0.0)
