# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/mips.rs (ResizeTarget, resized_dimensions)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`ResizeTarget` (the requested decode box and its fit mode) and `resized_dimensions`.

Only the constructors and helpers the step-71 scaled decoders call are ported. Deviation: Rust
`u32` fields are `Int`; the `as u32` casts after `clamp` are exact for the ranges used here.
"""

from rune_image.mips.dims import round64
from rune_image.place import SurfaceFit


@fieldwise_init
struct ResizeTarget(Copyable, ImplicitlyCopyable):
    var width: Int
    var height: Int
    var fit: SurfaceFit
    var preserve_intrinsic: Bool


def resize_max_square(max_px: Int) -> ResizeTarget:
    return ResizeTarget(max_px, max_px, SurfaceFit.Fit, False)


def resize_contain(width: Int, height: Int) -> ResizeTarget:
    return ResizeTarget(width, height, SurfaceFit.Fit, False)


def resize_exact(width: Int, height: Int, fit: SurfaceFit) -> ResizeTarget:
    return ResizeTarget(width, height, fit, True)


def resize_for_sensor_orientation(t: ResizeTarget, swaps_axes: Bool) -> ResizeTarget:
    if swaps_axes:
        return ResizeTarget(t.height, t.width, t.fit, t.preserve_intrinsic)
    return t


def resize_dimensions(t: ResizeTarget, w: Int, h: Int) -> Tuple[Int, Int]:
    return resized_dimensions(w, h, t.width, t.height, t.fit)


def resize_max_px(t: ResizeTarget) -> Int:
    if t.width >= t.height:
        return t.width
    return t.height


def _clamp_u32(v: Float64, lo: Float64, hi: Float64) -> Int:
    var c = v
    if c < lo:
        c = lo
    if c > hi:
        c = hi
    return Int(c)


def resized_dimensions(w: Int, h: Int, target_w: Int, target_h: Int, fit: SurfaceFit) -> Tuple[Int, Int]:
    if w == 0 or h == 0 or target_w == 0 or target_h == 0:
        return (w, h)
    var wf = Float64(w)
    var hf = Float64(h)
    var twf = Float64(target_w)
    var thf = Float64(target_h)
    if fit == SurfaceFit.Fit:
        if w <= target_w and h <= target_h:
            return (w, h)
        if target_w * h <= target_h * w:
            var nh = _clamp_u32(round64(hf * twf / wf), 1.0, thf)
            return (target_w, nh)
        var nw = _clamp_u32(round64(wf * thf / hf), 1.0, twf)
        return (nw, target_h)
    if fit == SurfaceFit.Fill:
        if w <= target_w or h <= target_h:
            return (w, h)
        if target_w * h >= target_h * w:
            var nh = _clamp_u32(round64(hf * twf / wf), thf, hf)
            return (target_w, nh)
        var nw = _clamp_u32(round64(wf * thf / hf), twf, wf)
        return (nw, target_h)
    return (min(w, target_w), min(h, target_h))
