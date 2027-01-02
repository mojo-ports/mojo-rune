# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/macos/hint.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""CoreGraphics small-size y autohinting for TrueType outlines."""

from std.math import ceil, floor, inf, isfinite, trunc
from rune_font.be import GLYF
from rune_font.cff import CffScratch
from rune_font.glyf import GlyphScratch
from rune_font.outline import OutlineSink
from rune_font.outline_glyph import outline_glyph
from rune_font.sfnt import FontRef


@fieldwise_init
struct HintMetrics(Copyable, ImplicitlyCopyable):
    """Unscaled em, x-height, cap-height, font top, and descriptor stem height.
    """

    var upem: Float64
    var x_height: Float64
    var cap_height: Float64
    var max_y: Float64
    var stem_height: Float64


struct HintTransform(Movable):
    """Piecewise y transform values `[-d, a, b, B, c, C, e, E, l, m, u]`."""

    var values: List[Float64]

    def __init__(out self, var values: List[Float64]):
        self.values = values^

    def apply(self, y: Float64) -> Float64:
        if y < self.values[1]:
            return y
        if y <= self.values[2]:
            return (y - self.values[1]) * self.values[8] + self.values[1]
        if y <= self.values[4]:
            return (y - self.values[2]) * self.values[9] + self.values[3]
        if y <= self.values[6]:
            return y + (self.values[5] - self.values[4])
        return (y - self.values[6]) * self.values[10] + self.values[7]


def eligible(ppem: Float64) -> Bool:
    return ppem >= 7.0 and ppem <= 18.0 and ppem == floor(ppem)


def _slope(a: Float64, b: Float64) -> Float64:
    if b == 0.0:
        return 0.0
    return a / b


def _eval(
    m: HintMetrics,
    scale: Float64,
    d: Float64,
    x_target: Float64,
    cap_target: Float64,
) -> HintTransform:
    var stem = m.cap_height if m.stem_height == 0.0 else m.stem_height
    stem = min(stem, m.x_height * 0.333)
    stem = min(stem, (m.cap_height - m.x_height) * 0.5) * scale
    var lo = stem + d
    var x = m.x_height * scale + d
    var xt = x_target - d
    var cap = m.cap_height * scale + d
    var ct = cap_target - d
    var middle = m.cap_height * scale - stem - d
    var mt = ct - stem - 2.0 * d
    var top = m.max_y * scale + d
    var s1 = _slope(xt - lo, x - lo)
    var s2 = _slope(mt - xt, middle - x)
    var s3 = _slope(top - ct, top - cap)
    if s2 < 0.75 or s2 - s1 > 0.3:
        ct = cap
        mt = cap - stem - 2.0 * d
        s2 = _slope(mt - xt, middle - x)
        s3 = 1.0
    var values = List[Float64]()
    values.append(-d)
    values.append(lo)
    values.append(x)
    values.append(xt)
    values.append(middle)
    values.append(mt)
    values.append(cap)
    values.append(ct)
    values.append(s1)
    values.append(s2)
    values.append(s3)
    return HintTransform(values^)


def _round_positive(value: Float64) -> Float64:
    return trunc(value + 0.5)


