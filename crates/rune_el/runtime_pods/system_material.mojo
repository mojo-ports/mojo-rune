# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/runtime_pods/system_material.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure system-material draw PODs and fallback/clamping helpers shared between `rune-el` and
`rune`."""
from rune_core.color import Color
from rune_motion.props import NodeId
from rune_el.system_material.mod import SystemMaterial, MAX_NATIVE_MATERIALS_CAP
from rune_el.system_material.params import MaterialParams

comptime WAYLAND_BLUR_MIN_OPACITY: Float32 = 0.10
"""Minimum effective element opacity required to remain in a Wayland compositor blur region."""


@fieldwise_init
struct WaylandMaterialBlur(Copyable, ImplicitlyCopyable):
    """Per-frame physical-pixel geometry and ancestor clip for one Wayland blur element."""

    var rect: SIMD[DType.float32, 4]
    var radius: Float32
    var clip: SIMD[DType.float32, 4]
    var opacity: Float32


def clamp_max_native_materials(max: Int) -> Int:
    """Clamp a configured per-window native material cap to the internal ceiling."""
    return min(max, MAX_NATIVE_MATERIALS_CAP)


def fallback_notice(fallen: Int, total: Int, limit: Int) -> String:
    """One-time stderr notice when visible `El::system_material` elements exceed the cap."""
    var first = limit + 1
    if fallen == 1:
        return (
            "rune: native system material "
            + String(first)
            + " of "
            + String(total)
            + " exceeded limit "
            + String(limit)
            + " and fell back to its fill (raise with App::max_native_materials)"
        )
    return (
        "rune: "
        + String(fallen)
        + " of "
        + String(total)
        + " native system materials ("
        + String(first)
        + "..="
        + String(total)
        + ") exceeded limit "
        + String(limit)
        + " and fell back to their fill (raise with App::max_native_materials)"
    )


@fieldwise_init
struct MaterialDraw(Copyable, ImplicitlyCopyable):
    """One visible `El::system_material` element as built this frame, in physical pixels."""

    var id: NodeId
    var material: SystemMaterial
    var rect: SIMD[DType.float32, 4]
    var radius: Float32
    var continuous: Bool
    var opacity: Float32
    var params: MaterialParams

    def points(self, scale: Float32) -> Tuple[SIMD[DType.float64, 4], Float64]:
        """The element's frame and corner radius in window points, given the window scale."""
        var s = Float64(max(scale, Float32(0.001)))
        var rect = SIMD[DType.float64, 4](
            Float64(self.rect[0]) / s,
            Float64(self.rect[1]) / s,
            Float64(self.rect[2]) / s,
            Float64(self.rect[3]) / s,
        )
        return (rect, Float64(self.radius) / s)

    def get_params(self) -> MaterialParams:
        return self.params


def clamp_radius(radii: SIMD[DType.float32, 4], width: Float32, height: Float32) -> Float32:
    """One corner radius for a rect: the largest corner, clamped to half the shorter side."""
    var m: Float32 = 0.0
    for i in range(4):
        m = max(m, radii[i])
    return max(min(m, min(width, height) * 0.5), 0.0)


def fallback_fill(fill: Color, dark: Bool) -> Color:
    """What a material element paints in Rune's own surface when no native view backs it."""
    if fill.a > 0.0:
        return fill
    if dark:
        return Color(0.16, 0.16, 0.17, 0.94)
    return Color(0.96, 0.96, 0.97, 0.94)
