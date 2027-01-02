# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas/place.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Single-glyph placement with per-run hoisting (RunPlacePlan), bit-exact with `place`.

Pens are device pixels. `place` returns the whole-pixel pen and the x and y phases: x in
sixtieths of a pixel (CoreGraphics steps, or Skia's quarters when `skia`), y in quarters.
"""
from std.math import floor, ceil
from rune_text_fonts.fonts_blob import FontBlob
from rune_text_raster.outline.mod import V2


@fieldwise_init
struct FaceFont(Copyable):
    """Face bytes and collection index needed by outline and atlas rasterization."""
    var data: FontBlob
    var index: UInt32


@fieldwise_init
struct Face(Copyable):
    """One glyph run's face, as the rasterizer needs it."""
    var font: FaceFont
    var size: Float32
    var coords_key: UInt64
    var skew: UInt8
    var bold: Bool
    var baseline: Float32

comptime PHASES: Float32 = 60.0
comptime GLIDE_PHASES: Float32 = 4.0
comptime MAX_SUBPX: UInt8 = 63
comptime MAX_SUBPY: UInt8 = 3


@fieldwise_init
struct Placement(Copyable, ImplicitlyCopyable):
    """Whole-pixel pen (`fx`, `fy`) and phases (`subpx` in sixtieths, `subpy` in quarters)."""
    var fx: Float32
    var fy: Float32
    var subpx: UInt8
    var subpy: UInt8


def _round(x: Float32) -> Float32:
    """Rust `f32::round`: half away from zero."""
    var trunc = floor(x) if x >= 0 else ceil(x)
    if abs(x - trunc) < 0.5:
        return trunc
    return trunc + 1 if x >= 0 else trunc - 1


def _sat_u8(x: Float32) -> UInt8:
    """Rust `f32 as u8`: truncates toward zero, saturates, NaN is 0."""
    if not (x > 0):
        return 0
    if x >= 255:
        return 255
    return UInt8(Int(x))


def quantisation_steps(ppem: Float32) -> Float32:
    """Steps a pixel for CoreGraphics' subpixel quantisation: 5 for NaN or non-positive ppem."""
    if ppem > 0:
        return min(Float32(5), 1 + floor(Float32(100) / Float32(3) / ppem))
    return 5


def _glyph_x_coretext(x: Float32, ppem: Float32) -> Tuple[Float32, UInt8]:
    """coretext_match::glyph_x: the device pixel and sixtieths of the quantised pen."""
    var steps = quantisation_steps(ppem)
    var qx = floor(_round(x * 256) / 256 * steps) / steps
    var fx = floor(qx)
    var phase = _round((qx - fx) * steps)
    if phase >= steps:
        return (fx + 1, UInt8(0))
    return (fx, _sat_u8(phase * (PHASES / steps)))


def _glyph_x_skia(x: Float32) -> Tuple[Float32, UInt8]:
    """windows::glyph_x: quarter pixels with 15/60 steps."""
    var q = floor((_round(x * 256) / 256 + Float32(0.125)) * 4)
    var fx = floor(q / 4)
    return (fx, _sat_u8((q - fx * 4) * 15))


def _place_y(y: Float32, glide_y: Float32) -> Tuple[Float32, UInt8]:
    var v = (_round(y) * GLIDE_PHASES + glide_y) + 0.0
    var fy = floor(v / GLIDE_PHASES)
    var subpy = min(_sat_u8(v - fy * GLIDE_PHASES), MAX_SUBPY)
    return (fy, subpy)


def place(at: V2, ppem: Float32, glide: V2, skia: Bool) -> Placement:
    """Where a glyph with its resting pen at `at` draws at `ppem`, gliding by `glide`."""
    var rx_sub = _glyph_x_skia(at[0]) if skia else _glyph_x_coretext(at[0], ppem)
    var glide_x = _round(glide[0] * GLIDE_PHASES) * (PHASES / GLIDE_PHASES)
    var gx = rx_sub[0] * PHASES + Float32(rx_sub[1]) + glide_x
    var fx = floor(gx / PHASES)
    var subpx = min(_sat_u8(gx - fx * PHASES), MAX_SUBPX)
    var y = _place_y(at[1], _round(glide[1] * GLIDE_PHASES))
    return Placement(fx, y[0], subpx, y[1])


@fieldwise_init
struct RunPlacePlan(Copyable, ImplicitlyCopyable):
    """Per-run invariants for `place`, bit-exact with it."""
    var baseline: Float32
    var steps: Float32
    var phase_scale: Float32
    var glide_x: Float32
    var glide_y: Float32
    var fy0: Float32
    var subpy0: UInt8
    var skia: Bool

    @staticmethod
    def new(baseline: Float32, ppem: Float32, glide: V2, skia: Bool) -> RunPlacePlan:
        var steps = Float32(0)
        var phase_scale = Float32(0)
        if not skia:
            steps = quantisation_steps(ppem)
            phase_scale = PHASES / steps
        var glide_x = _round(glide[0] * GLIDE_PHASES) * (PHASES / GLIDE_PHASES)
        var glide_y = _round(glide[1] * GLIDE_PHASES)
        var base = _place_y(baseline, glide_y)
        return RunPlacePlan(baseline, steps, phase_scale, glide_x, glide_y, base[0], base[1], skia)

    def place(self, at: V2) -> Placement:
        """Places a glyph at pen `at`, reusing the baseline terms when `at[1] == baseline`."""
        var y = _place_y(at[1], self.glide_y)
        if at[1] == self.baseline:
            y = (self.fy0, self.subpy0)
        return self._place_with_y(at[0], y[0], y[1])

    def place_baseline(self, x: Float32) -> Placement:
        """Places a glyph sitting on this plan's baseline (`y == 0.0`)."""
        return self._place_with_y(x, self.fy0, self.subpy0)

    def _place_with_y(self, x: Float32, fy: Float32, subpy: UInt8) -> Placement:
        var rx_sub: Tuple[Float32, UInt8]
        if self.skia:
            rx_sub = _glyph_x_skia(x)
        else:
            var qx = floor(_round(x * 256) / 256 * self.steps) / self.steps
            var fx = floor(qx)
            var phase = _round((qx - fx) * self.steps)
            if phase >= self.steps:
                rx_sub = (fx + 1, UInt8(0))
            else:
                rx_sub = (fx, _sat_u8(phase * self.phase_scale))
        var gx = rx_sub[0] * PHASES + Float32(rx_sub[1]) + self.glide_x
        var fxw = floor(gx / PHASES)
        var subpx = min(_sat_u8(gx - fxw * PHASES), MAX_SUBPX)
        return Placement(fxw, fy, subpx, subpy)