def autohint(
    m: HintMetrics, ppem: Float64, d: Float64
) -> Optional[HintTransform]:
    if (
        not eligible(ppem)
        or not isfinite(d)
        or not isfinite(m.upem)
        or m.upem <= 0.0
        or not isfinite(m.x_height)
        or not isfinite(m.cap_height)
        or not isfinite(m.max_y)
        or not isfinite(m.stem_height)
        or m.x_height == m.cap_height
    ):
        return None
    var scale = ppem / m.upem
    if not isfinite(scale) or scale <= 0.0:
        return None
    var reference = min(ppem * 0.015125, 0.3)
    var xt = _round_positive(m.x_height * scale + 2.0 * reference)
    var ct = _round_positive(m.cap_height * scale + 2.0 * reference)
    var plain_x = _round_positive(m.x_height * scale)
    var plain_cap = _round_positive(m.cap_height * scale)
    if (
        not isfinite(xt)
        or not isfinite(ct)
        or not isfinite(plain_x)
        or not isfinite(plain_cap)
    ):
        return None
    if plain_x != xt:
        var candidate = _eval(m, scale, reference, xt, ct)
        var plain = _eval(m, scale, reference, plain_x, plain_cap)
        var candidate_cost = abs(candidate.values[8] - 1.0) + abs(
            candidate.values[9] - 1.0
        )
        var plain_cost = abs(plain.values[8] - 1.0) + abs(plain.values[9] - 1.0)
        var candidate_zero = _eval(m, scale, 0.0, xt, ct)
        var plain_zero = _eval(m, scale, 0.0, plain_x, plain_cap)
        candidate_cost += abs(candidate_zero.values[8] - 1.0) + abs(
            candidate_zero.values[9] - 1.0
        )
        plain_cost += abs(plain_zero.values[8] - 1.0) + abs(
            plain_zero.values[9] - 1.0
        )
        if candidate_cost > plain_cost:
            xt = plain_x
            ct = plain_cap
    var transform = _eval(m, scale, d, xt, ct)
    for value in transform.values:
        if not isfinite(value):
            return None
    if m.x_height / m.cap_height > 0.85 and transform.values[9] < 0.33:
        return None
    return Optional[HintTransform](transform^)


struct _MaxYPen(Movable, OutlineSink):
    var max_y: Float64
    var non_finite: Bool

    def __init__(out self):
        self.max_y = -inf[DType.float64]()
        self.non_finite = False

    def _push(mut self, y: Float32):
        var value = Float64(y)
        if isfinite(value):
            self.max_y = max(self.max_y, value)
        else:
            self.non_finite = True

    def move_to(mut self, x: Float32, y: Float32):
        _ = x
        self._push(y)

    def line_to(mut self, x: Float32, y: Float32):
        _ = x
        self._push(y)

    def quad_to(mut self, cx: Float32, cy: Float32, x: Float32, y: Float32):
        _ = cx
        _ = x
        self._push(cy)
        self._push(y)

    def curve_to(
        mut self,
        c1x: Float32,
        c1y: Float32,
        c2x: Float32,
        c2y: Float32,
        x: Float32,
        y: Float32,
    ):
        _ = c1x
        _ = c2x
        _ = x
        self._push(c1y)
        self._push(c2y)
        self._push(y)

    def close(mut self):
        pass


def _glyph_top(
    font: FontRef, glyph: UInt16, coords: List[Int16]
) -> Optional[Float64]:
    var pen = _MaxYPen()
    var glyf = GlyphScratch()
    var cff = CffScratch()
    try:
        _ = outline_glyph(font, glyph, coords, glyf, cff, pen)
    except:
        return None
    if pen.non_finite or not isfinite(pen.max_y):
        return None
    return Optional[Float64](pen.max_y)


def truetype_metrics(
    font: FontRef, coords: List[Int16]
) -> Optional[HintMetrics]:
    """TrueType metrics from `post` glyph names `o` and `X`; CFF faces are not hinted.
    """
    if not font.has_table(GLYF):
        return None
    var upem: UInt16
    var max_y: Int16
    try:
        var head = font.head()
        upem = head.units_per_em
        max_y = head.y_max
    except:
        return None
    if upem == 0:
        return None
    var o_id: UInt16 = 0
    var x_id: UInt16 = 0
    try:
        var o = font.glyph_id_by_name("o")
        if o:
            o_id = o.value()
    except:
        pass
    try:
        var x = font.glyph_id_by_name("X")
        if x:
            x_id = x.value()
    except:
        pass
    var x_top = _glyph_top(font, o_id, coords.copy())
    if not x_top:
        return None
    var cap_top = x_top.value()
    if x_id != o_id:
        var c = _glyph_top(font, x_id, coords.copy())
        if not c:
            return None
        cap_top = c.value()
    var stem = 0.0
    try:
        var name = font.name()
        var postscript = name.postscript_name()
        if postscript:
            var ps = postscript.value()
            if ps == "Helvetica":
                stem = 85.0
    except:
        pass
    return Optional[HintMetrics](
        HintMetrics(
            Float64(upem),
            x_top.value(),
            cap_top,
            Float64(max_y),
            stem,
        )
    )
