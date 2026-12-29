"""Exact ellipse and rounded-rectangle DiagramPathSpec builders for Mermaid node fills.

Ported from upstream/src/crates/rune-mermaid/src/canvas/curves.rs (`ellipse` and `rounded_rect`).
Each builder anchors its geometry at the canonical local origin [0, 0] and returns
(origin_in_diagram, spec). The Rust `f32::min` and `f32::max` calls use `fmin32` and `fmax32`
from rune_shape, which return the non-NaN operand, as Rust does.

The other curves.rs builders (cylinder, hcylinder, delay, curved trapezoid, bow rect, polygons,
node_fill) are not part of this file yet.
"""

from std.math import isfinite
from rune_shape.shape_diagram import DiagramPathSpec
from rune_shape.shape_gradient import F2, F4
from rune_shape.stroke_core import fmin32, fmax32


def ellipse(ctr: F2, rx: Float32, ry: Float32) -> Tuple[F2, DiagramPathSpec]:
    """An axis-aligned ellipse centred at `ctr` with radii (rx, ry), anchored at [0, 0]."""
    return (ctr, DiagramPathSpec.ellipse(F2(0.0, 0.0), rx, ry))


def rounded_rect(origin: F2, w: Float32, h: Float32, r_in: Float32) -> Tuple[F2, DiagramPathSpec]:
    """An axis-aligned rounded rectangle at `origin` with size (w, h) and corner radius `r_in`.

    The radius is clamped to [0, min(w, h) / 2]. A radius below 0.5 becomes 0, and a
    non-finite radius becomes 0.
    """
    var r = r_in
    if isfinite(r):
        r = fmax32(fmin32(fmin32(r, w * 0.5), h * 0.5), 0.0)
    else:
        r = 0.0
    if r < 0.5:
        r = 0.0
    return (origin, DiagramPathSpec.rounded_rect(F4(0.0, 0.0, w, h), r))
