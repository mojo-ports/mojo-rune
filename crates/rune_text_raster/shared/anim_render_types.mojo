# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/icon/anim/eval.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Paint and group scope records used while evaluating animated SVG operations."""

from rune_svg.geom import CAP_BUTT, FILL_NON_ZERO, JOIN_MITER, Transform
from rune_text_raster.shared.anim_overrides import NodeOverrides
from rune_text_raster.shared.anim_parse_types import (
    DashArray,
    PaintProps,
    MAX_DASH_VAL,
    MAX_STROKE_WIDTH,
)
from rune_text_raster.shared.anim_eval import (
    SLOT_FILL_OPACITY,
    SLOT_STROKE_DASHOFFSET,
    SLOT_STROKE_OPACITY,
    SLOT_STROKE_WIDTH,
)


struct ResolvedPaint(Movable):
    var fill: Optional[Bool]
    var stroke: Bool
    var stroke_width: Float32
    var fill_rule: Int
    var cap: Int
    var join: Int
    var miter_limit: Float32
    var fill_opacity: Float32
    var stroke_opacity: Float32
    var stroke_dasharray: DashArray
    var stroke_dashoffset: Float32

    def __init__(out self):
        self.fill = None
        self.stroke = False
        self.stroke_width = 1.0
        self.fill_rule = FILL_NON_ZERO
        self.cap = CAP_BUTT
        self.join = JOIN_MITER
        self.miter_limit = 4.0
        self.fill_opacity = 1.0
        self.stroke_opacity = 1.0
        self.stroke_dasharray = DashArray.none()
        self.stroke_dashoffset = 0.0

    def inherit(self, props: PaintProps, ov: NodeOverrides) -> ResolvedPaint:
        var stroke_width = self.stroke_width
        if props.stroke_width:
            stroke_width = props.stroke_width.value()
        stroke_width = min(max(ov.resolve(SLOT_STROKE_WIDTH, stroke_width), 0.0), MAX_STROKE_WIDTH)

        var fill_opacity = self.fill_opacity
        if props.fill_opacity:
            fill_opacity = props.fill_opacity.value()
        fill_opacity = min(max(ov.resolve(SLOT_FILL_OPACITY, fill_opacity), 0.0), 1.0)

        var stroke_opacity = self.stroke_opacity
        if props.stroke_opacity:
            stroke_opacity = props.stroke_opacity.value()
        stroke_opacity = min(max(ov.resolve(SLOT_STROKE_OPACITY, stroke_opacity), 0.0), 1.0)

        var stroke_dasharray = DashArray(copy=self.stroke_dasharray)
        if props.stroke_dasharray:
            stroke_dasharray = DashArray(copy=props.stroke_dasharray.value())
        stroke_dasharray = ov.resolve_dash(stroke_dasharray^)

        var stroke_dashoffset = self.stroke_dashoffset
        if props.stroke_dashoffset:
            stroke_dashoffset = props.stroke_dashoffset.value()
        stroke_dashoffset = min(
            max(ov.resolve(SLOT_STROKE_DASHOFFSET, stroke_dashoffset), -MAX_DASH_VAL),
            MAX_DASH_VAL,
        )

        var out = ResolvedPaint()
        out.fill = self.fill
        if props.fill:
            out.fill = props.fill
        out.stroke = self.stroke
        if props.stroke:
            out.stroke = props.stroke.value()
        out.stroke_width = stroke_width
        out.fill_rule = self.fill_rule
        if props.fill_rule:
            out.fill_rule = props.fill_rule.value()
        out.cap = self.cap
        if props.cap:
            out.cap = props.cap.value()
        out.join = self.join
        if props.join:
            out.join = props.join.value()
        out.miter_limit = self.miter_limit
        if props.miter_limit:
            out.miter_limit = props.miter_limit.value()
        out.fill_opacity = fill_opacity
        out.stroke_opacity = stroke_opacity
        out.stroke_dasharray = stroke_dasharray^
        out.stroke_dashoffset = stroke_dashoffset
        return out^


struct RenderScope(Movable):
    var ctm: Transform
    var paints: Bool
    var paint: ResolvedPaint
    var layer: Bool

    def __init__(out self, ctm: Transform, paints: Bool, var paint: ResolvedPaint, layer: Bool):
        self.ctm = ctm
        self.paints = paints
        self.paint = paint^
        self.layer = layer
