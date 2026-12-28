# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/blit/pattern.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Non-recursive SVG `<pattern>` tile preparation and tiled sampling with strict size and live-byte
caps."""


from rune_svg.blit.gradient import _rem_euclid64
from rune_svg.blit.pixmap import (
    Pixmap,
    Rgba,
    isfinite_f32,
    round_half_away,
    round_half_away64,
    scale_premul,
)
from rune_svg.compile_ir import PatternPlan
from rune_svg.compile_shapes import concat_tf, invert_tf, map_pt, tf_scale
from rune_svg.geom import Transform
from rune_svg.limits import CompileBudget


struct PreparedPattern(Copyable, Movable):
    """Validated pattern tile dimensions and transforms, ready to render."""

    var pw: UInt32
    var ph: UInt32
    var charged_bytes: UInt64
    var tile_root_tf: Transform
    var inv_tf: Transform
    var tile_x: Float32
    var tile_y: Float32
    var tile_w: Float32
    var tile_h: Float32
    var scale_x: Float32
    var scale_y: Float32
    var opacity_u8: Int

    def __init__(
        out self,
        pw: UInt32,
        ph: UInt32,
        charged_bytes: UInt64,
        tile_root_tf: Transform,
        inv_tf: Transform,
        tile_x: Float32,
        tile_y: Float32,
        tile_w: Float32,
        tile_h: Float32,
        scale_x: Float32,
        scale_y: Float32,
        opacity_u8: Int,
    ):
        self.pw = pw
        self.ph = ph
        self.charged_bytes = charged_bytes
        self.tile_root_tf = tile_root_tf
        self.inv_tf = inv_tf
        self.tile_x = tile_x
        self.tile_y = tile_y
        self.tile_w = tile_w
        self.tile_h = tile_h
        self.scale_x = scale_x
        self.scale_y = scale_y
        self.opacity_u8 = opacity_u8


struct PatternSampler(Copyable, Movable):
    """Pre-rendered pattern tile ready for per-pixel tiled sampling."""

    var tile: Pixmap
    var inv_tf: Transform
    var tile_x: Float32
    var tile_y: Float32
    var tile_w: Float32
    var tile_h: Float32
    var scale_x: Float32
    var scale_y: Float32
    var opacity_u8: Int

    def __init__(out self, var prep: PreparedPattern, var tile: Pixmap):
        self.tile = tile^
        self.inv_tf = prep.inv_tf
        self.tile_x = prep.tile_x
        self.tile_y = prep.tile_y
        self.tile_w = prep.tile_w
        self.tile_h = prep.tile_h
        self.scale_x = prep.scale_x
        self.scale_y = prep.scale_y
        self.opacity_u8 = prep.opacity_u8

    def sample(self, px: UInt32, py: UInt32) -> Rgba:
        """Samples the tiled pattern at device pixel (px, py), sampled at the pixel centre."""
        var uv = map_pt(self.inv_tf, Float32(px) + 0.5, Float32(py) + 0.5)
        var ux = uv[0]
        var uy = uv[1]
        if not isfinite_f32(ux) or not isfinite_f32(uy):
            return Rgba(0, 0, 0, 0)
        var rx = Float32(
            _rem_euclid64(Float64(ux) - Float64(self.tile_x), Float64(self.tile_w))
            * Float64(self.scale_x)
        )
        var ry = Float32(
            _rem_euclid64(Float64(uy) - Float64(self.tile_y), Float64(self.tile_h))
            * Float64(self.scale_y)
        )
        if not isfinite_f32(rx) or not isfinite_f32(ry):
            return Rgba(0, 0, 0, 0)
        var p = self.tile.sample_bilinear(rx, ry)
        return scale_premul(p, self.opacity_u8)


def prepare_pattern(
    pat: PatternPlan,
    device_ctm: Transform,
    opacity: Float32,
    mut budget: CompileBudget,
) raises -> Optional[PreparedPattern]:
    """Validates the tile size against `budget` and charges its live pixmap bytes before
    sub-rendering. Raises when the tile exceeds the budget's side limit."""
    var opacity_u8 = Int(round_half_away(min(max(opacity, 0.0), 1.0) * 255.0))
    if opacity_u8 == 0:
        return None
    var tx = pat.tile_rect[0]
    var ty = pat.tile_rect[1]
    var tw_u = pat.tile_rect[2]
    var th_u = pat.tile_rect[3]
    if not isfinite_f32(tw_u) or not isfinite_f32(th_u) or tw_u <= 0.0 or th_u <= 0.0:
        return None
    var pat_dev_tf = concat_tf(device_ctm, pat.pattern_tf)
    var scale = tf_scale(pat_dev_tf)
    var sx = scale[0]
    var sy = scale[1]
    var pw_f = round_half_away64(Float64(tw_u) * Float64(sx))
    var ph_f = round_half_away64(Float64(th_u) * Float64(sy))
    var max_side = Float64(budget.max_side)
    if (
        not _f64_finite(pw_f)
        or not _f64_finite(ph_f)
        or pw_f > max_side
        or ph_f > max_side
    ):
        raise Error("SVG pattern tile is too large")
    if pw_f < 1.0 or ph_f < 1.0:
        return None
    var pw = UInt32(Int(pw_f))
    var ph = UInt32(Int(ph_f))
    var inv_opt = invert_tf(pat_dev_tf)
    if not inv_opt:
        return None
    var scale_x = Float32(pw) / tw_u
    var scale_y = Float32(ph) / th_u
    if not isfinite_f32(scale_x) or not isfinite_f32(scale_y) or scale_x <= 0.0 or scale_y <= 0.0:
        return None
    var charged_bytes = budget.charge_pixmap(pw, ph)
    var tile_root_tf = Transform(scale_x, 0.0, 0.0, scale_y, 0.0, 0.0)
    return Optional(
        PreparedPattern(
            pw,
            ph,
            charged_bytes,
            tile_root_tf,
            inv_opt.value(),
            tx,
            ty,
            tw_u,
            th_u,
            scale_x,
            scale_y,
            opacity_u8,
        )
    )


def _f64_finite(v: Float64) -> Bool:
    return v == v and abs(v) < 1.7976931348623157e308
