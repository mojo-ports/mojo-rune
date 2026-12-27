# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/place.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Where an instance keeps device-pixel positions, kind by kind, and moving an instance.

Not ported: `hash_relative` (needs a hasher) and the perspective-layer branch of
`translate_geometry` (homography.rs).
"""
from std.math import isfinite
from rune_paint.instance import Instance, Kind, NO_CLIP

comptime OPEN_EDGE: Float32 = 1e6


@fieldwise_init
struct Points(Copyable, ImplicitlyCopyable, Equatable):
    """Which vec4 fields hold device-pixel `[x, y]` point pairs besides `rect.xy` and `clip`."""
    var radii_xy: Bool
    var radii_zw: Bool
    var border_xy: Bool
    var border_zw: Bool
    var uv_xy: Bool

    @staticmethod
    def none() -> Points:
        return Points(False, False, False, False, False)

    def x_words_mask(self) -> UInt32:
        var mask = UInt32(0)
        if self.radii_xy:
            mask |= 1 << 4
        if self.radii_zw:
            mask |= 1 << 6
        if self.border_xy:
            mask |= 1 << 12
        if self.border_zw:
            mask |= 1 << 14
        if self.uv_xy:
            mask |= 1 << 20
        return mask

    def y_words_mask(self) -> UInt32:
        var mask = UInt32(0)
        if self.radii_xy:
            mask |= 1 << 5
        if self.radii_zw:
            mask |= 1 << 7
        if self.border_xy:
            mask |= 1 << 13
        if self.border_zw:
            mask |= 1 << 15
        if self.uv_xy:
            mask |= 1 << 21
        return mask

    def xy_words_mask(self) -> UInt32:
        return self.x_words_mask() | self.y_words_mask()


def points(i: Instance) -> Points:
    var kind = i.kind()
    if not kind:
        return Points.none()
    match kind.value():
        case Kind.Segment:
            return Points(True, True, False, False, False)
        case Kind.Triangle:
            return Points(True, True, False, False, True)
        case Kind.Glyph:
            return Points(i.radii[3] > 0.0, False, False, False, False)
        case Kind.Image:
            return Points(False, False, i.params[3] > 1.5, False, False)
        case Kind.Layer:
            return Points(
                i.params[3] != 1.0 and i.radii[3] > 0.0,
                False,
                False,
                (not i.is_affine_layer()) and (not i.is_perspective_layer()) and i.border[1] != 0.0,
                False,
            )
        case Kind.Rect | Kind.Shadow | Kind.Inset | Kind.Gradient | Kind.Dashed | Kind.Radial | Kind.LayerEnd | Kind.Effect | Kind.BackdropBlur:
            return Points.none()


@always_inline
def _nudge(mut v: Float32, d: Float32):
    if d != 0.0:
        v += d


def translate_geometry(mut i: Instance, dx: Float32, dy: Float32):
    """Moves every point the instance places by `(dx, dy)`, but not its clip."""
    var p = points(i)
    _nudge(i.rect[0], dx)
    _nudge(i.rect[1], dy)
    if p.radii_xy:
        _nudge(i.radii[0], dx)
        _nudge(i.radii[1], dy)
    if p.radii_zw:
        _nudge(i.radii[2], dx)
        _nudge(i.radii[3], dy)
    if p.border_xy:
        _nudge(i.border[0], dx)
        _nudge(i.border[1], dy)
    if p.border_zw:
        _nudge(i.border[2], dx)
        _nudge(i.border[3], dy)
    if p.uv_xy:
        _nudge(i.uv[0], dx)
        _nudge(i.uv[1], dy)
    var kind = i.kind()
    if Bool(kind) and kind.value() == Kind.Layer and (dx != 0.0 or dy != 0.0):
        if i.is_affine_layer():
            var a = Float64(i.border[0])
            var b = Float64(i.border[1])
            var c = Float64(i.border[2])
            var d = Float64(i.border[3])
            var ddx = Float64(dx)
            var ddy = Float64(dy)
            _nudge_affine(i.uv[0], ddx - (a * ddx + b * ddy))
            _nudge_affine(i.uv[1], ddy - (c * ddx + d * ddy))


def _affine_delta_step(v: Float32, delta: Float64) -> Float64:
    var rounded = Float32(delta)
    if isfinite(rounded) and isfinite(v + rounded) and isfinite(Float32(Float64(v) + delta)):
        return Float64(rounded)
    return delta


def _nudge_affine(mut v: Float32, delta: Float64):
    var step = _affine_delta_step(v, delta)
    if step != 0.0:
        v = Float32(Float64(v) + step)


def translate(mut i: Instance, dx: Float32, dy: Float32):
    """Moves every point and the clip's closed edges (an open `NO_CLIP` edge stays put)."""
    translate_geometry(i, dx, dy)
    for k in range(4):
        if abs(i.clip[k]) < OPEN_EDGE:
            _nudge(i.clip[k], dx if (k & 1) == 0 else dy)
