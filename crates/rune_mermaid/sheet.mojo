# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src/sheet.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Node and edge colours from `style`, `classDef`, `class`, `:::class` and `linkStyle`, and how
a user colour adapts to the diagram's theme.

Deviations: Rust `HashMap` is `Dict`, and `Option` is `Optional`. `rune::color::hex` is
`rune_core.color.parse_hex`, and `rune::color::srgb_decode` is `rune_motion.oklab.srgb_decode`.
`f32::hypot` is `std.math.hypot`. `Option<()>` returns are `Bool`.
"""
from std.collections import Dict
from std.math import clamp, hypot
from rune_core.color import Color, V4, parse_hex
from rune_motion.oklab import srgb_decode
from rune_mermaid.style import DiagramStyle
from rune_mermaid.syntax import (
    parse_f32,
    split_on,
    split_once_char,
    split_once_ws,
    trim_ws,
    _trim_end_repeat,
    _bytes,
    _slice,
)


def _or_color(a: Optional[Color], b: Optional[Color]) -> Optional[Color]:
    if a:
        return a
    return b


def _or_width(a: Optional[Float32], b: Optional[Float32]) -> Optional[Float32]:
    if a:
        return a
    return b


def _items(s: String, sep: UInt8) -> List[String]:
    """Rust `split(sep).map(trim).filter(non-empty)`."""
    var out = List[String]()
    for part in split_on(s, sep, sep):
        var t = trim_ws(part)
        if len(t.as_bytes()) > 0:
            out.append(t)
    return out^


def _lower_eq(s: String, t: String) -> Bool:
    var a = _bytes(s)
    var b = _bytes(t)
    if len(a) != len(b):
        return False
    for k in range(len(a)):
        var x = a[k]
        var y = b[k]
        if x >= 65 and x <= 90:
            x += 32
        if y >= 65 and y <= 90:
            y += 32
        if x != y:
            return False
    return True


def _starts_ci(s: String, pat: String) -> Bool:
    var a = _bytes(s)
    var b = _bytes(pat)
    if len(a) < len(b):
        return False
    return _lower_eq(_slice(a, 0, len(b)), pat)


def _ends_with(s: String, pat: String) -> Bool:
    var a = _bytes(s)
    var b = _bytes(pat)
    if len(a) < len(b):
        return False
    return _slice(a, len(a) - len(b), len(a)) == pat


struct NodeStyle(Copyable, Movable):
    """Optional CSS-like node colours from `style` or `classDef`."""

    var fill: Optional[Color]
    var stroke: Optional[Color]
    var color: Optional[Color]
    var width: Optional[Float32]

    def __init__(out self):
        self.fill = None
        self.stroke = None
        self.color = None
        self.width = None

    def merge(self, over: NodeStyle) -> NodeStyle:
        var out = NodeStyle()
        out.fill = _or_color(over.fill, self.fill)
        out.stroke = _or_color(over.stroke, self.stroke)
        out.color = _or_color(over.color, self.color)
        out.width = _or_width(over.width, self.width)
        return out^

    def resolve(self, paint: DiagramStyle) -> Tuple[Color, Color, Color]:
        """Resolves `(fill, border, text)` against `paint` in Oklab, so light-mode Mermaid hex
        fills read cleanly in both dark and light themes without washing out text."""
        var fill: Color
        if self.fill:
            fill = adapt_fill(paint.node_fill, self.fill.value(), 0.055, 0.035)
        else:
            fill = paint.node_fill
        var dark = paint.node_fill.to_oklab()[0] < 0.5
        var border_src = _or_color(self.stroke, self.fill)
        var border: Color
        if border_src:
            border = adapt_stroke(paint.node_border, border_src.value(), dark)
        else:
            border = paint.node_border
        var text: Color = paint.text
        if self.color:
            var c = self.color.value()
            var d = c.to_oklab()[0] - fill.to_oklab()[0]
            if abs(d) > 0.35:
                text = c
        return (fill, border, text)


struct EdgeStyle(Copyable, Movable):
    """Optional edge overrides from `linkStyle`."""

    var stroke: Optional[Color]
    var width: Optional[Float32]

    def __init__(out self):
        self.stroke = None
        self.width = None

    def merge(self, over: EdgeStyle) -> EdgeStyle:
        var out = EdgeStyle()
        out.stroke = _or_color(over.stroke, self.stroke)
        out.width = _or_width(over.width, self.width)
        return out^


struct StyleSheet(Copyable, Movable):
    """Accumulates `classDef`, `class` / `:::class`, and `style` rules and resolves a node's
    `NodeStyle`."""

    var defs: Dict[String, NodeStyle]
    var classes: Dict[String, List[String]]
    var inline: Dict[String, NodeStyle]

    def __init__(out self):
        self.defs = Dict[String, NodeStyle]()
        self.classes = Dict[String, List[String]]()
        self.inline = Dict[String, NodeStyle]()

    def class_def(mut self, rest: String) -> Bool:
        var sp = split_once_ws(trim_ws(rest))
        if not sp[0]:
            return False
        var st = parse_style_props(sp[2])
        for name in _items(sp[1], 44):
            self.defs[name] = st.copy()
        return True

    def assign_classes(mut self, rest: String) -> Bool:
        var sp = split_once_ws(trim_ws(rest))
        if not sp[0]:
            return False
        var cls_list = _items(sp[2], 44)
        for id in _items(sp[1], 44):
            for cls in cls_list:
                self.add_class(id, cls)
        return True

    def style(mut self, rest: String) -> Bool:
        var sp = split_once_ws(trim_ws(rest))
        if not sp[0]:
            return False
        var st = parse_style_props(sp[2])
        for id in _items(sp[1], 44):
            self.add_style(id, st)
        return True

    def add_class(mut self, id: String, cls: String):
        if len(id.as_bytes()) > 0 and len(cls.as_bytes()) > 0:
            var cur = self.classes.get(id)
            if cur:
                var lst = cur.value().copy()
                lst.append(cls)
                self.classes[id] = lst^
            else:
                var lst = List[String]()
                lst.append(cls)
                self.classes[id] = lst^

    def add_style(mut self, id: String, st: NodeStyle):
        if len(id.as_bytes()) > 0:
            var cur = self.inline.get(id)
            if cur:
                self.inline[id] = cur.value().merge(st)
            else:
                self.inline[id] = NodeStyle().merge(st)

    def strip_inline(mut self, raw: String) -> Optional[String]:
        """Strips a trailing `:::class` from `raw`, recording the class assignment."""
        var kf = raw.find(":::")
        if not kf:
            return trim_ws(raw)
        var k = kf.value()
        var b = _bytes(raw)
        var id = trim_ws(_slice(b, 0, k))
        var cls = trim_ws(_slice(b, k + 3, len(b)))
        if len(id.as_bytes()) == 0 or len(cls.as_bytes()) == 0:
            return None
        self.add_class(id, cls)
        return id

    def get(self, id: String) -> NodeStyle:
        var st = NodeStyle()
        var cl = self.classes.get(id)
        if cl:
            for cls in cl.value():
                var d = self.defs.get(cls)
                if d:
                    st = st.merge(d.value())
        var inl = self.inline.get(id)
        if inl:
            st = st.merge(inl.value())
        return st^


def adapt_fill(base: Color, c: Color, dark_lift: Float32, light_drop: Float32) -> Color:
    """Adapts a user colour `c` into a subtle Oklab fill harmonious with `base`."""
    var base_l = base.to_oklab()[0]
    var dark = base_l < 0.5
    var lab = c.to_oklab()
    var a = lab[1]
    var b = lab[2]
    var chroma = hypot(a, b)
    if chroma < 0.01:
        return oklab_mix(base, c, 0.2)
    var scale = clamp(chroma * 0.9, 0.032, 0.075) / chroma
    var l: Float32
    if dark:
        l = min(base_l + dark_lift, 0.42)
    else:
        l = max(base_l - light_drop, 0.82)
    return Color.from_oklab(V4(l, a * scale, b * scale, base.a))


def adapt_stroke(base: Color, c: Color, dark: Bool) -> Color:
    var lab = c.to_oklab()
    var a = lab[1]
    var b = lab[2]
    var chroma = hypot(a, b)
    if chroma < 0.01:
        return oklab_mix(base, c, 0.35)
    var scale = clamp(chroma * 1.1, 0.07, 0.13) / chroma
    var l: Float32 = 0.58 if dark else 0.60
    return Color.from_oklab(V4(l, a * scale, b * scale, 1.0))


def oklab_mix(a: Color, b: Color, t: Float32) -> Color:
    var la = a.to_oklab()
    var lb = b.to_oklab()
    var o = V4(0.0)
    for i in range(3):
        o[i] = la[i] + (lb[i] - la[i]) * t
    o[3] = la[3]
    return Color.from_oklab(o)


def parse_style_props(props: String) -> NodeStyle:
    var out = NodeStyle()
    for part in split_on(props, 44, 59):
        var kv = split_once_char(part, 58)
        if not kv[0]:
            continue
        var v = trim_ws(_trim_end_repeat(trim_ws(kv[2]), "!important"))
        var key = trim_ws(kv[1])
        if key == "fill":
            out.fill = parse_color_spec(v)
        elif key == "stroke":
            out.stroke = parse_color_spec(v)
        elif key == "color":
            out.color = parse_color_spec(v)
        elif key == "stroke-width":
            var w = parse_px(v)
            if w:
                out.width = clamp(w.value(), 0.0, 5.0)
            else:
                out.width = None
    return out^


def parse_px(v: String) -> Optional[Float32]:
    """A CSS length in px (`2px`, `2`)."""
    return parse_f32(trim_ws(_trim_end_repeat(v, "px")))


def parse_edge_style_props(props: String) -> EdgeStyle:
    var out = EdgeStyle()
    for part in split_on(props, 44, 59):
        var kv = split_once_char(part, 58)
        if not kv[0]:
            continue
        var v = trim_ws(_trim_end_repeat(trim_ws(kv[2]), "!important"))
        var key = trim_ws(kv[1])
        if key == "stroke":
            out.stroke = parse_color_spec(v)
        elif key == "stroke-width":
            var w = parse_px(v)
            if w:
                out.width = clamp(w.value(), 0.75, 5.0)
            else:
                out.width = None
    return out^


def _named_hex(lower: String) -> Optional[String]:
    if lower == "red" or lower == "crimson" or lower == "salmon" or lower == "lightcoral" or lower == "pink":
        return String("#ef4444")
    if lower == "green" or lower == "lightgreen" or lower == "palegreen" or lower == "emerald" or lower == "lime":
        return String("#22c55e")
    if lower == "blue" or lower == "lightblue" or lower == "skyblue" or lower == "dodgerblue":
        return String("#3b82f6")
    if lower == "yellow" or lower == "lightyellow" or lower == "gold" or lower == "amber" or lower == "orange":
        return String("#eab308")
    if lower == "purple" or lower == "violet" or lower == "lavender" or lower == "magenta":
        return String("#a855f7")
    if lower == "cyan" or lower == "aqua" or lower == "teal" or lower == "turquoise":
        return String("#06b6d4")
    if lower == "gray" or lower == "grey" or lower == "lightgray" or lower == "lightgrey" or lower == "silver":
        return String("#9ca3af")
    return None


def _ascii_lower(s: String) -> String:
    var b = _bytes(s)
    var out = List[UInt8](capacity=len(b))
    for c in b:
        if c >= 65 and c <= 90:
            out.append(c + 32)
        else:
            out.append(c)
    var sp = Span(out)
    return String(unsafe_from_utf8=sp)


def parse_color_spec(s0: String) -> Optional[Color]:
    """`#hex`, `rgb(r, g, b)`, `rgba(r, g, b, a)`, or a common CSS colour word."""
    var s = trim_ws(s0)
    var hexc = parse_hex(s)
    if hexc:
        return hexc
    var has_inner = False
    var inner = String("")
    if _starts_ci(s, "rgb(") and _ends_with(s, ")"):
        var b = _bytes(s)
        inner = _slice(b, 4, len(b) - 1)
        has_inner = True
    elif _starts_ci(s, "rgba(") and _ends_with(s, ")"):
        var b = _bytes(s)
        inner = _slice(b, 5, len(b) - 1)
        has_inner = True
    if has_inner:
        var parts = split_on(inner, 44, 44)
        if len(parts) < 3 or len(parts) > 4:
            return None
        var r = parse_f32(trim_ws(parts[0]))
        var g = parse_f32(trim_ws(parts[1]))
        var bb = parse_f32(trim_ws(parts[2]))
        var a: Float32 = 1.0
        if len(parts) == 4:
            var av = parse_f32(trim_ws(parts[3]))
            if not av:
                return None
            a = av.value()
        if not r or not g or not bb:
            return None
        var col = Color()
        col.r = srgb_decode(clamp(r.value() / 255.0, 0.0, 1.0))
        col.g = srgb_decode(clamp(g.value() / 255.0, 0.0, 1.0))
        col.b = srgb_decode(clamp(bb.value() / 255.0, 0.0, 1.0))
        col.a = clamp(a, 0.0, 1.0)
        return col
    var sb = _bytes(s)
    for c in sb:
        if c >= 128:
            return None
    if len(sb) > 16:
        return None
    var named = _named_hex(_ascii_lower(s))
    if named:
        return parse_hex(named.value())
    return None
