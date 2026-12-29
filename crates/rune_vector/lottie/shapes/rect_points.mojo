# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/gradient.rs
# (`rounded_rect_points`). Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Rounded-rectangle outline points for the Lottie rect path.

Kept as an alias. rune_shape now calls the C library `sinf`/`cosf`/`hypotf` (through
`rune_shape.libm_ffi`), the same functions Rust `f32::sin_cos` and `f32::hypot` call, so this
function no longer carries its own copy of the algorithm. The vertex order and the stop rules are
unchanged.
"""
from rune_shape.shape_gradient import F4, F2, rounded_rect_points


def rounded_rect_points_libm(rect: F4, radii: F4) -> List[F2]:
    return rounded_rect_points(rect, radii)
