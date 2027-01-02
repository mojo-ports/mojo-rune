# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/runtime/elements.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""What tools see of one element: `ResolvedTextStyle`, `ElementInfo` and `LayoutNode`.

Deviations: `&'static str` is `String`; `Option<T>` is `Optional[T]`; `[f32; 4]` is `SIMD[DType.float32, 4]`,
`[f32; 2]` is `SIMD[DType.float32, 2]`, `[bool; 2]` is `SIMD[DType.bool, 2]`, `[usize; 2]` is `SIMD[DType.uint64, 2]`.
`(&str, &str)` namespace is `Optional[Tuple[String, String]]`; `(String, u64)` memo is `Optional[Tuple[String, UInt64]]`.
`ElementInfo::default()` and `ElementInfo::stub()` live in `rune_el.el.element_info`."""
from rune_core.color import Color

from rune_el.runtime.elements.inspect import FlexInfo


@fieldwise_init
struct ResolvedTextStyle(Copyable, ImplicitlyCopyable, Equatable):
    """Resolved typography of a text element (`ElementInfo.text_style`)."""

    var family: Optional[String]
    var size: Float32
    var weight: Float32
    var line_height: Float32
    var tracking: Float32
    var italic: Bool


@fieldwise_init
struct ElementInfo(Copyable):
    var trace_name: Optional[String]
    var trace_namespace: Optional[Tuple[String, String]]
    var loop_phase: Optional[Float64]
    var focusable: Bool
    var focused: Bool
    var focus_visible: Bool
    var inert: Bool
    var disabled: Bool
    var exiting: Bool
    var flying: Bool
    var path: String
    var key: Optional[String]
    var test_id: Optional[String]
    var role: String
    var label: Optional[String]
    var accessible_name: Optional[String]
    var text: Optional[String]
    var rect: SIMD[DType.float32, 4]
    var target: SIMD[DType.float32, 4]
    var opacity: Float32
    var layer_opacity: Float32
    var scale: Float32
    var blur: Float32
    var backdrop_blur: Float32
    var radius: Float32
    var fill: Color
    var effective_fill: Optional[Color]
    var border_color: Optional[Color]
    var text_color: Optional[Color]
    var text_style: Optional[ResolvedTextStyle]
    var inset: SIMD[DType.float32, 4]
    var margin: SIMD[DType.float32, 4]
    var layout: Optional[FlexInfo]
    var memo: Optional[Tuple[String, UInt64]]
    var text_size: Optional[SIMD[DType.float32, 2]]
    var wrap: Bool
    var truncate: Bool
    var text_cut: Bool
    var clips: Bool
    var scroll_axes: SIMD[DType.bool, 2]
    var raised: Bool
    var hover: Float32
    var press: Float32
    var moving: Bool
    var parent: Optional[UInt64]
    var visible: SIMD[DType.float32, 4]
    var revealing: Bool
    var in_growing_row: Bool
    var scrolling: Bool
    var scrolled: SIMD[DType.float32, 2]
    var virtual_extent: Bool
    var live_intent: UInt32
    var caret: Optional[SIMD[DType.float32, 4]]
    var edit_range: Optional[SIMD[DType.uint64, 2]]
    var preedit_range: Optional[SIMD[DType.uint64, 2]]
    var single_line_scroll: Float32
    var drag_out: Bool
    var help: Optional[String]
    var description: Optional[String]
    var selected: Optional[String]
    var level: Optional[UInt32]
    var expanded: Optional[Bool]
    var item_selected: Bool
    var busy: Bool
    var stuck: Float32
    var stuck_xy: SIMD[DType.float32, 2]
    var material_fallback: Bool


@fieldwise_init
struct LayoutNode(Copyable, ImplicitlyCopyable):
    """Privacy-safe wireframe snapshot of one presented element (`LayoutNode::new` is the field-wise init)."""

    var id: UInt64
    var parent_id: Optional[UInt64]
    var rect: SIMD[DType.float32, 4]
    var visible: SIMD[DType.float32, 4]
    var role: String
    var trace_name: Optional[String]
    var effective_fill: Optional[Color]
    var border_color: Optional[Color]
    var radius: Float32
    var opacity: Float32
    var clips: Bool
    var scroll_axes: SIMD[DType.bool, 2]
    var scroll_offset: SIMD[DType.float32, 2]
    var scrolled: SIMD[DType.float32, 2]
    var is_secure: Bool
    var disabled: Bool
    var focused: Bool
    var hovered: Bool
    var pressed: Bool
