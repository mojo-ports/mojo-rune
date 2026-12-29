# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/runtime/elements/inspect.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Layout/memo inspection types (FlexInfo, FlexDirection, FlexWrap, FlexAlign, FlexJustify) and per-frame
rebuild/damage snapshots (FrameDamage, PresentedDamage).

Rust `Option<T>` is `Optional[T]`. Rust `Vec<T>` is `List[T]`. Rust `[f32; 4]` is `SIMD[DType.float32, 4]`
(damage rects use `DamageRect`). Rust `&'static str` reasons are `String`. Mojo 1.3 enums carry no payload, so
`PresentedDamage` and `LastDamage` keep a kind enum next to their payload fields.

Layout rule: the Rust `[i32; 4]` and `[u32; 4]` damage bounds become `SIMD[DType.int32, 4]` and
`SIMD[DType.uint32, 4]`, value-equal to the Rust arrays.
"""
from std.math import isfinite

from rune_layout.types import (
    AlignContentKeyword,
    AlignItemsKeyword,
    FlexDirection as TaffyFlexDirection,
    FlexWrap as TaffyFlexWrap,
)


comptime DamageRect = SIMD[DType.float32, 4]


enum FlexDirection(Copyable, ImplicitlyCopyable):
    """Main-axis direction of a flex element (`FlexInfo.direction`). Default is Row."""

    case Row
    case Column
    case RowReverse
    case ColumnReverse


def flex_direction_from(d: TaffyFlexDirection) -> FlexDirection:
    match d:
        case TaffyFlexDirection.Row:
            return FlexDirection.Row
        case TaffyFlexDirection.Column:
            return FlexDirection.Column
        case TaffyFlexDirection.RowReverse:
            return FlexDirection.RowReverse
        case TaffyFlexDirection.ColumnReverse:
            return FlexDirection.ColumnReverse


enum FlexWrap(Copyable, ImplicitlyCopyable):
    """Line-wrapping mode of a flex container (`FlexInfo.wrap`). Default is NoWrap."""

    case NoWrap
    case Wrap
    case WrapReverse


def flex_wrap_from(w: TaffyFlexWrap) -> FlexWrap:
    match w:
        case TaffyFlexWrap.NoWrap:
            return FlexWrap.NoWrap
        case TaffyFlexWrap.Wrap:
            return FlexWrap.Wrap
        case TaffyFlexWrap.WrapReverse:
            return FlexWrap.WrapReverse


enum FlexAlign(Copyable, ImplicitlyCopyable):
    """Cross-axis item alignment keyword (`align-items` / `align-self`). Default is Normal."""

    case Normal
    case Start
    case End
    case FlexStart
    case FlexEnd
    case SelfStart
    case SelfEnd
    case Center
    case Baseline
    case Stretch


def flex_align_from(k: AlignItemsKeyword) -> FlexAlign:
    match k:
        case AlignItemsKeyword.Normal:
            return FlexAlign.Normal
        case AlignItemsKeyword.Start:
            return FlexAlign.Start
        case AlignItemsKeyword.End:
            return FlexAlign.End
        case AlignItemsKeyword.FlexStart:
            return FlexAlign.FlexStart
        case AlignItemsKeyword.FlexEnd:
            return FlexAlign.FlexEnd
        case AlignItemsKeyword.SelfStart:
            return FlexAlign.SelfStart
        case AlignItemsKeyword.SelfEnd:
            return FlexAlign.SelfEnd
        case AlignItemsKeyword.Center:
            return FlexAlign.Center
        case AlignItemsKeyword.Baseline:
            return FlexAlign.Baseline
        case AlignItemsKeyword.Stretch:
            return FlexAlign.Stretch


enum FlexJustify(Copyable, ImplicitlyCopyable):
    """Main-axis content distribution keyword (`justify-content`). Default is Normal."""

    case Normal
    case Start
    case End
    case FlexStart
    case FlexEnd
    case Center
    case Stretch
    case SpaceBetween
    case SpaceEvenly
    case SpaceAround


def flex_justify_from(k: AlignContentKeyword) -> FlexJustify:
    match k:
        case AlignContentKeyword.Normal:
            return FlexJustify.Normal
        case AlignContentKeyword.Start:
            return FlexJustify.Start
        case AlignContentKeyword.End:
            return FlexJustify.End
        case AlignContentKeyword.FlexStart:
            return FlexJustify.FlexStart
        case AlignContentKeyword.FlexEnd:
            return FlexJustify.FlexEnd
        case AlignContentKeyword.Center:
            return FlexJustify.Center
        case AlignContentKeyword.Stretch:
            return FlexJustify.Stretch
        case AlignContentKeyword.SpaceBetween:
            return FlexJustify.SpaceBetween
        case AlignContentKeyword.SpaceEvenly:
            return FlexJustify.SpaceEvenly
        case AlignContentKeyword.SpaceAround:
            return FlexJustify.SpaceAround


@fieldwise_init
struct FlexInfo(Copyable, ImplicitlyCopyable):
    """Authored flex layout properties of a flex element. `FlexInfo.default()` matches a plain `el()`:
    Row, NoWrap, gap [0, 0], Normal align and justify, align_self None, grow 0, shrink 0."""

    var direction: FlexDirection
    var wrap: FlexWrap
    var gap: SIMD[DType.float32, 2]  # [row_gap, column_gap]
    var align: FlexAlign
    var align_self: Optional[FlexAlign]
    var justify: FlexJustify
    var grow: Float32
    var shrink: Float32

    @staticmethod
    def default() -> FlexInfo:
        return FlexInfo(
            FlexDirection.Row,
            FlexWrap.NoWrap,
            SIMD[DType.float32, 2](0.0, 0.0),
            FlexAlign.Normal,
            Optional[FlexAlign](),
            FlexJustify.Normal,
            0.0,
            0.0,
        )


enum PresentedKind(Copyable, ImplicitlyCopyable):
    case Rects
    case Whole


@fieldwise_init
struct PresentedDamage(Copyable):
    """Region of the window the last presented frame redrew, in logical window points.

    `kind == Rects`: only `rects` were redrawn (empty when no pixels changed).
    `kind == Whole`: the whole window was redrawn for `reason` (the host damage planner's reason string).
    """

    var kind: PresentedKind
    var rects: List[DamageRect]
    var reason: String

    @staticmethod
    def from_rects(var rects: List[DamageRect]) -> PresentedDamage:
        return PresentedDamage(PresentedKind.Rects, rects^, String())

    @staticmethod
    def from_whole(reason: String) -> PresentedDamage:
        return PresentedDamage(PresentedKind.Whole, List[DamageRect](), reason)


@fieldwise_init
struct FrameDamage(Copyable):
    """Snapshot of the last commit's rebuild markers and the last presented frame's damage.

    `commit` counts applied commits (0 before the first). `rebuilt` lists element paths flattened by the
    last commit. `repainted` is the subset whose paint epoch changed. `presented` is None until a window
    host has presented a frame.
    """

    var commit: UInt64
    var rebuilt: List[String]
    var repainted: List[String]
    var presented: Optional[PresentedDamage]

    @staticmethod
    def default() -> FrameDamage:
        return FrameDamage(UInt64(0), List[String](), List[String](), Optional[PresentedDamage]())

    @staticmethod
    def from_parts(
        commit: UInt64,
        var rebuilt: List[String],
        var repainted: List[String],
        var presented: Optional[PresentedDamage],
    ) -> FrameDamage:
        return FrameDamage(commit, rebuilt^, repainted^, presented^)


enum LastDamageKind(Copyable, ImplicitlyCopyable):
    case NoDamage
    case Rects
    case Whole


struct LastDamage(Copyable):
    """Host-fed storage for the last presented frame's damage. One reusable list serves partial frames."""

    var kind: LastDamageKind
    var rects: List[DamageRect]
    var reason: String

    def __init__(out self):
        self.kind = LastDamageKind.NoDamage
        self.rects = List[DamageRect]()
        self.reason = String()

    def record_whole(mut self, reason: String):
        self.kind = LastDamageKind.Whole
        self.reason = reason
        self.rects.clear()

    def record_i32_bounds(mut self, rects: List[SIMD[DType.int32, 4]], scale: Float32):
        var inv = _inv_scale(scale)
        self.kind = LastDamageKind.Rects
        self.rects.clear()
        for r in rects:
            var x0 = r[0]
            var y0 = r[1]
            var x1 = r[2]
            var y1 = r[3]
            if x1 > x0 and y1 > y0:
                self.rects.append(
                    DamageRect(
                        Float32(x0) * inv,
                        Float32(y0) * inv,
                        Float32(x1 - x0) * inv,
                        Float32(y1 - y0) * inv,
                    )
                )

    def record_u32_bounds(mut self, rects: List[SIMD[DType.uint32, 4]], scale: Float32):
        var inv = _inv_scale(scale)
        self.kind = LastDamageKind.Rects
        self.rects.clear()
        for r in rects:
            var x0 = r[0]
            var y0 = r[1]
            var x1 = r[2]
            var y1 = r[3]
            if x1 > x0 and y1 > y0:
                self.rects.append(
                    DamageRect(
                        Float32(x0) * inv,
                        Float32(y0) * inv,
                        Float32(x1 - x0) * inv,
                        Float32(y1 - y0) * inv,
                    )
                )

    def to_public(self) -> Optional[PresentedDamage]:
        if self.kind == LastDamageKind.NoDamage:
            return Optional[PresentedDamage]()
        if self.kind == LastDamageKind.Rects:
            return Optional[PresentedDamage](PresentedDamage.from_rects(self.rects.copy()))
        return Optional[PresentedDamage](PresentedDamage.from_whole(self.reason))


def _inv_scale(scale: Float32) -> Float32:
    if isfinite(scale) and scale > 0.0:
        return 1.0 / scale
    return 1.0
