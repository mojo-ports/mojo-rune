# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/compile/defs.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pass 1: last-wins SVG `id` table (ignoring unknown non-SVG elements), gradient href chains,
gradient stop collection, `<pattern>` metadata, and the opacity / bbox helpers shared by the compiler.

The Rust `stops_cache` (keyed by gradient node and currentColor) is kept as an ordered Dict so the
budget charges for stop collection match Rust on repeated resolutions.
"""

from rune_svg.compile_shapes import concat_tf, parse_transform
from rune_svg.css_color import parse_color, parse_url_ref
from rune_svg.css_mod import ResolvedProps, Stylesheet
from rune_svg.css_props import PROP_STOP_COLOR, PROP_STOP_OPACITY
from rune_svg.geom import Transform
from rune_svg.limits import CompileBudget
from rune_svg.svg_bytes import eq_ignore_ascii_case, parse_decimal, trim
from rune_svg.xml_mod import (
    Length,
    LEN_PERCENT,
    LEN_PX,
    PreserveAspectRatio,
    ViewBox,
    XmlDoc,
    parse_view_box,
)
from rune_svg.xml_types import NO_NODE, NodeId, NS_SVG

comptime UNITS_OBJECT_BBOX: Int = 0
comptime UNITS_USER_SPACE: Int = 1

comptime SPREAD_PAD: Int = 0
comptime SPREAD_REFLECT: Int = 1
comptime SPREAD_REPEAT: Int = 2

comptime MASK_LUMINANCE: Int = 0
comptime MASK_ALPHA: Int = 1

comptime GRAD_LINEAR: Int = 0
comptime GRAD_RADIAL: Int = 1


def units_parse(s: Optional[String], default: Int) -> Int:
    """Rust Units::parse: userSpaceOnUse / objectBoundingBox (trimmed), else default."""
    if not s:
        return default
    var t = trim(s.value())
    if t == "userSpaceOnUse":
        return UNITS_USER_SPACE
    if t == "objectBoundingBox":
        return UNITS_OBJECT_BBOX
    return default


def spread_parse(s: Optional[String]) -> Int:
    if not s:
        return SPREAD_PAD
    var t = trim(s.value())
    if t == "reflect":
        return SPREAD_REFLECT
    if t == "repeat":
        return SPREAD_REPEAT
    return SPREAD_PAD


def rust_parse_f32(s: String) -> Optional[Float32]:
    """Rust str::parse::<f32> for finite decimal inputs (f64 parse then narrow)."""
    var v = parse_decimal(s)
    if not v:
        return None
    return Optional(Float32(v.value()))


def _attr_len(doc: XmlDoc, node: NodeId, name: String) -> Optional[Length]:
    var raw = doc.attr(node, name)
    if not raw:
        return None
    return Length.parse(raw.value())


@fieldwise_init
struct GradientStop(Copyable, ImplicitlyCopyable, Movable):
    var offset: Float32
    var color: SIMD[DType.uint8, 4]
    var is_current_color: Bool
    var stop_opacity: Float32


@fieldwise_init
struct GradientDef(Copyable, Movable):
    """Resolved linear (kind GRAD_LINEAR) or radial (GRAD_RADIAL) gradient; unused fields are zero."""

    var kind: Int
    var x1: Length
    var y1: Length
    var x2: Length
    var y2: Length
    var cx: Length
    var cy: Length
    var r: Length
    var fx: Length
    var fy: Length
    var has_fx: Bool
    var has_fy: Bool
    var fr: Length
    var units: Int
    var transform: Transform
    var spread: Int
    var stops: List[GradientStop]


@fieldwise_init
struct PatternMeta(Copyable, ImplicitlyCopyable, Movable):
    var x: Length
    var y: Length
    var w: Length
    var h: Length
    var units: Int
    var content_units: Int
    var transform: Transform
    var has_view_box: Bool
    var view_box: ViewBox
    var par: PreserveAspectRatio
    var content_node: NodeId


def ancestor_chain(doc: XmlDoc, node: NodeId) -> List[NodeId]:
    """Root-to-node ancestor chain."""
    var chain = List[NodeId]()
    var cur = node
    while cur != NO_NODE:
        chain.append(cur)
        cur = doc.nodes[cur].parent
    chain.reverse()
    return chain^


def parse_opacity(raw: String, default: Float32) -> Float32:
    """SVG opacity: a number in 0..1 or a percentage; non-finite or unparsable gives default."""
    var t = trim(raw)
    var v: Optional[Float32]
    if t.byte_length() > 0 and t.as_bytes()[t.byte_length() - 1] == 37:
        var num = String(unsafe_from_utf8=t.as_bytes()[: t.byte_length() - 1])
        var p = rust_parse_f32(trim(num))
        if p:
            v = Optional(p.value() / 100.0)
        else:
            v = None
    else:
        v = rust_parse_f32(t)
    if not v:
        return default
    var n = v.value()
    if n != n or abs(n) > Float32(3.4028234663852886e38):
        return default
    if n < 0.0:
        return 0.0
    if n > 1.0:
        return 1.0
    return n


def bbox_to_user_tf(bbox: SIMD[DType.float32, 4], extra: Transform) -> Transform:
    """objectBoundingBox -> user-space matrix for bbox = [x0, y0, x1, y1]."""
    var bw = bbox[2] - bbox[0]
    var bh = bbox[3] - bbox[1]
    var map = Transform(bw, 0.0, 0.0, bh, bbox[0], bbox[1])
    return concat_tf(map, extra)


def is_known_svg_tag(tag: String) -> Bool:
    """Known SVG element names; unknown custom elements are excluded from the id table (usvg)."""
    var KNOWN: List[String] = [
        "svg", "g", "defs", "symbol", "use", "switch", "a", "path", "rect", "circle", "ellipse",
        "line", "polyline", "polygon", "image", "text", "tspan", "tref", "textPath", "foreignObject",
        "linearGradient", "radialGradient", "stop", "pattern", "clipPath", "mask", "marker", "filter",
        "feGaussianBlur", "feDropShadow", "feOffset", "feFlood", "feColorMatrix", "feBlend",
        "feComposite", "feMerge", "feMergeNode", "feImage", "feComponentTransfer", "feFuncR",
        "feFuncG", "feFuncB", "feFuncA", "feMorphology", "feConvolveMatrix", "feTile",
        "feTurbulence", "feDisplacementMap", "feDiffuseLighting", "feSpecularLighting", "style",
        "title", "desc", "metadata",
    ]
    for k in KNOWN:
        if tag == k:
            return True
    return False


def _is_svg_tag(doc: XmlDoc, node: NodeId, name: String) -> Bool:
    var t = doc.element_tag(node)
    return t[0] and t[1] == NS_SVG and t[2] == name


def _key(node: NodeId, color: SIMD[DType.uint8, 4]) -> String:
    return String(node) + ":" + String(Int(color[0])) + "," + String(Int(color[1])) + "," + String(Int(color[2])) + "," + String(Int(color[3]))


struct DefsTable(Copyable, Movable):
    """Last-wins id table plus the gradient stop cache."""

    var ids: Dict[String, NodeId]
    var stops_cache_keys: Dict[String, Int]
    var stops_cache_vals: List[List[GradientStop]]

    def __init__(out self):
        self.ids = Dict[String, NodeId]()
        self.stops_cache_keys = Dict[String, Int]()
        self.stops_cache_vals = List[List[GradientStop]]()

    @staticmethod
    def build(doc: XmlDoc) -> DefsTable:
        var table = DefsTable()
        table.populate_from(doc)
        return table^

    def clear(mut self):
        self.ids = Dict[String, NodeId]()
        self.stops_cache_keys = Dict[String, Int]()
        self.stops_cache_vals = List[List[GradientStop]]()

    def populate_from(mut self, doc: XmlDoc):
        self.clear()
        for id in range(len(doc.nodes)):
            var t = doc.element_tag(id)
            if t[0] and t[1] == NS_SVG:
                if not is_known_svg_tag(t[2]):
                    continue
                var id_val = doc.attr(id, "id")
                if id_val:
                    var trimmed = trim(id_val.value())
                    if trimmed.byte_length() > 0:
                        self.ids[trimmed] = id

    def get(self, id: String) -> Optional[NodeId]:
        return self.ids.get(id)

    def resolve_href_chain(self, doc: XmlDoc, start: NodeId, budget: CompileBudget) raises -> List[NodeId]:
        """Follows href="#id" links; cycles stop the walk, a chain longer than max_href_chain raises."""
        var chain = List[NodeId]()
        chain.append(start)
        var cur = start
        while True:
            var href = doc.href(cur)
            if not href:
                break
            var h = trim(href.value())
            if h.byte_length() == 0 or h.as_bytes()[0] != 35:
                break
            var target_id = String(unsafe_from_utf8=h.as_bytes()[1:])
            var nxt = self.get(target_id)
            if not nxt:
                break
            var next = nxt.value()
            var seen = False
            for c in chain:
                if c == next:
                    seen = True
            if seen:
                break
            if len(chain) >= budget.max_href_chain:
                raise Error(
                    "SVG href chain exceeds maximum length of " + String(budget.max_href_chain)
                )
            chain.append(next)
            cur = next
        return chain^

    def resolve_gradient(
        mut self,
        doc: XmlDoc,
        sheet: Stylesheet,
        node: NodeId,
        current_color: SIMD[DType.uint8, 4],
        mut budget: CompileBudget,
    ) raises -> Optional[GradientDef]:
        var t = doc.element_tag(node)
        if not (t[0] and t[1] == NS_SVG):
            return None
        var tag = t[2]
        if tag != "linearGradient" and tag != "radialGradient":
            return None
        var chain = self.resolve_href_chain(doc, node, budget)
        var units: Optional[Int] = None
        var spread: Optional[Int] = None
        var transform: Optional[Transform] = None
        var have_stops = False
        var stops = List[GradientStop]()

        var x1: Optional[Length] = None
        var y1: Optional[Length] = None
        var x2: Optional[Length] = None
        var y2: Optional[Length] = None
        var cx: Optional[Length] = None
        var cy: Optional[Length] = None
        var r: Optional[Length] = None
        var fx: Optional[Length] = None
        var fy: Optional[Length] = None
        var fr: Optional[Length] = None

        for nid in chain:
            var nt = doc.element_tag(nid)
            if not (nt[0] and nt[1] == NS_SVG):
                continue
            var ntag = nt[2]
            if ntag != "linearGradient" and ntag != "radialGradient":
                continue
            if not units:
                var u = doc.attr(nid, "gradientUnits")
                if u:
                    units = Optional(units_parse(u, UNITS_OBJECT_BBOX))
            if not spread:
                var s = doc.attr(nid, "spreadMethod")
                if s:
                    spread = Optional(spread_parse(s))
            if not transform:
                var tf = doc.attr(nid, "gradientTransform")
                if tf:
                    transform = Optional(parse_transform(tf.value()))
            if not have_stops:
                var key = _key(nid, current_color)
                if key in self.stops_cache_keys:
                    var hit = self.stops_cache_vals[self.stops_cache_keys[key]].copy()
                    if len(hit) > 0:
                        stops = hit^
                        have_stops = True
                else:
                    var collected = collect_stops(doc, sheet, nid, current_color, budget)
                    if len(collected) > 0:
                        stops = collected.copy()
                        have_stops = True
                    self.stops_cache_keys[key] = len(self.stops_cache_vals)
                    self.stops_cache_vals.append(collected^)
            if ntag == "linearGradient":
                if not x1:
                    x1 = _attr_len(doc, nid, "x1")
                if not y1:
                    y1 = _attr_len(doc, nid, "y1")
                if not x2:
                    x2 = _attr_len(doc, nid, "x2")
                if not y2:
                    y2 = _attr_len(doc, nid, "y2")
            else:
                if not cx:
                    cx = _attr_len(doc, nid, "cx")
                if not cy:
                    cy = _attr_len(doc, nid, "cy")
                if not r:
                    r = _attr_len(doc, nid, "r")
                if not fx:
                    fx = _attr_len(doc, nid, "fx")
                if not fy:
                    fy = _attr_len(doc, nid, "fy")
                if not fr:
                    fr = _attr_len(doc, nid, "fr")

        if not have_stops:
            return None
        var u_val = UNITS_OBJECT_BBOX
        if units:
            u_val = units.value()
        var s_val = SPREAD_PAD
        if spread:
            s_val = spread.value()
        var tf_val = Transform.identity()
        if transform:
            tf_val = transform.value()

        if tag == "linearGradient":
            return Optional(GradientDef(
                GRAD_LINEAR,
                _or_len(x1, LEN_PERCENT, 0.0),
                _or_len(y1, LEN_PERCENT, 0.0),
                _or_len(x2, LEN_PERCENT, 1.0),
                _or_len(y2, LEN_PERCENT, 0.0),
                Length(LEN_PERCENT, 0.0),
                Length(LEN_PERCENT, 0.0),
                Length(LEN_PERCENT, 0.0),
                Length(LEN_PERCENT, 0.0),
                Length(LEN_PERCENT, 0.0),
                False,
                False,
                Length(LEN_PX, 0.0),
                u_val,
                tf_val,
                s_val,
                stops^,
            ))
        return Optional(GradientDef(
            GRAD_RADIAL,
            Length(LEN_PERCENT, 0.0),
            Length(LEN_PERCENT, 0.0),
            Length(LEN_PERCENT, 0.0),
            Length(LEN_PERCENT, 0.0),
            _or_len(cx, LEN_PERCENT, 0.5),
            _or_len(cy, LEN_PERCENT, 0.5),
            _or_len(r, LEN_PERCENT, 0.5),
            _or_len(fx, LEN_PERCENT, 0.0),
            _or_len(fy, LEN_PERCENT, 0.0),
            fx.__bool__(),
            fy.__bool__(),
            _or_len(fr, LEN_PX, 0.0),
            u_val,
            tf_val,
            s_val,
            stops^,
        ))

    def resolve_pattern_meta(
        self, doc: XmlDoc, node: NodeId, budget: CompileBudget
    ) raises -> Optional[PatternMeta]:
        if not _is_svg_tag(doc, node, "pattern"):
            return None
        var chain = self.resolve_href_chain(doc, node, budget)
        var x: Optional[Length] = None
        var y: Optional[Length] = None
        var w: Optional[Length] = None
        var h: Optional[Length] = None
        var units: Optional[Int] = None
        var content_units: Optional[Int] = None
        var transform: Optional[Transform] = None
        var view_box: Optional[ViewBox] = None
        var par: Optional[PreserveAspectRatio] = None
        var content_node: NodeId = NO_NODE

        for nid in chain:
            if not _is_svg_tag(doc, nid, "pattern"):
                continue
            if not x:
                x = _attr_len(doc, nid, "x")
            if not y:
                y = _attr_len(doc, nid, "y")
            if not w:
                w = _attr_len(doc, nid, "width")
            if not h:
                h = _attr_len(doc, nid, "height")
            if not units:
                var u = doc.attr(nid, "patternUnits")
                if u:
                    units = Optional(units_parse(u, UNITS_OBJECT_BBOX))
            if not content_units:
                var cu = doc.attr(nid, "patternContentUnits")
                if cu:
                    content_units = Optional(units_parse(cu, UNITS_USER_SPACE))
            if not transform:
                var tf = doc.attr(nid, "patternTransform")
                if tf:
                    transform = Optional(parse_transform(tf.value()))
            if not view_box:
                var vb = doc.attr(nid, "viewBox")
                if vb:
                    view_box = parse_view_box(vb.value())
            if not par:
                var p = doc.attr(nid, "preserveAspectRatio")
                if p:
                    par = Optional(PreserveAspectRatio.parse(p.value()))
            if content_node == NO_NODE and len(doc.children(nid)) > 0:
                content_node = nid

        if not (w and h) or content_node == NO_NODE:
            return None
        var u_val = UNITS_OBJECT_BBOX
        if units:
            u_val = units.value()
        var cu_val = UNITS_USER_SPACE
        if content_units:
            cu_val = content_units.value()
        var tf_val = Transform.identity()
        if transform:
            tf_val = transform.value()
        var par_val = PreserveAspectRatio.default()
        if par:
            par_val = par.value()
        var has_vb = view_box.__bool__()
        var vb_val = ViewBox(0.0, 0.0, 0.0, 0.0)
        if view_box:
            vb_val = view_box.value()
        return Optional(PatternMeta(
            _or_len(x, LEN_PX, 0.0),
            _or_len(y, LEN_PX, 0.0),
            w.value(),
            h.value(),
            u_val,
            cu_val,
            tf_val,
            has_vb,
            vb_val,
            par_val,
            content_node,
        ))


def _or_len(v: Optional[Length], kind: Int, value: Float32) -> Length:
    if v:
        return v.value()
    return Length(kind, value)


def collect_stops(
    doc: XmlDoc,
    sheet: Stylesheet,
    grad_node: NodeId,
    current_color: SIMD[DType.uint8, 4],
    mut budget: CompileBudget,
) raises -> List[GradientStop]:
    var stops = List[GradientStop]()
    var prev_offset = Float32(0.0)
    var ancestors = ancestor_chain(doc, grad_node)
    var props = ResolvedProps()

    for child in doc.children(grad_node):
        if not _is_svg_tag(doc, child, "stop"):
            continue
        budget.charge_nodes(1)
        ancestors.append(child)
        sheet.resolve_props_into(doc, ancestors, budget, props)
        _ = ancestors.pop()

        var raw_off_opt = doc.attr(child, "offset")
        var raw_off = String("0")
        if raw_off_opt:
            raw_off = raw_off_opt.value()
        raw_off = trim(raw_off)
        var off: Float32
        var is_pct = raw_off.byte_length() > 0 and raw_off.as_bytes()[raw_off.byte_length() - 1] == 37
        if is_pct:
            var num = String(unsafe_from_utf8=raw_off.as_bytes()[: raw_off.byte_length() - 1])
            var p = rust_parse_f32(trim(num))
            off = (p.value() if p else Float32(0.0)) / 100.0
        else:
            var p = rust_parse_f32(raw_off)
            off = p.value() if p else Float32(0.0)
        var offset: Float32
        if off == off and abs(off) <= Float32(3.4028234663852886e38):
            var c = off
            if c < 0.0:
                c = 0.0
            if c > 1.0:
                c = 1.0
            offset = c if c >= prev_offset else prev_offset
        else:
            offset = prev_offset
        prev_offset = offset

        var raw_stop_col = props.get(PROP_STOP_COLOR)
        var is_current = False
        var stop_col_str = String("")
        if raw_stop_col:
            stop_col_str = trim(raw_stop_col.value())
            is_current = _eq_ci(stop_col_str, "currentColor")
        var stop_op = Float32(1.0)
        var stop_op_raw = props.get(PROP_STOP_OPACITY)
        if stop_op_raw:
            stop_op = parse_opacity(stop_op_raw.value(), 1.0)
        var col = SIMD[DType.uint8, 4](0, 0, 0, 255)
        if raw_stop_col:
            var pc = parse_color(stop_col_str, current_color)
            if pc:
                col = pc.value()
        var scaled = Float32(Float32(col[3]) * stop_op)
        col[3] = _clamp_u8(_round_half_away(scaled))
        stops.append(GradientStop(offset, col, is_current, stop_op))
    return stops^


def _eq_ci(a: String, b: String) -> Bool:
    return eq_ignore_ascii_case(a, b)


def _round_half_away(x: Float32) -> Float32:
    """Rust f32::round: nearest integer, ties away from zero."""
    var t = Float32(Int(x)) if abs(x) < Float32(9.0e18) else x
    var frac = x - t
    if frac >= 0.5:
        return t + 1.0
    if frac <= -0.5:
        return t - 1.0
    return t


def _clamp_u8(x: Float32) -> UInt8:
    """Rust (x.clamp(0.0, 255.0)) as u8."""
    if x != x:
        return 0
    if x <= 0.0:
        return 0
    if x >= 255.0:
        return 255
    return UInt8(Int(x))
