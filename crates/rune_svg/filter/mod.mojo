# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/filter/mod.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Filter graph execution (partial port, step 69.3).

Ported here: the constants and scalar helpers that need nothing from later parts (primitive cap,
unit-scale sanitising, blur and offset scaling, live-byte release).

Not ported yet: `FilterExecState`, `FilterLiveness`, `FilterStep` and the `Rc<Pixmap>` sharing
logic. They read `FilterPlan`, `FilterPrim`, `FilterPrimKind`, `FilterInput`, `ColorInterp`,
`CompositeOp` and `DrawCmd` from the compile IR, which is not ported, and they call the
`filter/ops.rs` functions (`fe_color_matrix`, `fe_blend`, `fe_composite`, `srgb_to_linear_*`,
`linear_to_srgb_in_place`, `source_alpha`), which belong to part 69.4. The `Rc` sharing needs a
Mojo design decision (explicit refcount on the plane vs. move semantics) before it can be written."""

from std.math import isfinite

from rune_svg.limits import CompileBudget

comptime MAX_FILTER_PRIMITIVES: Int = 256
comptime _F32_MAX: Float64 = 3.4028234663852886e38
comptime _F32_MIN: Float64 = -3.4028234663852886e38


def sub_live_bytes(mut extra: UInt64, bytes: UInt64, mut budget: CompileBudget):
    """Subtracts `bytes` from the filter's extra live total (saturating) and releases them."""
    if bytes >= extra:
        extra = 0
    else:
        extra -= bytes
    budget.release_bytes(bytes)


def sanitize_unit_scale(v: Float64) -> Float32:
    """User-unit scale: finite positive values are clamped to f32::MAX, everything else becomes 0."""
    if isfinite(v) and v > 0.0:
        return Float32(min(v, _F32_MAX))
    return Float32(0.0)


def scale_blur(std_dev: Float32, unit_scale: Float32) -> Float32:
    """stdDeviation in user units times the unit scale, negative deviations clamped to zero."""
    var v = Float64(max(std_dev, Float32(0.0))) * Float64(unit_scale)
    return Float32(min(v, _F32_MAX))


def scale_offset(delta: Float32, unit_scale: Float32) -> Float32:
    """Offset in user units times the unit scale, clamped to the f32 range."""
    var v = Float64(delta) * Float64(unit_scale)
    return Float32(max(_F32_MIN, min(v, _F32_MAX)))
