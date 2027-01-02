# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/synthetic_bold.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Synthetic bold stroke widths, outline masks, and alpha dilation.

Scratch is caller-owned so independent rasterizers do not share mutable state. Mask results are
returned by value because Mojo 1.3 does not support the Rust callback borrowing API.
"""

from std.math import floor, isfinite, tan
from rune_font.cff import CffScratch
from rune_font.glyf import GlyphScratch
from rune_font.outline import OutlineSink
from rune_font.outline_glyph import outline_glyph_scaled
from rune_font.sfnt import FontRef
from rune_svg.aaa.raster import (
    Scratch,
    embolden_style,
    fill_style,
    mask_opts,
    render_vec,
    source_commands,
)
from rune_svg.geom import (
    CMD_CLOSE,
    CMD_CURVE_TO,
    CMD_LINE_TO,
    CMD_MOVE_TO,
    CMD_QUAD_TO,
    FORMAT_ALPHA,
    ORIGIN_BOTTOM_LEFT,
    Command,
    Placement,
    Point,
)

comptime ADVANCE: Float32 = 1.0


def stroke(ppem: Float32) -> Float32:
    """Skia's standard fake-bold stroke width at the requested device size."""
    var t = (ppem - 9.0) / 27.0
    t = min(max(t, Float32(0.0)), Float32(1.0))
    return ppem * (1.0 / 24.0 + t * (1.0 / 32.0 - 1.0 / 24.0))


def dilate_1d(
    src: List[UInt8], width: Int, height: Int, horizontal: Bool, radius: Float32
) -> List[UInt8]:
    """Max-dilate along one axis, including the weighted fractional outer edge.
    """
    var out = List[UInt8](length=width * height, fill=0)
    if width <= 0 or height <= 0:
        return out^
    var length = width if horizontal else height
    var lines = height if horizontal else width
    var whole = Int(floor(radius))
    var frac = radius - Float32(whole)
    var edge = whole + 1
    for line in range(lines):
        for at in range(length):
            var value = 0
            var lo = max(0, at - whole)
            var hi = min(length - 1, at + whole)
            for sample in range(lo, hi + 1):
                var index = (
                    line * width
                    + sample if horizontal else sample * width
                    + line
                )
                value = max(value, Int(src[index]))
            if frac > 0.0:
                var left = at - edge
                if left >= 0:
                    var index = (
                        line * width
                        + left if horizontal else left * width
                        + line
                    )
                    value = max(value, Int(Float32(src[index]) * frac + 0.5))
                var right = at + edge
                if right < length:
                    var index = (
                        line * width
                        + right if horizontal else right * width
                        + line
                    )
                    value = max(value, Int(Float32(src[index]) * frac + 0.5))
            var dst = line * width + at if horizontal else at * width + line
            out[dst] = UInt8(value)
    return out^


def dilate_alpha(
    src: List[UInt8], width: Int, height: Int, radius: Float32
) -> List[UInt8]:
    """Separable square max dilation of a grayscale glyph mask."""
    if width <= 0 or height <= 0 or width > 0x7FFFFFFF // height:
        return List[UInt8]()
    var size = width * height
    if len(src) < size:
        return List[UInt8]()
    if not isfinite(radius) or radius <= 0.0:
        var copy = List[UInt8]()
        for i in range(size):
            copy.append(src[i])
        return copy^
    var horizontal = dilate_1d(src, width, height, True, radius)
    return dilate_1d(horizontal, width, height, False, radius)


struct BoldScratch(Movable):
    """Reusable, explicitly owned scratch for outline-based fake bold."""

    var glyph: GlyphScratch
    var cff: CffScratch
    var aa: Scratch
    var mask: List[UInt8]

    def __init__(out self):
        self.glyph = GlyphScratch()
        self.cff = CffScratch()
        self.aa = Scratch()
        self.mask = List[UInt8]()

    def clear(mut self):
        self.glyph.reset()
        self.aa.clear()
        self.mask.clear()


