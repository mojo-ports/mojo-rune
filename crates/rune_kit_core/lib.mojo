# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-kit-core/src/lib.rs (part 141.1).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""rune-kit-core crate root, partial (141.1): the pure items and the `fx` module.

Ported: `State` and `ControlSize` (enums as UInt8 constants), `press_over`, and the `fx` module
(`fx.mojo`, identity and function-pointer subset).

Deferred (one-line markers, each needs a later part):
- `over`: needs `rune::theme::blends_srgb` and the srgb encode/decode pair (rune-theme, not ported).
- `pub use` re-exports of 137 (markdown), 139 (shell): no module ported yet.
- `pub use` re-exports of 138 (ansi_log, code_editor, diff, syntax): only ansi_log/filter and
  syntax/paths exist; the module roots (138.8, 138.9, 138.10 and later) are open.
- `pub use` re-exports of 140 (sortable, timeline, math, media_viewer, chart, image_zoom): only
  math/wire exists (140.5); math/mod (140.8) and the rest are open.
- Kit-dependent items (`Kit`, `Button`, `overlays`, `controls`, `containers`, `tree`, `tokens`):
  parts 134 to 135, 141.4 and later.
- `budget` (private module): see budget.mojo.
- `#[cfg(feature)]` gates: not ported; every module is compiled.
- `GUTTER_PAD_X`, `gutter_width_for_digits`, `metrics_key`, `settled_metrics_key`,
  `shadows`, `shadows_with_extra`: need the text system (rune-text) and Kit.
"""

from std.math import clamp
from rune_core.color import Color


struct State:
    """A forced visual state (Storybook's `data-state`). `Rest` lets the runtime drive hover/press."""

    comptime REST: UInt8 = 0
    comptime HOVER: UInt8 = 1
    comptime PRESSED: UInt8 = 2
    comptime FOCUS: UInt8 = 3
    comptime DISABLED: UInt8 = 4


struct ControlSize:
    """A control's size, named as AppKit's `NSControl.ControlSize` (Regular is the default)."""

    comptime MINI: UInt8 = 0
    comptime SMALL: UInt8 = 1
    comptime REGULAR: UInt8 = 2
    comptime LARGE: UInt8 = 3
    comptime EXTRA_LARGE: UInt8 = 4


def press_over(hover: Color, pressed: Color) -> Color:
    """The press overlay that, composited over the hover overlay, gives `pressed` over the fill."""
    if hover.a >= 0.999:
        return pressed
    var a = clamp((pressed.a - hover.a) / (1.0 - hover.a), Float32(0.0), Float32(1.0))
    # Same hue overlays (black or white ramps) composite exactly; mixed hues come out close.
    return pressed.alpha(a)
