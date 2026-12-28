# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/compile/style.rs and
# crates/rune-svg/src/compile/style/cold.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Inherited SVG presentation and CSS style state, element-local properties, and property parsing.

Rust copy-on-write (`Rc<InheritedStyle>`) is plain value semantics here; the output is the same.
"""

from rune_svg.blit_stub import BM_NORMAL, blend_mode_parse
from rune_svg.aaa_stub import RULE_EVENODD, RULE_NONZERO
from rune_svg.compile_defs import parse_opacity, rust_parse_f32
from rune_svg.compile_shapes import parse_number_list, viewport_diag
from rune_svg.css_color import PAINT_COLOR, PAINT_NONE, PaintValue, parse_color, parse_paint, parse_url_ref
from rune_svg.css_mod import ResolvedProps
from rune_svg.css_props import (
    PROP_CLIP_PATH,
    PROP_CLIP_RULE,
    PROP_COLOR,
    PROP_DISPLAY,
    PROP_DOMINANT_BASELINE,
    PROP_FILL,
    PROP_FILL_OPACITY,
    PROP_FILL_RULE,
    PROP_FILTER,
    PROP_FONT_FAMILY,
    PROP_FONT_SIZE,
    PROP_FONT_STYLE,
    PROP_FONT_WEIGHT,
    PROP_LETTER_SPACING,
    PROP_MARKER,
    PROP_MARKER_END,
    PROP_MARKER_MID,
    PROP_MARKER_START,
    PROP_MASK,
    PROP_MIX_BLEND_MODE,
    PROP_OPACITY,
    PROP_PAINT_ORDER,
    PROP_SHAPE_RENDERING,
    PROP_STROKE,
    PROP_STROKE_DASHARRAY,
    PROP_STROKE_DASHOFFSET,
    PROP_STROKE_LINECAP,
    PROP_STROKE_LINEJOIN,
    PROP_STROKE_MITERLIMIT,
    PROP_STROKE_OPACITY,
    PROP_STROKE_WIDTH,
    PROP_TEXT_ANCHOR,
    PROP_VECTOR_EFFECT,
    PROP_VISIBILITY,
    PROP_COUNT,
)
from rune_svg.geom import CAP_BUTT, CAP_ROUND, CAP_SQUARE, JOIN_BEVEL, JOIN_MITER, JOIN_ROUND
from rune_svg.svg_bytes import eq_ignore_ascii_case, split_ascii_ws, trim
from rune_svg.xml_mod import Length

# Element classes dispatched by the walker (Rust SvgTag).
comptime TAG_G: Int = 0
comptime TAG_A: Int = 1
comptime TAG_SVG: Int = 2
comptime TAG_SYMBOL: Int = 3
comptime TAG_SWITCH: Int = 4
comptime TAG_USE: Int = 5
comptime TAG_PATH: Int = 6
comptime TAG_RECT: Int = 7
comptime TAG_CIRCLE: Int = 8
comptime TAG_ELLIPSE: Int = 9
comptime TAG_LINE: Int = 10
comptime TAG_POLYLINE: Int = 11
comptime TAG_POLYGON: Int = 12
comptime TAG_IMAGE: Int = 13
comptime TAG_TEXT: Int = 14
comptime TAG_FOREIGN_OBJECT: Int = 15
comptime TAG_OTHER: Int = 16

comptime ANCHOR_START: Int = 0
comptime ANCHOR_MIDDLE: Int = 1
comptime ANCHOR_END: Int = 2

comptime DB_AUTO: Int = 0
comptime DB_MIDDLE: Int = 1
comptime DB_CENTRAL: Int = 2
comptime DB_HANGING: Int = 3
comptime DB_TEXT_BEFORE_EDGE: Int = 4
comptime DB_TEXT_AFTER_EDGE: Int = 5
comptime DB_IDEOGRAPHIC: Int = 6
comptime DB_ALPHABETIC: Int = 7
comptime DB_MATHEMATICAL: Int = 8


def svg_tag_from_name(name: String) -> Int:
    if name == "g":
        return TAG_G
    if name == "a":
        return TAG_A
    if name == "svg":
        return TAG_SVG
    if name == "symbol":
        return TAG_SYMBOL
    if name == "switch":
        return TAG_SWITCH
    if name == "use":
        return TAG_USE
    if name == "path":
        return TAG_PATH
    if name == "rect":
        return TAG_RECT
    if name == "circle":
        return TAG_CIRCLE
    if name == "ellipse":
        return TAG_ELLIPSE
    if name == "line":
        return TAG_LINE
    if name == "polyline":
        return TAG_POLYLINE
    if name == "polygon":
        return TAG_POLYGON
    if name == "image":
        return TAG_IMAGE
    if name == "text":
        return TAG_TEXT
    if name == "foreignObject":
        return TAG_FOREIGN_OBJECT
    return TAG_OTHER


def svg_tag_as_str(tag: Int) -> String:
    if tag == TAG_G:
        return "g"
    if tag == TAG_A:
        return "a"
    if tag == TAG_SVG:
        return "svg"
    if tag == TAG_SYMBOL:
        return "symbol"
    if tag == TAG_SWITCH:
        return "switch"
    if tag == TAG_USE:
        return "use"
    if tag == TAG_PATH:
        return "path"
    if tag == TAG_RECT:
        return "rect"
    if tag == TAG_CIRCLE:
        return "circle"
    if tag == TAG_ELLIPSE:
        return "ellipse"
    if tag == TAG_LINE:
        return "line"
    if tag == TAG_POLYLINE:
        return "polyline"
    if tag == TAG_POLYGON:
        return "polygon"
    if tag == TAG_IMAGE:
        return "image"
    if tag == TAG_TEXT:
        return "text"
    if tag == TAG_FOREIGN_OBJECT:
        return "foreignObject"
    return ""


struct LocalProps(Copyable, Movable):
    """Non-inherited element-local visual properties."""

    var opacity: Float32
    var blend_mode: Int
    var display_none: Bool
    var non_scaling_stroke: Bool
    var has_clip_path_id: Bool
    var clip_path_id: String
    var has_mask_id: Bool
    var mask_id: String
    var has_filter_raw: Bool
    var filter_raw: String

    def __init__(out self):
        self.opacity = 1.0
        self.blend_mode = BM_NORMAL
        self.display_none = False
        self.non_scaling_stroke = False
        self.has_clip_path_id = False
        self.clip_path_id = String("")
        self.has_mask_id = False
        self.mask_id = String("")
        self.has_filter_raw = False
        self.filter_raw = String("")

    def is_default(self) -> Bool:
        return (
            self.opacity == 1.0
            and self.blend_mode == BM_NORMAL
            and not self.display_none
            and not self.non_scaling_stroke
            and not self.has_clip_path_id
            and not self.has_mask_id
            and not self.has_filter_raw
        )

    def into_parent(self) -> Optional[LocalProps]:
        """Non-default local props for direct children (None when default)."""
        if self.is_default():
            return None
        return Optional(self.copy())


@fieldwise_init
struct InheritedStyle(Copyable, Movable):
    var color: SIMD[DType.uint8, 4]
    var color_is_root_default: Bool
    var fill: PaintValue
    var fill_opacity: Float32
    var fill_rule: Int
    var stroke: PaintValue
    var stroke_opacity: Float32
    var stroke_width: Float32
    var stroke_linecap: Int
    var stroke_linejoin: Int
    var stroke_miterlimit: Float32
    var stroke_dasharray: List[Float32]
    var stroke_dashoffset: Float32
    var clip_rule: Int
    var visible: Bool
    var paint_order_stroke_first: Bool
    var crisp_edges: Bool
    var marker_start: Optional[String]
    var marker_mid: Optional[String]
    var marker_end: Optional[String]
    var font_family: String
    var font_size: Float32
    var font_weight: Int
    var font_italic: Bool
    var text_anchor: Int
    var dominant_baseline: Int
    var letter_spacing: Float32
    var xml_space_preserve: Bool

    @staticmethod
    def root(current_color: SIMD[DType.uint8, 4]) -> InheritedStyle:
        return InheritedStyle(
            current_color,
            True,
            PaintValue(PAINT_COLOR, SIMD[DType.uint8, 4](0, 0, 0, 255), String(""), False, SIMD[DType.uint8, 4](0)),
            1.0,
            RULE_NONZERO,
            PaintValue(PAINT_NONE, SIMD[DType.uint8, 4](0), String(""), False, SIMD[DType.uint8, 4](0)),
            1.0,
            1.0,
            CAP_BUTT,
            JOIN_MITER,
            4.0,
            List[Float32](),
            0.0,
            RULE_NONZERO,
            True,
            False,
            False,
            Optional[String](),
            Optional[String](),
            Optional[String](),
            String(""),
            12.0,
            400,
            False,
            ANCHOR_START,
            DB_AUTO,
            0.0,
            False,
        )

    def apply_props(
        mut self,
        props: ResolvedProps,
        parent_local: Optional[LocalProps],
        vp: SIMD[DType.float32, 2],
    ) raises -> LocalProps:
        """Applies resolved properties in ascending property-id order, returning local props."""
        var local = LocalProps()
        if props.mask == 0:
            return local^
        var diag = Float32(0.0)
        if props.has(PROP_STROKE_WIDTH) or props.has(PROP_STROKE_DASHOFFSET):
            diag = viewport_diag(vp)
        for id in range(PROP_COUNT):
            if not props.has(id):
                continue
            var t = trim(props.get(id).value())
            if id == PROP_FILL:
                _apply_paint_prop(t, self.color, self.color_is_root_default, True, self.fill)
            elif id == PROP_FILL_OPACITY:
                _apply_opacity_prop(t, self.fill_opacity)
            elif id == PROP_STROKE:
                _apply_paint_prop(t, self.color, self.color_is_root_default, False, self.stroke)
            elif id == PROP_STROKE_OPACITY:
                _apply_opacity_prop(t, self.stroke_opacity)
            elif id == PROP_STROKE_WIDTH:
                if eq_ignore_ascii_case(t, "initial"):
                    self.stroke_width = 1.0
                elif not eq_ignore_ascii_case(t, "inherit"):
                    var len_opt = Length.parse(t)
                    if len_opt:
                        var w = len_opt.value().resolve(diag, self.font_size)
                        if w == w and abs(w) <= Float32(3.4028234663852886e38) and w >= 0.0:
                            self.stroke_width = w
            elif id == PROP_VISIBILITY:
                if eq_ignore_ascii_case(t, "hidden") or eq_ignore_ascii_case(t, "collapse"):
                    self.visible = False
                elif eq_ignore_ascii_case(t, "visible") or eq_ignore_ascii_case(t, "initial"):
                    self.visible = True
            elif id == PROP_OPACITY:
                local.opacity = _parse_local_opacity(t, parent_local)
            elif id == PROP_DISPLAY:
                local.display_none = eq_ignore_ascii_case(t, "none")
            elif id == PROP_MIX_BLEND_MODE or id == PROP_VECTOR_EFFECT or id == PROP_CLIP_PATH or id == PROP_MASK or id == PROP_FILTER:
                apply_local_prop(id, t, parent_local, local)
            elif (
                id == PROP_FONT_SIZE
                or id == PROP_COLOR
                or id == PROP_FILL_RULE
                or id == PROP_CLIP_RULE
                or id == PROP_STROKE_LINECAP
                or id == PROP_STROKE_LINEJOIN
                or id == PROP_STROKE_MITERLIMIT
                or id == PROP_STROKE_DASHARRAY
                or id == PROP_STROKE_DASHOFFSET
                or id == PROP_PAINT_ORDER
                or id == PROP_SHAPE_RENDERING
                or id == PROP_MARKER
                or id == PROP_MARKER_START
                or id == PROP_MARKER_MID
                or id == PROP_MARKER_END
                or id == PROP_FONT_FAMILY
                or id == PROP_FONT_WEIGHT
                or id == PROP_FONT_STYLE
                or id == PROP_TEXT_ANCHOR
                or id == PROP_DOMINANT_BASELINE
                or id == PROP_LETTER_SPACING
            ):
                self.apply_cold_prop(id, t, diag)
        return local^

    def apply_cold_prop(mut self, id: Int, t: String, diag: Float32) raises:
        """Rare property arms (Rust style/cold.rs apply_cold_prop)."""
        if id == PROP_FONT_SIZE:
            if eq_ignore_ascii_case(t, "initial"):
                self.font_size = 12.0
            else:
                var resolved = _parse_resolved_length(t, self.font_size, self.font_size)
                if resolved:
                    if resolved.value() > 0.0:
                        self.font_size = resolved.value()
        elif id == PROP_COLOR:
            if eq_ignore_ascii_case(t, "initial"):
                self.color = SIMD[DType.uint8, 4](0, 0, 0, 255)
                self.color_is_root_default = False
            elif not eq_ignore_ascii_case(t, "inherit"):
                var c = parse_color(t, self.color)
                if c:
                    self.color = c.value()
                    self.color_is_root_default = False
        elif id == PROP_FILL_RULE:
            _apply_rule_prop(t, self.fill_rule)
        elif id == PROP_CLIP_RULE:
            _apply_rule_prop(t, self.clip_rule)
        elif id == PROP_STROKE_LINECAP:
            if eq_ignore_ascii_case(t, "round"):
                self.stroke_linecap = CAP_ROUND
            elif eq_ignore_ascii_case(t, "square"):
                self.stroke_linecap = CAP_SQUARE
            elif eq_ignore_ascii_case(t, "butt") or eq_ignore_ascii_case(t, "initial"):
                self.stroke_linecap = CAP_BUTT
        elif id == PROP_STROKE_LINEJOIN:
            if eq_ignore_ascii_case(t, "round"):
                self.stroke_linejoin = JOIN_ROUND
            elif eq_ignore_ascii_case(t, "bevel"):
                self.stroke_linejoin = JOIN_BEVEL
            elif (
                eq_ignore_ascii_case(t, "miter")
                or eq_ignore_ascii_case(t, "miter-clip")
                or eq_ignore_ascii_case(t, "initial")
            ):
                self.stroke_linejoin = JOIN_MITER
        elif id == PROP_STROKE_MITERLIMIT:
            if eq_ignore_ascii_case(t, "initial"):
                self.stroke_miterlimit = 4.0
            elif not eq_ignore_ascii_case(t, "inherit"):
                var lim = rust_parse_f32(t)
                if lim:
                    var v = lim.value()
                    if v == v and abs(v) <= Float32(3.4028234663852886e38) and v >= 1.0:
                        self.stroke_miterlimit = v
        elif id == PROP_STROKE_DASHARRAY:
            if eq_ignore_ascii_case(t, "none") or eq_ignore_ascii_case(t, "initial"):
                self.stroke_dasharray = List[Float32]()
            elif not eq_ignore_ascii_case(t, "inherit"):
                var nums = parse_number_list(t)
                var all_ok = True
                var any_pos = False
                for n in nums:
                    if not (n >= 0.0 and n == n and abs(n) <= Float32(3.4028234663852886e38)):
                        all_ok = False
                    if n > 0.0:
                        any_pos = True
                if all_ok and any_pos:
                    self.stroke_dasharray = nums^
                else:
                    self.stroke_dasharray = List[Float32]()
        elif id == PROP_STROKE_DASHOFFSET:
            if eq_ignore_ascii_case(t, "initial"):
                self.stroke_dashoffset = 0.0
            else:
                var off = _parse_resolved_length(t, diag, self.font_size)
                if off:
                    self.stroke_dashoffset = off.value()
        elif id == PROP_PAINT_ORDER:
            if eq_ignore_ascii_case(t, "normal") or eq_ignore_ascii_case(t, "initial"):
                self.paint_order_stroke_first = False
            elif not eq_ignore_ascii_case(t, "inherit"):
                var stroke_pos = -1
                var fill_pos = -1
                var toks = split_ascii_ws(t)
                for idx in range(len(toks)):
                    var tok = toks[idx]
                    if eq_ignore_ascii_case(tok, "stroke") and stroke_pos < 0:
                        stroke_pos = idx
                    elif eq_ignore_ascii_case(tok, "fill") and fill_pos < 0:
                        fill_pos = idx
                if stroke_pos >= 0 and fill_pos >= 0:
                    self.paint_order_stroke_first = stroke_pos < fill_pos
                elif stroke_pos >= 0:
                    self.paint_order_stroke_first = True
                else:
                    self.paint_order_stroke_first = False
        elif id == PROP_SHAPE_RENDERING:
            if eq_ignore_ascii_case(t, "crispEdges") or eq_ignore_ascii_case(t, "optimizeSpeed"):
                self.crisp_edges = True
            elif not eq_ignore_ascii_case(t, "inherit"):
                self.crisp_edges = False
        elif id == PROP_MARKER:
            if eq_ignore_ascii_case(t, "none") or eq_ignore_ascii_case(t, "initial"):
                self.marker_start = None
                self.marker_mid = None
                self.marker_end = None
            else:
                var ref_id = parse_url_ref(t)
                if ref_id:
                    self.marker_start = Optional(ref_id.value())
                    self.marker_mid = Optional(ref_id.value())
                    self.marker_end = Optional(ref_id.value())
        elif id == PROP_MARKER_START:
            self.marker_start = _apply_marker_prop(t, self.marker_start)
        elif id == PROP_MARKER_MID:
            self.marker_mid = _apply_marker_prop(t, self.marker_mid)
        elif id == PROP_MARKER_END:
            self.marker_end = _apply_marker_prop(t, self.marker_end)
        elif id == PROP_FONT_FAMILY:
            if eq_ignore_ascii_case(t, "initial"):
                self.font_family = String("")
            elif not eq_ignore_ascii_case(t, "inherit"):
                self.font_family = t
        elif id == PROP_FONT_WEIGHT:
            if eq_ignore_ascii_case(t, "bold") or eq_ignore_ascii_case(t, "bolder"):
                self.font_weight = 700
            elif eq_ignore_ascii_case(t, "normal") or eq_ignore_ascii_case(t, "initial"):
                self.font_weight = 400
            elif eq_ignore_ascii_case(t, "lighter"):
                self.font_weight = 300
            else:
                var w = _parse_u16(t)
                if w >= 0:
                    self.font_weight = _clamp_int(w, 100, 900)
        elif id == PROP_FONT_STYLE:
            if eq_ignore_ascii_case(t, "italic") or eq_ignore_ascii_case(t, "oblique"):
                self.font_italic = True
            elif eq_ignore_ascii_case(t, "normal") or eq_ignore_ascii_case(t, "initial"):
                self.font_italic = False
        elif id == PROP_TEXT_ANCHOR:
            if eq_ignore_ascii_case(t, "middle"):
                self.text_anchor = ANCHOR_MIDDLE
            elif eq_ignore_ascii_case(t, "end"):
                self.text_anchor = ANCHOR_END
            elif eq_ignore_ascii_case(t, "start") or eq_ignore_ascii_case(t, "initial"):
                self.text_anchor = ANCHOR_START
        elif id == PROP_DOMINANT_BASELINE:
            var found = -1
            if eq_ignore_ascii_case(t, "middle"):
                found = DB_MIDDLE
            elif eq_ignore_ascii_case(t, "central"):
                found = DB_CENTRAL
            elif eq_ignore_ascii_case(t, "hanging"):
                found = DB_HANGING
            elif eq_ignore_ascii_case(t, "text-before-edge"):
                found = DB_TEXT_BEFORE_EDGE
            elif eq_ignore_ascii_case(t, "text-after-edge"):
                found = DB_TEXT_AFTER_EDGE
            elif eq_ignore_ascii_case(t, "ideographic"):
                found = DB_IDEOGRAPHIC
            elif eq_ignore_ascii_case(t, "alphabetic"):
                found = DB_ALPHABETIC
            elif eq_ignore_ascii_case(t, "mathematical"):
                found = DB_MATHEMATICAL
            if found >= 0:
                self.dominant_baseline = found
            elif not eq_ignore_ascii_case(t, "inherit"):
                self.dominant_baseline = DB_AUTO
        elif id == PROP_LETTER_SPACING:
            if eq_ignore_ascii_case(t, "normal") or eq_ignore_ascii_case(t, "initial"):
                self.letter_spacing = 0.0
            else:
                var ls = _parse_resolved_length(t, self.font_size, self.font_size)
                if ls:
                    self.letter_spacing = ls.value()


def apply_local_prop(id: Int, t: String, parent_local: Optional[LocalProps], mut local: LocalProps):
    """Local-only properties: mix-blend-mode, vector-effect, clip-path, mask, filter."""
    if id == PROP_MIX_BLEND_MODE:
        var b = blend_mode_parse(t)
        local.blend_mode = b if b >= 0 else BM_NORMAL
    elif id == PROP_VECTOR_EFFECT:
        local.non_scaling_stroke = eq_ignore_ascii_case(t, "non-scaling-stroke")
    elif id == PROP_CLIP_PATH:
        var inh_has = False
        var inh = String("")
        if parent_local:
            inh_has = parent_local.value().has_clip_path_id
            inh = parent_local.value().clip_path_id
        var r = _apply_local_url_ref(t, inh_has, inh, local.has_clip_path_id, local.clip_path_id)
        local.has_clip_path_id = r[0]
        local.clip_path_id = r[1]
    elif id == PROP_MASK:
        var inh_has = False
        var inh = String("")
        if parent_local:
            inh_has = parent_local.value().has_mask_id
            inh = parent_local.value().mask_id
        var r = _apply_local_url_ref(t, inh_has, inh, local.has_mask_id, local.mask_id)
        local.has_mask_id = r[0]
        local.mask_id = r[1]
    elif id == PROP_FILTER:
        if eq_ignore_ascii_case(t, "inherit"):
            if parent_local:
                local.has_filter_raw = parent_local.value().has_filter_raw
                local.filter_raw = parent_local.value().filter_raw
            else:
                local.has_filter_raw = False
                local.filter_raw = String("")
        elif t.byte_length() > 0 and not eq_ignore_ascii_case(t, "none"):
            local.has_filter_raw = True
            local.filter_raw = t
        else:
            local.has_filter_raw = False
            local.filter_raw = String("")


def _parse_local_opacity(t: String, parent_local: Optional[LocalProps]) -> Float32:
    if eq_ignore_ascii_case(t, "inherit"):
        if parent_local:
            return parent_local.value().opacity
        return 1.0
    return parse_opacity(t, 1.0)


def _apply_opacity_prop(t: String, mut slot: Float32):
    if eq_ignore_ascii_case(t, "initial"):
        slot = 1.0
    elif not eq_ignore_ascii_case(t, "inherit"):
        slot = parse_opacity(t, slot)


def _apply_paint_prop(
    t: String,
    color: SIMD[DType.uint8, 4],
    color_is_root_default: Bool,
    initial_black: Bool,
    mut slot: PaintValue,
):
    if eq_ignore_ascii_case(t, "initial"):
        if initial_black:
            slot = PaintValue(PAINT_COLOR, SIMD[DType.uint8, 4](0, 0, 0, 255), String(""), False, SIMD[DType.uint8, 4](0))
        else:
            slot = PaintValue(PAINT_NONE, SIMD[DType.uint8, 4](0), String(""), False, SIMD[DType.uint8, 4](0))
    elif not eq_ignore_ascii_case(t, "inherit"):
        var p = parse_paint(t, color, color_is_root_default)
        if p:
            slot = p.value()


def _parse_resolved_length(t: String, ref_len: Float32, font_size: Float32) -> Optional[Float32]:
    if eq_ignore_ascii_case(t, "inherit"):
        return None
    var l = Length.parse(t)
    if not l:
        return None
    var resolved = l.value().resolve(ref_len, font_size)
    if resolved == resolved and abs(resolved) <= Float32(3.4028234663852886e38):
        return Optional(resolved)
    return None


def _apply_rule_prop(t: String, mut slot: Int):
    if eq_ignore_ascii_case(t, "evenodd"):
        slot = RULE_EVENODD
    elif eq_ignore_ascii_case(t, "nonzero") or eq_ignore_ascii_case(t, "initial"):
        slot = RULE_NONZERO


def _apply_marker_prop(t: String, current: Optional[String]) -> Optional[String]:
    if eq_ignore_ascii_case(t, "none") or eq_ignore_ascii_case(t, "initial"):
        return None
    if not eq_ignore_ascii_case(t, "inherit"):
        var ref_id = parse_url_ref(t)
        if ref_id:
            return Optional(ref_id.value())
    return current


def _apply_local_url_ref(
    t: String,
    inh_has: Bool,
    inh: String,
    cur_has: Bool,
    cur: String,
) -> Tuple[Bool, String]:
    """Returns the new (has, value) for a clip-path or mask reference."""
    if eq_ignore_ascii_case(t, "inherit"):
        return (inh_has, inh)
    var r = parse_url_ref(t)
    if r:
        return (True, r.value())
    return (False, String(""))


def _parse_u16(t: String) -> Int:
    """Rust str::parse::<u16>: optional '+', ASCII digits, value at most 65535; -1 otherwise."""
    var b = t.as_bytes()
    var i = 0
    if len(b) > 0 and b[0] == 43:
        i = 1
    if i >= len(b):
        return -1
    var v = 0
    while i < len(b):
        var c = b[i]
        if c < 48 or c > 57:
            return -1
        v = v * 10 + Int(c - 48)
        if v > 65535:
            return -1
        i += 1
    return v


def _clamp_int(v: Int, lo: Int, hi: Int) -> Int:
    if v < lo:
        return lo
    if v > hi:
        return hi
    return v