struct BoldPen(Copyable, OutlineSink):
    """Collects a glyph outline after skew and subpixel translation."""

    var lean: Float32
    var phase_x: Float32
    var shift_y: Float32
    var cmds: List[Command]

    def __init__(out self, lean: Float32, phase_x: Float32, shift_y: Float32):
        self.lean = lean
        self.phase_x = phase_x
        self.shift_y = shift_y
        self.cmds = List[Command]()

    def _point(self, x: Float32, y: Float32) -> Point:
        return Point(x + y * self.lean + self.phase_x, y - self.shift_y)

    def move_to(mut self, x: Float32, y: Float32):
        self.cmds.append(
            Command(
                CMD_MOVE_TO, self._point(x, y), Point(0.0, 0.0), Point(0.0, 0.0)
            )
        )

    def line_to(mut self, x: Float32, y: Float32):
        self.cmds.append(
            Command(
                CMD_LINE_TO, self._point(x, y), Point(0.0, 0.0), Point(0.0, 0.0)
            )
        )

    def quad_to(mut self, cx: Float32, cy: Float32, x: Float32, y: Float32):
        self.cmds.append(
            Command(
                CMD_QUAD_TO,
                self._point(cx, cy),
                self._point(x, y),
                Point(0.0, 0.0),
            )
        )

    def curve_to(
        mut self,
        c1x: Float32,
        c1y: Float32,
        c2x: Float32,
        c2y: Float32,
        x: Float32,
        y: Float32,
    ):
        self.cmds.append(
            Command(
                CMD_CURVE_TO,
                self._point(c1x, c1y),
                self._point(c2x, c2y),
                self._point(x, y),
            )
        )

    def close(mut self):
        self.cmds.append(
            Command(
                CMD_CLOSE, Point(0.0, 0.0), Point(0.0, 0.0), Point(0.0, 0.0)
            )
        )


def rasterize_unhinted_mask(
    font: FontRef,
    coords: List[Int16],
    glyph: UInt16,
    ppem: Float32,
    phase_x: Float32,
    shift_y: Float32,
    lean: Float32,
    embolden: Bool,
    mut scratch: BoldScratch,
) raises -> Optional[Tuple[List[UInt8], Placement]]:
    """Rasterizes an unhinted glyph, optionally with Skia-compatible synthetic bold.
    """
    if not isfinite(ppem) or ppem <= 0.0:
        return None
    var upem = font.head().units_per_em
    if upem == 0:
        return None
    var pen = BoldPen(lean, phase_x, shift_y)
    _ = outline_glyph_scaled(
        font,
        glyph,
        coords.copy(),
        ppem / Float32(upem),
        scratch.glyph,
        scratch.cff,
        pen,
    )
    if len(pen.cmds) == 0:
        return None
    var style = embolden_style(stroke(ppem)) if embolden else fill_style(0)
    var opts = mask_opts(style)
    opts.format = FORMAT_ALPHA
    opts.origin = ORIGIN_BOTTOM_LEFT
    var placement = render_vec(
        source_commands(pen.cmds), opts, scratch.aa, scratch.mask
    )
    var result = scratch.mask.copy()
    return Optional[Tuple[List[UInt8], Placement]]((result^, placement))


def rasterize_mask(
    font: FontRef,
    coords: List[Int16],
    glyph: UInt16,
    ppem: Float32,
    phase_x: Float32,
    shift_y: Float32,
    skew: UInt8,
    mut scratch: BoldScratch,
) raises -> Optional[Tuple[List[UInt8], Placement]]:
    """Rasterizes a glyph using the upstream synthetic-bold skew convention."""
    var lean = 0.0 if skew == 0 else tan(
        Float32(skew) * (3.14159265358979323846 / 180.0)
    )
    return rasterize_unhinted_mask(
        font, coords, glyph, ppem, phase_x, shift_y, lean, True, scratch
    )
