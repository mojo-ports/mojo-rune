# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/anchor.rs (Side, Anchor; sanitize_margin)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared types of the rune-el import cycle, part 86.1 (partial).

Ported here: `Side` and `Anchor` (with `align`, typed `ElAlign` from `el_el`, the rune_el mirror of
`rune_image::Align`), with the methods that need nothing from later parts.
Not yet ported: the `anchored_*` builders (they are `El` methods, owned by the el builder parts); the other 16 upstream
files of this part (a11y/roles, app_drag, el/data, el/drop, el/focus, ...), which need the `Rc<dyn Fn>`
handler types and `States`/`Tx` from later parts.

`rect` is `[x, y, w, h]` in window points; `has_rect` is False for keyed anchors (upstream `rect: None`).
"""
from std.math import isfinite
from rune_el.el_el import ElAlign

comptime F4 = SIMD[DType.float32, 4]
comptime ANCHOR_DEFAULT_MARGIN: Float32 = 8.0


enum Side(Copyable, ImplicitlyCopyable, Equatable):
    """Which side of its anchor an anchored overlay sits on (`Side` in upstream anchor.rs)."""
    case Top
    case Bottom
    case Left
    case Right


@fieldwise_init
struct Anchor(Copyable, ImplicitlyCopyable):
    """Anchored overlay placement (`Anchor` in upstream anchor.rs, without `align`)."""
    var key: String
    var has_rect: Bool
    var rect: F4
    var side: Side
    var align: ElAlign
    var gap: Float32
    var margin: Float32
    var fit: Bool
    var unscaled: Bool
    var round: Bool
    var backdrop: Bool
    var flip: Bool
    var flip_align: Bool
    var shift: Bool

    def effective_margin(self) -> Float32:
        """Finite values clamp below at 0; non-finite values fall back to the default margin."""
        return sanitize_margin(self.margin)

    def explicit_target(self) -> Tuple[Bool, F4]:
        """Target `[x0, y0, x1, y1]` for an explicit-rect anchor; `(False, _)` for keyed anchors or non-finite input."""
        if not self.has_rect:
            return (False, F4(0))
        var x = self.rect[0]
        var y = self.rect[1]
        var w = self.rect[2]
        var h = self.rect[3]
        if not (isfinite(x) and isfinite(y) and isfinite(w) and isfinite(h)):
            return (False, F4(0))
        var x1 = x + max(w, Float32(0.0))
        var y1 = y + max(h, Float32(0.0))
        if not (isfinite(x1) and isfinite(y1)):
            return (False, F4(0))
        return (True, F4(x, y, x1, y1))

    def scope_key(self) -> Tuple[Bool, String]:
        """Key whose modal scope this overlay joins; `(False, "")` when the key is empty (upstream `None`)."""
        if self.key == "":
            return (False, String(""))
        return (True, self.key)


def sanitize_margin(margin: Float32) -> Float32:
    if not isfinite(margin):
        return ANCHOR_DEFAULT_MARGIN
    if margin > 0.0:
        return margin
    return 0.0
