# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/xml/mod.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Iterative, zero-recursion XML DOM arena plus SVG root viewport, viewBox and
preserveAspectRatio resolution."""

from std.math import min as fmin

from rune_svg.geom import Transform
from rune_svg.svg_bytes import parse_decimal
from rune_svg.limits import CompileBudget
from rune_svg.xml_arena import XmlParseScratch, parse_into_existing
from rune_svg.xml_types import (
    MAX_ARENA_LEN,
    NODE_ELEMENT,
    NODE_TEXT,
    NO_NODE,
    NS_OTHER,
    NS_SVG,
    NS_XLINK,
    NS_XML,
    NodeId,
    XmlAttr,
    XmlNode,
    XmlStr,
    SVG_NS,
    XLINK_NS,
)


struct XmlDoc(Copyable, Movable):
    """Parsed XML document in flat source, unescaped, attrs and nodes arenas."""

    var source: String
    var unescaped: String
    var attrs: List[XmlAttr]
    var nodes: List[XmlNode]
    var root: NodeId

    def __init__(out self):
        self.source = String()
        self.unescaped = String()
        self.attrs = List[XmlAttr]()
        self.nodes = List[XmlNode]()
        self.root = 0

    @staticmethod
    def parse(input: String, mut budget: CompileBudget) raises -> XmlDoc:
        return XmlDoc._from_input(input, budget, False)

    @staticmethod
    def parse_fragment(input: String, mut budget: CompileBudget) raises -> XmlDoc:
        return XmlDoc._from_input(input, budget, True)

    @staticmethod
    def _from_input(input: String, mut budget: CompileBudget, fragment: Bool) raises -> XmlDoc:
        var doc = XmlDoc()
        var scratch = XmlParseScratch()
        doc.parse_into_reused(input, budget, fragment, scratch)
        return doc^

    def parse_into_reused(
        mut self,
        input: String,
        mut budget: CompileBudget,
        fragment: Bool,
        mut scratch: XmlParseScratch,
    ) raises:
        """Clears and reparses input into this document, reusing scratch."""
        self.clear()
        var stripped = _strip_bom(input)
        if stripped.byte_length() > MAX_ARENA_LEN:
            raise Error("SVG is too large")
        self.source = stripped
        try:
            var root = parse_into_existing(
                self.source,
                budget,
                fragment,
                self.unescaped,
                self.attrs,
                self.nodes,
                scratch,
            )
            self.root = root
        except err:
            self.clear()
            raise err^

    def clear(mut self):
        self.source = String()
        self.unescaped = String()
        self.attrs.clear()
        self.nodes.clear()
        self.root = 0

    def unwrap_single_svg_root(mut self):
        """Promotes a lone root svg element (ignoring whitespace text) to be the root."""
        var only_svg: NodeId = NO_NODE
        for cid in self.children(self.root):
            var n = self.nodes[cid]
            if n.kind == NODE_ELEMENT and n.ns == NS_SVG and self.str(n.tag) == "svg":
                if only_svg != NO_NODE:
                    return
                only_svg = cid
            elif n.kind == NODE_TEXT and self.str(n.text).strip().byte_length() == 0:
                pass
            else:
                return
        if only_svg != NO_NODE:
            self.root = only_svg
            self.nodes[only_svg].parent = NO_NODE

    def str(self, s: XmlStr) -> String:
        return s.resolve(self.source, self.unescaped)

    def element_tag(self, id: NodeId) -> Tuple[Bool, Int, String]:
        """(is_element, namespace, tag). Text nodes return (False, NS_OTHER, "")."""
        var n = self.nodes[id]
        if n.kind == NODE_ELEMENT:
            return (True, n.ns, self.str(n.tag))
        return (False, NS_OTHER, String(""))

    def is_svg_element(self, id: NodeId) -> Bool:
        var n = self.nodes[id]
        return n.kind == NODE_ELEMENT and n.ns == NS_SVG

    def attrs_of(self, id: NodeId) -> List[XmlAttr]:
        var n = self.nodes[id]
        var out = List[XmlAttr]()
        if n.kind != NODE_ELEMENT:
            return out^
        for i in range(n.attrs_start, n.attrs_start + n.attrs_len):
            out.append(self.attrs[i])
        return out^

    def attr(self, id: NodeId, name: String) -> Optional[String]:
        """Unprefixed (or SVG-namespace) attribute by local name."""
        for a in self.attrs_of(id):
            if a.ns == NS_SVG and self.str(a.local) == name:
                return self.str(a.value)
        return None

    def xml_attr(self, id: NodeId, name: String) -> Optional[String]:
        """xml:* attribute by local name."""
        for a in self.attrs_of(id):
            if a.ns == NS_XML and self.str(a.local) == name:
                return self.str(a.value)
        return None

    def href(self, id: NodeId) -> Optional[String]:
        """SVG 2 href precedence: unprefixed href first, then xlink:href."""
        var list = self.attrs_of(id)
        for a in list:
            if a.ns == NS_SVG and self.str(a.local) == "href":
                return self.str(a.value)
        for a in list:
            if a.ns == NS_XLINK and self.str(a.local) == "href":
                return self.str(a.value)
        return None

    def children(self, parent: NodeId) -> List[NodeId]:
        var out = List[NodeId]()
        var cur = self.nodes[parent].first_child
        while cur != NO_NODE:
            out.append(cur)
            cur = self.nodes[cur].next_sibling
        return out^

    def collect_text(self, root_id: NodeId, limit: Int) raises -> String:
        """Concatenated descendant text content (for style, tref and similar)."""
        var out = String()
        var stack = List[NodeId]()
        var kids = self.children(root_id)
        var i = len(kids) - 1
        while i >= 0:
            stack.append(kids[i])
            i -= 1
        while len(stack) > 0:
            var id = stack.pop()
            var n = self.nodes[id]
            if n.kind == NODE_TEXT:
                var text = self.str(n.text)
                if out.byte_length() + text.byte_length() > limit:
                    raise Error("SVG text content exceeds maximum budget")
                out += text
            else:
                var ks = self.children(id)
                var j = len(ks) - 1
                while j >= 0:
                    stack.append(ks[j])
                    j -= 1
        return out


def _byte_string(b: UInt8) -> String:
    var buf = List[UInt8]()
    buf.append(b)
    return String(unsafe_from_utf8=buf)


def _strip_bom(input: String) -> String:
    var bytes = input.as_bytes()
    if len(bytes) >= 3 and bytes[0] == 0xEF and bytes[1] == 0xBB and bytes[2] == 0xBF:
        return String(unsafe_from_utf8=bytes[3:])
    return input


# SVG viewBox rectangle with positive finite width and height.
@fieldwise_init
struct ViewBox(Copyable, ImplicitlyCopyable, Movable):
    var x: Float32
    var y: Float32
    var w: Float32
    var h: Float32


# preserveAspectRatio alignment codes (declaration order of the Rust enum).
comptime AR_NONE = 0
comptime AR_XMINYMIN = 1
comptime AR_XMIDYMIN = 2
comptime AR_XMAXYMIN = 3
comptime AR_XMINYMID = 4
comptime AR_XMIDYMID = 5
comptime AR_XMAXYMID = 6
comptime AR_XMINYMAX = 7
comptime AR_XMIDYMAX = 8
comptime AR_XMAXYMAX = 9


@fieldwise_init
struct PreserveAspectRatio(Copyable, ImplicitlyCopyable, Movable):
    var align: Int
    var slice: Bool

    @staticmethod
    def default() -> PreserveAspectRatio:
        return PreserveAspectRatio(AR_XMIDYMID, False)

    @staticmethod
    def parse(s: String) -> PreserveAspectRatio:
        var parts = _split_ascii_ws(s)
        var idx = 0
        var first = String("")
        if len(parts) > 0:
            first = parts[0]
            idx = 1
        if _eq_ignore_case(first, "defer"):
            first = String("")
            if idx < len(parts):
                first = parts[idx]
                idx += 1
        var align = AR_XMIDYMID
        if first == "none":
            align = AR_NONE
        elif first == "xMinYMin":
            align = AR_XMINYMIN
        elif first == "xMidYMin":
            align = AR_XMIDYMIN
        elif first == "xMaxYMin":
            align = AR_XMAXYMIN
        elif first == "xMinYMid":
            align = AR_XMINYMID
        elif first == "xMidYMid":
            align = AR_XMIDYMID
        elif first == "xMaxYMid":
            align = AR_XMAXYMID
        elif first == "xMinYMax":
            align = AR_XMINYMAX
        elif first == "xMidYMax":
            align = AR_XMIDYMAX
        elif first == "xMaxYMax":
            align = AR_XMAXYMAX
        var slice = idx < len(parts) and parts[idx] == "slice"
        return PreserveAspectRatio(align, slice)


def _split_ascii_ws(s: String) -> List[String]:
    var out = List[String]()
    var cur = String()
    for b in s.as_bytes():
        if b == 32 or b == 9 or b == 10 or b == 12 or b == 13:
            if cur.byte_length() > 0:
                out.append(cur)
                cur = String()
        else:
            cur += _byte_string(b)
    if cur.byte_length() > 0:
        out.append(cur)
    return out^


def _eq_ignore_case(a: String, b: String) -> Bool:
    if a.byte_length() != b.byte_length():
        return False
    for i in range(a.byte_length()):
        var x = a.as_bytes()[i]
        var y = b.as_bytes()[i]
        if 65 <= x <= 90:
            x += 32
        if 65 <= y <= 90:
            y += 32
        if x != y:
            return False
    return True


def _fin(v: Float32) -> Bool:
    return v == v and abs(v) < Float32(3.4028234663852886e38)


def view_box_transform(
    vb: ViewBox,
    dx: Float32,
    dy: Float32,
    dw: Float32,
    dh: Float32,
    par: PreserveAspectRatio,
) -> Transform:
    """Transform mapping vb into the destination rectangle honoring par."""
    if (
        not (_fin(vb.x) and _fin(vb.y) and _fin(vb.w) and _fin(vb.h))
        or not (_fin(dx) and _fin(dy) and _fin(dw) and _fin(dh))
        or vb.w <= 0.0
        or vb.h <= 0.0
        or dw <= 0.0
        or dh <= 0.0
    ):
        return Transform.identity()
    var sx = dw / vb.w
    var sy = dh / vb.h
    if not (_fin(sx) and _fin(sy)):
        return Transform.identity()
    if par.align == AR_NONE:
        var tx = dx - vb.x * sx
        var ty = dy - vb.y * sy
        if _fin(tx) and _fin(ty):
            return Transform(sx, 0.0, 0.0, sy, tx, ty)
        return Transform.identity()
    var scale = max(sx, sy) if par.slice else min(sx, sy)
    var extra_x = dw - vb.w * scale
    var extra_y = dh - vb.h * scale
    if not (_fin(scale) and _fin(extra_x) and _fin(extra_y)):
        return Transform.identity()
    var ax: Float32 = 0.0
    if par.align == AR_XMIDYMIN or par.align == AR_XMIDYMID or par.align == AR_XMIDYMAX:
        ax = 0.5
    elif par.align == AR_XMAXYMIN or par.align == AR_XMAXYMID or par.align == AR_XMAXYMAX:
        ax = 1.0
    var ay: Float32 = 0.0
    if par.align == AR_XMINYMID or par.align == AR_XMIDYMID or par.align == AR_XMAXYMID:
        ay = 0.5
    elif par.align == AR_XMINYMAX or par.align == AR_XMIDYMAX or par.align == AR_XMAXYMAX:
        ay = 1.0
    var tx = dx + extra_x * ax - vb.x * scale
    var ty = dy + extra_y * ay - vb.y * scale
    if _fin(tx) and _fin(ty):
        return Transform(scale, 0.0, 0.0, scale, tx, ty)
    return Transform.identity()


def _parse_float32(tok: String) -> Optional[Float32]:
    """Decimal float with the grammar of Rust's f32 parse (see svg_bytes.parse_decimal)."""
    var v = parse_decimal(tok)
    if not v:
        return None
    return Optional(Float32(v.value()))


