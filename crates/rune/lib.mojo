# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# PARTIAL PORT (crate-root re-exports, step 129.67). Mojo 1.3 has no `pub use`; a name imported here is
# visible to `from rune.lib import X`, which is how the `pub use` lines are expressed.
#
# Ported re-exports (leaf crates only): rune_core color (Color, parse_hex as hex, oklch family);
# rune_core machine (Effects); rune_shape (Shape, Path, LineCap, LineJoin, StrokeStyle); rune_vector
# (Affine2, Transform2D); rune_motion (Anim, Effect, FlingRule, Spring, SpringPair, Transition, Vec2,
# VelocityTracker, fling_commits, rubber_band, rubber_band_clamp, rubber_band_with); rune_el core subset
# (El, el, row, col, text, spacer, Tx, TxHandler, BoolHandler, DragHandler, StepHandler, ValueHandler,
# KeyHandler, Drag, Phase, Direction, DragAutoScroll, SwipeEdge, PointerEvent, PointerKind, StateAccess,
# StateRef; step 129.68 part A11).
#
# Deferred: module re-exports (`pub use rune_core::{color, machine, ...}`, `pub use rune_shape as shape`,
# `pub use rune_vector as vector`) need Mojo module aliasing; the remaining rune_core, rune_shape and
# rune_motion names wait for their upstream modules; the other rune-el names belong to step 129.2.
"""Crate root: re-exports only. Importing this module starts nothing."""

from rune_core.color import (
    Color,
    oklch,
    oklcha,
    oklch_mapped,
    oklcha_mapped,
    oklch_wide,
    oklcha_wide,
    parse_hex as hex,
)
from rune_core.machine import Effects
from rune_shape.shape import Shape
from rune_shape.path import Path
from rune_shape.stroke_core import LineCap, LineJoin, StrokeStyle
from rune_vector.transform import Affine2, Transform2D
from rune_motion.curve import Anim
from rune_motion.spring import Spring, SpringPair
from rune_motion.transition import Effect, Transition
from rune_motion.value import Vec2
from rune_motion.gesture import (
    FlingRule,
    VelocityTracker,
    fling_commits,
    rubber_band,
    rubber_band_clamp,
    rubber_band_with,
)
from rune_el.el_el import El, el, row, col, text, spacer, icon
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
