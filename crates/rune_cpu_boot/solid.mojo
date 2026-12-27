# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cpu-boot/src/bin.rs (Solid, interior, clip_span) and raster/segments.rs (centres)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""A rounded box and how far inside its edge a pixel centre must be to be whole: the region of
pixels a box kind paints in one colour, plus the clip's whole / row-constant spans.

Upstream computes these per tile-row-run (`segments`); this port evaluates them per row, which
differs only for pixels the run would have shaded one by one.
"""
from std.math import inf, ceil, floor, isnan
from rune_paint.types import V4
from rune_paint.instance import Instance, Kind
from rune_cpu_boot.clip import Clip
from rune_cpu_boot.shade import has_sides, is_slanted, sides_inner
import rune_paint.shader_consts as sc


@fieldwise_init
struct Span(Copyable, ImplicitlyCopyable):
    var a: Float32
    var b: Float32

    @staticmethod
    def empty() -> Span:
        return Span(inf[DType.float32](), -inf[DType.float32]())

    def is_empty(self) -> Bool:
        return not (self.a <= self.b)


def intersect(x: Span, y: Span) -> Span:
    return Span(max(x.a, y.a), min(x.b, y.b))


def corner_extent(radius: Float32) -> Float32:
    if radius < 0.0:
        return -radius * sc.CONTINUOUS_K
    return radius


@fieldwise_init
struct Solid(Copyable, ImplicitlyCopyable):
    var edges: V4
    var radii: V4
    var inset: Float32

    def _reach(self, r: Float32, m: Float32) -> Float32:
        if r < 0.0:
            return corner_extent(-min(-r, m))
        return min(r, m)

    def span(self, y: Float32) -> Span:
        """The pixel centres `[a, b]` on row `y` at least `inset` inside the box, conservatively
        near rounded corners."""
        var x0 = self.edges[0]
        var y0 = self.edges[1]
        var x1 = self.edges[2]
        var y1 = self.edges[3]
        var top = y - y0
        var bottom = y1 - y
        var t = self.inset
        if top < t or bottom < t:
            return Span.empty()
        var m = min((x1 - x0) * 0.5, (y1 - y0) * 0.5)
        var mid_y = y0 + (y1 - y0) * 0.5
        var mid_eps = max(abs(y0), abs(y1)) * (4.0 * Float32(1.1920929e-07))
        var rl: Float32
        var rr: Float32
        if y < mid_y - mid_eps:
            rl = self._reach(self.radii[0], m)
            rr = self._reach(self.radii[1], m)
        elif y > mid_y + mid_eps:
            rl = self._reach(self.radii[3], m)
            rr = self._reach(self.radii[2], m)
        else:
            rl = max(self._reach(self.radii[0], m), self._reach(self.radii[3], m))
            rr = max(self._reach(self.radii[1], m), self._reach(self.radii[2], m))
        var near = min(top, bottom)
        var a = x0 + (max(rl, t) if (rl > 0.0 and near <= rl + mid_eps) else t)
        var b = x1 - (max(rr, t) if (rr > 0.0 and near <= rr + mid_eps) else t)
        return Span(a, b)


def interior(i: Instance) -> Optional[Solid]:
    """Where a `KIND_RECT` or `KIND_GRADIENT` paints its fill whole, over nothing of its border."""
    var kind = i.kind()
    var is_rect = Bool(kind) and kind.value() == Kind.Rect
    if is_rect and (is_slanted(i) or i.uv[2] < 0.0):
        return None
    var edges = V4(i.rect[0], i.rect[1], i.rect[0] + i.rect[2], i.rect[1] + i.rect[3])
    var soft = max(i.params[2], sc.SOFT_MIN)
    var bw = i.params[0]
    if bw <= 0.0:
        return Solid(edges, i.radii, soft)
    if is_rect and has_sides(i):
        var hx = i.rect[2] * 0.5
        var hy = i.rect[3] * 0.5
        var si = sides_inner(i, i.rect[0] + hx, i.rect[1] + hy, hx, hy)
        return Solid(V4(si.c[0] - si.h[0], si.c[1] - si.h[1], si.c[0] + si.h[0], si.c[1] + si.h[1]), si.radii, soft)
    return Solid(edges, i.radii, soft + bw)


def clip_span(clip: Clip, y: Float32) -> Span:
    """Where on row `y` the clip is whole (`clip_alpha` is 1)."""
    var c = clip.rect
    if not (c[2] > c[0] and c[3] > c[1]):
        return Span.empty()
    var inset = clip.inset()
    if y < c[1] + inset[1] or y > c[3] - inset[3]:
        return Span.empty()
    var edges = Span(c[0] + inset[0], c[2] - inset[2])
    if clip.has_radii:
        return intersect(edges, Solid(c, clip.radii, 0.5).span(y))
    return edges


@fieldwise_init
struct RowSpan(Copyable, ImplicitlyCopyable):
    var span: Span
    var row_alpha: Float32


def clip_row_span(clip: Clip, y: Float32) -> RowSpan:
    """Horizontal span on row `y` where the clip alpha is constant across `x`, with that alpha."""
    var c = clip.rect
    if not (c[2] > c[0] and c[3] > c[1]):
        return RowSpan(Span.empty(), 0.0)
    var inset = clip.inset()
    var row_alpha = Float32(1.0)
    if not (y >= c[1] + inset[1] and y <= c[3] - inset[3]):
        row_alpha = clip.vertical_alpha(y)
    var edges = Span(c[0] + inset[0], c[2] - inset[2])
    var span = edges
    if clip.has_radii:
        if (c[2] - c[0]) > 4194304.0 or (c[3] - c[1]) > 4194304.0:
            span = Span.empty()
        else:
            span = intersect(edges, Solid(c, clip.radii, 0.5).span(y))
    return RowSpan(span, row_alpha)


def centres(span: Span, x0: Int, x1: Int) -> Tuple[Int, Int]:
    """Pixel indices `[ia, ib)` whose centres lie in `[a, b]`, within `x0..x1`."""
    if isnan(span.a) or isnan(span.b) or span.a > span.b:
        return (x1, x1)
    var a = Int(min(max(ceil(span.a - 0.5), Float32(x0)), Float32(x1)))
    var b = Int(min(max(floor(span.b - 0.5) + 1.0, Float32(a)), Float32(x1)))
    return (a, b)