def parse_view_box(s: String) -> Optional[ViewBox]:
    """Parses viewBox="x y w h"."""
    var nums = List[Float32]()
    var cur = String()
    var toks = List[String]()
    for b in s.as_bytes():
        if b == 32 or b == 9 or b == 10 or b == 12 or b == 13 or b == 44:
            if cur.byte_length() > 0:
                toks.append(cur)
                cur = String()
        else:
            cur += _byte_string(b)
    if cur.byte_length() > 0:
        toks.append(cur)
    for tok in toks:
        if len(nums) >= 4:
            return None
        var v = _parse_float32(tok)
        if not v:
            return None
        if not _fin(v.value()):
            return None
        nums.append(v.value())
    if len(nums) == 4 and nums[2] > 0.0 and nums[3] > 0.0:
        return Optional(ViewBox(nums[0], nums[1], nums[2], nums[3]))
    return None


# Length kinds.
comptime LEN_NUMBER = 0
comptime LEN_PX = 1
comptime LEN_PERCENT = 2
comptime LEN_EM = 3
comptime LEN_EX = 4


@fieldwise_init
struct Length(Copyable, ImplicitlyCopyable, Movable):
    """Parsed CSS/SVG length distinguishing unitless numbers from explicit absolute units."""

    var kind: Int
    var value: Float32

    @staticmethod
    def parse(raw: String) -> Optional[Length]:
        var s = _trim(raw)
        if s.byte_length() == 0:
            return None
        if s.as_bytes()[s.byte_length() - 1] == 37:
            var num = String(unsafe_from_utf8=s.as_bytes()[: s.byte_length() - 1])
            var v = _parse_float32(_trim(num))
            if not v:
                return None
            if not _fin(v.value()):
                return None
            return Optional(Length(LEN_PERCENT, v.value() / 100.0))
        var bytes = s.as_bytes()
        var unit_start = 0
        var i = len(bytes) - 1
        while i >= 0:
            var b = bytes[i]
            if not ((65 <= b <= 90) or (97 <= b <= 122)):
                unit_start = i + 1
                break
            i -= 1
        var num_s = String(unsafe_from_utf8=bytes[:unit_start])
        var unit = String(unsafe_from_utf8=bytes[unit_start:])
        var v = _parse_float32(_trim(num_s))
        if not v:
            return None
        if not _fin(v.value()):
            return None
        var num = v.value()
        if unit.byte_length() == 0:
            return Optional(Length(LEN_NUMBER, num))
        var lu = _to_lower(unit)
        var px: Float32
        if lu == "px":
            px = num
        elif lu == "in":
            px = num * 96.0
        elif lu == "cm":
            px = num * Float32(96.0 / 2.54)
        elif lu == "mm":
            px = num * Float32(96.0 / 25.4)
        elif lu == "pt":
            px = num * Float32(96.0 / 72.0)
        elif lu == "pc":
            px = num * 16.0
        elif lu == "em" or lu == "rem":
            return Optional(Length(LEN_EM, num))
        elif lu == "ex":
            return Optional(Length(LEN_EX, num))
        else:
            return None
        if not _fin(px):
            return None
        return Optional(Length(LEN_PX, px))

    def resolve(self, ref_len: Float32, font_size: Float32) -> Float32:
        """Resolves in userSpaceOnUse coordinates."""
        if self.kind == LEN_NUMBER or self.kind == LEN_PX:
            return self.value
        if self.kind == LEN_PERCENT:
            return self.value * ref_len
        if self.kind == LEN_EM:
            return self.value * font_size
        return self.value * font_size * 0.5

    def resolve_bbox(self, bbox_extent: Float32, font_size: Float32) -> Float32:
        """Resolves under objectBoundingBox units (unitless numbers are fractions)."""
        if self.kind == LEN_NUMBER or self.kind == LEN_PERCENT:
            return self.value * bbox_extent
        if self.kind == LEN_PX:
            return self.value
        if self.kind == LEN_EM:
            return self.value * font_size
        return self.value * font_size * 0.5


