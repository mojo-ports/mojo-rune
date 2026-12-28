# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src/style.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Diagram colours, typography, sizing, item cap, and analytic-fill configuration.

Deviations: Rust `[f32; 2]` is `SIMD[DType.float32, 2]`; the Rust `Hash` impls are dropped (no
hashing in the Mojo port; caches compare with `__eq__`); builder methods take and return the
value (`var self` -> `Self`) instead of `mut self`; the `cfg_attr(wasm32, allow(dead_code))` is
dropped. `rune::{Color, TextStyle}` come from `rune_core`, `rune::shape::PathBudget` from
`rune_shape`.
"""
from std.math import isfinite
from rune_core.color import Color
from rune_core.tok import TextStyle
from rune_shape.shape_diagram import PathBudget

comptime F2 = SIMD[DType.float32, 2]

comptime MAX_ITEMS: Int = 400
comptime MAX_ITEMS_CEILING: Int = 1500
comptime MAX_DEPTH: Int = 8

comptime FLOWCHART_RECT_MIN_SIZE = F2(60.0, 36.0)
comptime FLOWCHART_RECT_PADDING = F2(14.0, 8.0)
comptime FLOWCHART_RECT_RADIUS: Float32 = 3.0
comptime FLOWCHART_NODE_SPACING: Float32 = 36.0
comptime FLOWCHART_RANK_SPACING: Float32 = 44.0

comptime MAX_FLOWCHART_RECT_MIN_SIZE: Float32 = 4096.0
comptime MAX_FLOWCHART_RECT_PADDING: Float32 = 1024.0
comptime MAX_FLOWCHART_RECT_RADIUS: Float32 = 2048.0
comptime MAX_FLOWCHART_SPACING: Float32 = 2048.0


def sanitize_flowchart_metric(value: Float32, max: Float32) -> Float32:
    if isfinite(value) and value > 0.0:
        return min(value, max)
    return 0.0


struct FlowchartGeometry(Copyable, ImplicitlyCopyable, Equatable):
    var rect_min_size: F2
    var rect_padding: F2
    var rect_radius: Float32
    var node_spacing: Float32
    var rank_spacing: Float32

    def __init__(out self):
        self.rect_min_size = FLOWCHART_RECT_MIN_SIZE
        self.rect_padding = FLOWCHART_RECT_PADDING
        self.rect_radius = FLOWCHART_RECT_RADIUS
        self.node_spacing = FLOWCHART_NODE_SPACING
        self.rank_spacing = FLOWCHART_RANK_SPACING

    def __eq__(self, o: FlowchartGeometry) -> Bool:
        return (
            self.rect_min_size == o.rect_min_size
            and self.rect_padding == o.rect_padding
            and self.rect_radius == o.rect_radius
            and self.node_spacing == o.node_spacing
            and self.rank_spacing == o.rank_spacing
        )

    def __ne__(self, o: FlowchartGeometry) -> Bool:
        return not (self == o)

    def with_rect_min_size(var self, size: F2) -> FlowchartGeometry:
        self.rect_min_size = F2(
            sanitize_flowchart_metric(size[0], MAX_FLOWCHART_RECT_MIN_SIZE),
            sanitize_flowchart_metric(size[1], MAX_FLOWCHART_RECT_MIN_SIZE),
        )
        return self^

    def with_rect_padding(var self, padding: F2) -> FlowchartGeometry:
        self.rect_padding = F2(
            sanitize_flowchart_metric(padding[0], MAX_FLOWCHART_RECT_PADDING),
            sanitize_flowchart_metric(padding[1], MAX_FLOWCHART_RECT_PADDING),
        )
        return self^

    def with_rect_radius(var self, radius: Float32) -> FlowchartGeometry:
        self.rect_radius = sanitize_flowchart_metric(radius, MAX_FLOWCHART_RECT_RADIUS)
        return self^

    def with_node_spacing(var self, spacing: Float32) -> FlowchartGeometry:
        self.node_spacing = sanitize_flowchart_metric(spacing, MAX_FLOWCHART_SPACING)
        return self^

    def with_rank_spacing(var self, spacing: Float32) -> FlowchartGeometry:
        self.rank_spacing = sanitize_flowchart_metric(spacing, MAX_FLOWCHART_SPACING)
        return self^


struct DiagramStyle(Copyable):
    var text: Color
    var muted: Color
    var surface: Color
    var surface_border: Color
    var node_fill: Color
    var node_border: Color
    var line: Color
    var cluster_fill: Color
    var note_fill: Color
    var note_border: Color
    var font: TextStyle
    var max_width: Float32
    var min_scale: Float32
    var max_items: Int
    var analytic_fills: Bool
    var path_budget: PathBudget
    var flowchart: FlowchartGeometry

    def __init__(
        out self,
        text: Color,
        muted: Color,
        surface: Color,
        surface_border: Color,
        node_fill: Color,
        node_border: Color,
        line: Color,
        cluster_fill: Color,
        note_fill: Color,
        note_border: Color,
        var font: TextStyle,
        max_width: Float32,
    ):
        self.text = text
        self.muted = muted
        self.surface = surface
        self.surface_border = surface_border
        self.node_fill = node_fill
        self.node_border = node_border
        self.line = line
        self.cluster_fill = cluster_fill
        self.note_fill = note_fill
        self.note_border = note_border
        self.font = font^
        self.max_width = max_width
        self.min_scale = 0.75
        self.max_items = MAX_ITEMS
        self.analytic_fills = False
        self.path_budget = PathBudget.default()
        self.flowchart = FlowchartGeometry()

    def __eq__(self, o: DiagramStyle) -> Bool:
        return (
            self.text == o.text
            and self.muted == o.muted
            and self.surface == o.surface
            and self.surface_border == o.surface_border
            and self.node_fill == o.node_fill
            and self.node_border == o.node_border
            and self.line == o.line
            and self.cluster_fill == o.cluster_fill
            and self.note_fill == o.note_fill
            and self.note_border == o.note_border
            and self.font == o.font
            and self.max_width == o.max_width
            and self.min_scale == o.min_scale
            and self.max_items == o.max_items
            and self.analytic_fills == o.analytic_fills
            and self.path_budget == o.path_budget
            and self.flowchart == o.flowchart
        )

    def __ne__(self, o: DiagramStyle) -> Bool:
        return not (self == o)

    def with_min_scale(var self, k: Float32) -> DiagramStyle:
        if isfinite(k):
            self.min_scale = min(max(k, 0.0), 1.0)
        else:
            self.min_scale = 0.75
        return self^

    def with_max_items(var self, limit: Int) -> DiagramStyle:
        self.max_items = min(max(limit, 1), MAX_ITEMS_CEILING)
        return self^

    def with_analytic_fills(var self, enabled: Bool) -> DiagramStyle:
        self.analytic_fills = enabled
        return self^

    def with_path_budget(var self, budget: PathBudget) -> DiagramStyle:
        self.path_budget = budget
        return self^

    def with_flowchart_geometry(var self, geometry: FlowchartGeometry) -> DiagramStyle:
        self.flowchart = geometry
        return self^
