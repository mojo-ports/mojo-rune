# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/outline/build.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Build reusable row bands from quadratic TrueType contours."""
from rune_font.outline import PathSink, CMD_MOVE, CMD_LINE, CMD_QUAD, CMD_CLOSE
from rune_font.glyf import GlyphScratch, outline_glyf_glyph
from rune_font.sfnt import FontRef
from rune_text_raster.outline.mod import V2, V4

comptime Point64 = SIMD[DType.float64, 2]


@fieldwise_init
struct Quad(Copyable, ImplicitlyCopyable):
    var a: Point64
    var b: Point64
    var c: Point64

    def right(self) -> Float64:
        return max(self.a[0], max(self.b[0], self.c[0]))

    def direction(self) -> V2:
        var d = self.c.cast[DType.float32]() - self.a.cast[DType.float32]()
        return V2(_sign(d[1]), 1 - _sign(d[0]))


def _sign(x: Float32) -> Float32:
    return Float32(Int(x > 0) - Int(x < 0))


@fieldwise_init
struct Element(Copyable, ImplicitlyCopyable):
    var q: Quad
    var start: V2
    var end: V2
    var connector: Bool


@fieldwise_init
struct Built(Copyable):
    var bbox: V4
    var upem: Float32
    var inv_h: Float32
    var offsets: List[Int]
    var elements: List[Element]


def _extremum_t(q: Quad, i: Int) -> Float64:
    var a = q.a[i] - 2 * q.b[i] + q.c[i]
    if a != 0:
        var t = (q.a[i] - q.b[i]) / a
        if t > 0 and t < 1:
            return t
    return 1


def _monotone(q: Quad, mut pieces: List[Quad]):
    if q.a[0] == q.c[0] and q.a[1] == q.c[1]:
        pieces.append(q)
        return
    var tx = _extremum_t(q, 0)
    var ty = _extremum_t(q, 1)
    var rest = q
    var used: Float64 = 0
    for i in range(2):
        var t = min(tx, ty) if i == 0 else max(tx, ty)
        var u = (t - used) / (1 - used)
        if u > 0 and u < 1:
            var a = rest.a + (rest.b - rest.a) * u
            var b = rest.b + (rest.c - rest.b) * u
            var m = a + (b - a) * u
            pieces.append(Quad(rest.a, a, m))
            rest = Quad(m, b, rest.c)
            used = t
    pieces.append(rest)


def _cross(a: Point64, b: Point64) -> Float64:
    return a[0] * b[1] - a[1] * b[0]


def _bands(bbox: V4, upem: Float32, elements: List[Element]) -> Built:
    var count = max(1, min(64, (len(elements) + 9) // 10))
    var y0 = Float64(bbox[1])
    var height = Float64(bbox[3]) - y0
    if height == 0:
        count = 1
    var inv_h = Float64(count) / height if count > 1 else Float64(0)
    var offsets: List[Int] = [0]
    var ordered = List[Element]()
    for band in range(count):
        var base = len(ordered)
        for e in elements:
            var lo = min(e.q.a[1], e.q.c[1])
            var hi = max(e.q.a[1], e.q.c[1])
            if min(count - 1, Int((lo - y0) * inv_h)) <= band and band <= Int((hi - y0) * inv_h):
                ordered.append(e)
        if len(ordered) - base > 4:
            for i in range(base + 1, len(ordered)):
                var item = ordered[i]
                var j = i
                while j > base and ordered[j - 1].q.right() < item.q.right():
                    ordered[j] = ordered[j - 1]
                    j -= 1
                ordered[j] = item
        offsets.append(len(ordered))
    return Built(bbox, upem, Float32(inv_h), offsets^, ordered^)


def build(path: PathSink, upem: Float32) raises -> Optional[Built]:
    var quads = List[Quad]()
    var ends = List[Int]()
    var k = 0
    var start = Point64(0)
    var cur = start
    for cmd in path.cmds:
        var end = start
        var control = start
        if cmd == CMD_QUAD:
            control = Point64(Float64(path.coords[k]), Float64(path.coords[k + 1]))
            k += 2
        if cmd != CMD_CLOSE:
            if cmd != CMD_MOVE and cmd != CMD_LINE and cmd != CMD_QUAD:
                raise Error("Windfoil TrueType path requires quadratic commands")
            end = Point64(Float64(path.coords[k]), Float64(path.coords[k + 1]))
            k += 2
        if cmd == CMD_MOVE:
            start = end
        else:
            # Keep zero-length closing segments for the first bevel.
            if cmd != CMD_QUAD:
                control = (cur + end) * 0.5
            quads.append(Quad(cur, control, end))
            if cmd == CMD_CLOSE:
                ends.append(len(quads))
        cur = end
    if not quads:
        return None
    var area: Float64 = 0
    var lo = quads[0].a
    var hi = lo
    for q in quads:
        area += 2 * _cross(q.a, q.b) + _cross(q.a, q.c) + 2 * _cross(q.b, q.c)
        for i in range(2):
            lo[i] = min(lo[i], min(q.a[i], min(q.b[i], q.c[i])))
            hi[i] = max(hi[i], max(q.a[i], max(q.b[i], q.c[i])))
    var elements = List[Element]()
    var pieces = List[Quad]()
    var base = 0
    for stop in ends:
        pieces.clear()
        for i in range(base, stop):
            var q = quads[i] if area >= 0 else quads[stop - 1 - (i - base)]
            if area < 0:
                q = Quad(q.c, q.b, q.a)
            _monotone(q, pieces)
        for i in range(len(pieces)):
            var q = pieces[i]
            var d = q.direction()
            if q.a[1] != q.b[1] or q.a[1] != q.c[1]:
                elements.append(Element(q, d, d, False))
            var next = pieces[(i + 1) % len(pieces)].direction()
            if d[0] != next[0] or d[1] != next[1]:
                elements.append(Element(Quad(q.c, q.c, q.c), d, next, True))
        base = stop
    var bbox = V4(Float32(lo[0]), Float32(lo[1]), Float32(hi[0]), Float32(hi[1]))
    return _bands(bbox, upem, elements)


def extract(font: FontRef, gid: UInt16, mut scratch: GlyphScratch) raises -> Optional[Built]:
    var path = PathSink()
    _ = outline_glyf_glyph(font, gid, List[Int16](), scratch, path)
    return build(path, Float32(font.head().units_per_em))