def _trim(s: String) -> String:
    var b = s.as_bytes()
    var lo = 0
    var hi = len(b)
    while lo < hi and (b[lo] == 32 or b[lo] == 9 or b[lo] == 10 or b[lo] == 12 or b[lo] == 13):
        lo += 1
    while hi > lo and (b[hi - 1] == 32 or b[hi - 1] == 9 or b[hi - 1] == 10 or b[hi - 1] == 12 or b[hi - 1] == 13):
        hi -= 1
    return String(unsafe_from_utf8=b[lo:hi])


def _to_lower(s: String) -> String:
    var out = String()
    for b in s.as_bytes():
        var c = b
        if 65 <= c <= 90:
            c += 32
        out += _byte_string(c)
    return out


@fieldwise_init
struct RootViewport(Copyable, ImplicitlyCopyable, Movable):
    var w: Float32
    var h: Float32
    var has_view_box: Bool
    var view_box: ViewBox
    var par: PreserveAspectRatio


def resolve_root_viewport(doc: XmlDoc) raises -> RootViewport:
    """Resolves root svg intrinsic CSS-pixel size and optional viewBox."""
    var tag = doc.element_tag(doc.root)
    if not (tag[0] and tag[1] == NS_SVG and tag[2] == "svg"):
        raise Error("SVG: root element is not <svg>")
    var vb = Optional[ViewBox]()
    var vb_attr = doc.attr(doc.root, "viewBox")
    if vb_attr:
        vb = parse_view_box(vb_attr.value())
    var par = PreserveAspectRatio.default()
    var par_attr = doc.attr(doc.root, "preserveAspectRatio")
    if par_attr:
        par = PreserveAspectRatio.parse(par_attr.value())
    var w_attr = _len_attr(doc, "width")
    var h_attr = _len_attr(doc, "height")
    var font_size: Float32 = 12.0

    var w_abs = _abs_len(w_attr, font_size)
    var h_abs = _abs_len(h_attr, font_size)
    var w: Float32
    var h: Float32
    if w_abs and h_abs:
        w = w_abs.value()
        h = h_abs.value()
    elif w_abs and not h_abs and vb:
        var v = vb.value()
        w = w_abs.value()
        if _is_percent(h_attr):
            h = v.h * _pct(h_attr)
        else:
            h = w * (v.h / v.w)
    elif not w_abs and h_abs and vb:
        var v = vb.value()
        h = h_abs.value()
        if _is_percent(w_attr):
            w = v.w * _pct(w_attr)
        else:
            w = h * (v.w / v.h)
    elif not w_abs and not h_abs and vb:
        var v = vb.value()
        w = v.w * _pct(w_attr)
        h = v.h * _pct(h_attr)
    elif w_abs and not h_abs and not vb:
        w = w_abs.value()
        h = 100.0 * _pct(h_attr)
    elif not w_abs and h_abs and not vb:
        w = 100.0 * _pct(w_attr)
        h = h_abs.value()
    else:
        w = 100.0 * _pct(w_attr)
        h = 100.0 * _pct(h_attr)

    if not (_fin(w) and _fin(h)) or w <= 0.0 or h <= 0.0:
        raise Error("SVG has invalid or zero dimensions")
    var out_vb = ViewBox(0.0, 0.0, 0.0, 0.0)
    if vb:
        out_vb = vb.value()
    return RootViewport(w, h, vb.__bool__(), out_vb, par)


def _len_attr(doc: XmlDoc, name: String) -> Optional[Length]:
    var raw = doc.attr(doc.root, name)
    if not raw:
        return None
    return Length.parse(raw.value())


def _abs_len(len: Optional[Length], font_size: Float32) -> Optional[Float32]:
    if not len:
        return None
    var l = len.value()
    if l.kind == LEN_NUMBER or l.kind == LEN_PX:
        return Optional(l.value)
    if l.kind == LEN_EM:
        return Optional(l.value * font_size)
    if l.kind == LEN_EX:
        return Optional(l.value * font_size * 0.5)
    return None


def _is_percent(len: Optional[Length]) -> Bool:
    return len.__bool__() and len.value().kind == LEN_PERCENT


def _pct(len: Optional[Length]) -> Float32:
    if len and len.value().kind == LEN_PERCENT:
        return len.value().value
    return 1.0
