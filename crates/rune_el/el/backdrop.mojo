# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/backdrop.rs (BackdropBlur, El::backdrop_blur).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""In-window backdrop blur: `BackdropBlur` (a sigma and a colour matrix) and `backdrop_blur`, which stores them.

Ported as a free function, not an `El` method, as `highlight_texts` is: the element type is `el_el.El`.
Not ported: `system_material` (its own module, `rune_el.system_material`), the render-used marks
(`rune_core::render_used`), and the `Cx` and `App` queries that read the stored values.
Stored on `ElRare`: `backdrop_blur` (sigma in points, `0` is off) and `backdrop_color_matrix`.
"""
from std.math import isfinite

from rune_core.color_matrix import ColorMatrix
from rune_el.el_el import El


struct BackdropBlur(Copyable):
    """Gaussian sigma in points and a 5x4 colour matrix applied to the blurred backdrop.

    A sigma that is not finite or not positive is `0`, which turns the blur off and drops the colour matrix.
    """

    var sigma: Float32
    var matrix: ColorMatrix

    def __init__(out self, sigma: Float32):
        self.sigma = sigma if (isfinite(sigma) and sigma > 0.0) else Float32(0.0)
        self.matrix = ColorMatrix.IDENTITY()

    def push_matrix(mut self, m: ColorMatrix):
        """`color_matrix`: appends `m` with `ColorMatrix.then`; a non-finite matrix is ignored."""
        if m.is_finite():
            self.matrix = self.matrix.then(m.canonicalize())

    def color_matrix(var self, m: ColorMatrix) -> Self:
        self.push_matrix(m)
        return self^

    def saturate(var self, amount: Float32) -> Self:
        """`0.0` is grayscale, `1.0` the identity, `1.8` vibrant glass."""
        self.push_matrix(ColorMatrix.saturate(amount))
        return self^

    def contrast(var self, amount: Float32) -> Self:
        self.push_matrix(ColorMatrix.contrast(amount))
        return self^

    def brightness(var self, amount: Float32) -> Self:
        self.push_matrix(ColorMatrix.brightness(amount))
        return self^


def backdrop_blur[S: AnyType](var e: El[S], blur: BackdropBlur) -> El[S]:
    """Stores the blur on the root. The colour matrix is kept only with a positive sigma and when it is not the identity."""
    var keep = blur.sigma > 0.0 and blur.matrix.is_finite() and not blur.matrix.is_identity()
    e.nodes[0].cold.rare.backdrop_blur = blur.sigma
    if keep:
        e.nodes[0].cold.rare.backdrop_color_matrix = Optional[ColorMatrix](blur.matrix.canonicalize())
    else:
        e.nodes[0].cold.rare.backdrop_color_matrix = Optional[ColorMatrix]()
    return e^
