# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/el.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Facade for the el core subset (step 129.68, part A11). The Rust file is the glob re-export `pub use rune_el::el::*;`.
# Mojo 1.3 has no `pub use`, so the names of rune_el.el_el that are ported so far are imported here explicitly:
# El, el, row, col, text, spacer. The rest of rune-el (Tx, handlers, Drag, Phase, Direction, DragAutoScroll,
# SwipeEdge, PointerEvent, PointerKind, StateAccess, input, memo, flight, look_up) waits for the step 86.x work.
"""Element builders re-exported for `rune.el`. Importing this module starts nothing."""

from rune_el.el_el import El, el, row, col, text, spacer
