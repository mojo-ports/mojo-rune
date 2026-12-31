# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/el.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Facade for the el core subset (step 129.68, part A11). The Rust file is the glob re-export `pub use rune_el::el::*;`.
# Mojo 1.3 has no `pub use`, so the names are imported here explicitly. Ported so far: El, el, row, col, text,
# spacer, Tx, Drag, Phase, Direction, DragAutoScroll, SwipeEdge, PointerEvent, PointerKind, StateAccess, StateRef.
# Handler aliases (step 86.16, partial): TxHandler, BoolHandler, DragHandler, StepHandler, ValueHandler,
# KeyHandler from upstream el/handlers/handles.rs, wrapping the RcDynFn types of rune_port_rt/dyn_fn.mojo.
"""Element builders re-exported for `rune.el`. Importing this module starts nothing."""

from rune_el.el_el import El, el, row, col, text, spacer
from rune_el.el.tx import Tx
from rune_el.el.handlers.handles import (
    BoolHandler,
    DragHandler,
    KeyHandler,
    StepHandler,
    TxHandler,
    ValueHandler,
)
from rune_el.handlers.pointer import PointerEvent
from rune_el.shared_types_86_50 import (
    Drag,
    DragAutoScroll,
    Phase,
    PointerKind,
    SwipeEdge,
)
from rune_el.states import StateAccess, StateRef
from rune_text_types.tt_direction import Direction
