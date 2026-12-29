# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/prelude.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Drop-in prelude: the geometry, length, store, style and type names the Rust `pub use` list exports.

Mojo 1.3 has no `pub use`, so this module only imports the names that exist in the port; callers import
them from the module that defines them (`rune_layout.geom`, `rune_layout.length`, `rune_layout.types`,
`rune_layout.store`, `rune_layout.style`). Not yet ported, so not listed: NodeId, Style, Layout, LayoutEngine,
AbsoluteAxis, AbstractAxis, MaybeMath, MaybeResolve, ResolveOrZero, Lp, Lpa, ParkedSlotLayout, CoreStyle and
the per-display style traits and structs, ClearState, BoxGenerationMode, DetailedLayoutInfo, and the Taffy-named
length aliases (`auto`, `length`, `percent`, ... are functions or `Len` constructors in the port)."""
from rune_layout.geom import Opt, Size, Rect, Line, Point, AvailableSpace, ASz, OSz, Sz, Rc, BSz
from rune_layout.length import (
    Len,
    LenRect,
    LenSize,
    AutoRepeatMode,
    AutoRepeatDef,
    GridPlacement,
    GridPlacementKind,
    GridStyle,
    GridTemplateComponent,
    GridTemplateRepetition,
    GridTrack,
    RepetitionCount,
    RepetitionKind,
    TrackDef,
    TrackTag,
    TrackSizingFunction,
    build_min_share_tracks,
    evenly_sized_tracks,
    repeat,
)
from rune_layout.store import LayoutStore, ScrollCullResult, SlotId, NO_SLOT
from rune_layout.style import LayoutStyle
from rune_layout.types import (
    AlignContent,
    AlignContentKeyword,
    AlignItems,
    AlignItemsKeyword,
    AlignSelf,
    AlignmentSafety,
    AxisStaticAlign,
    AxisStaticEdge,
    AxisStaticPosition,
    BoxLayout,
    BoxSizing,
    CollapsibleMarginSet,
    Contain,
    DetailedGridInfo,
    DetailedGridItemsInfo,
    DetailedGridTracksInfo,
    Direction,
    Display,
    FlexDirection,
    FlexWrap,
    GridAutoFlow,
    JustifyContent,
    JustifyItems,
    JustifySelf,
    LayoutInput,
    LayoutOutput,
    Overflow,
    OofCandidate,
    Position,
    RequestedAxis,
    RunMode,
    SizingMode,
    TextAlign,
)
