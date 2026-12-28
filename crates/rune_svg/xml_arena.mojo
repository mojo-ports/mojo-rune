# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/xml/arena.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Flat arena construction and namespace-stack parsing for XmlDoc.

Rust keeps a pointer-identity check to decide whether an interned string lives in `source`
or `unescaped`. Here the scanner's token says which one it is (decoded or raw span), so the
resolved text is identical without the pointer check.
"""

from rune_svg.limits import CompileBudget
from rune_svg.xml_scan import (
    RawAttrBuf,
    RawAttrEntry,
    ScanFrame,
    XML_CLOSE_TAG,
    XML_OPEN_TAG,
    XML_TEXT,
    XmlScanner,
    XmlSpan,
    XmlToken,
)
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
    classify_ns,
)

comptime NSP_EMPTY = 0
comptime NSP_XLINK = 1
comptime NSP_SRC = 2


@fieldwise_init
struct NsPrefix(Copyable, ImplicitlyCopyable, Movable):
    var kind: Int
    var start: Int
    var end: Int

    def resolve(self, source: String) -> String:
        if self.kind == NSP_EMPTY:
            return String("")
        if self.kind == NSP_XLINK:
            return String("xlink")
        return String(unsafe_from_utf8=source.as_bytes()[self.start : self.end])


@fieldwise_init
struct NsEntry(Copyable, ImplicitlyCopyable, Movable):
    var prefix: NsPrefix
    var ns: Int


@fieldwise_init
struct OpenElem(Copyable, ImplicitlyCopyable, Movable):
    var id: NodeId
    var prefix: XmlStr
    var local: XmlStr
    var ns_base: Int


struct XmlParseScratch(Movable):
    """Parser stacks reused across parse_into_reused calls."""

    var frames: List[ScanFrame]
    var raw_attrs: RawAttrBuf
    var stack: List[OpenElem]
    var ns_stack: List[NsEntry]

    def __init__(out self):
        self.frames = List[ScanFrame]()
        self.raw_attrs = RawAttrBuf()
        self.stack = List[OpenElem]()
        self.ns_stack = List[NsEntry]()

    def clear(mut self):
        self.frames.clear()
        self.raw_attrs.clear()
        self.stack.clear()
        self.ns_stack.clear()


def _intern_source(span: XmlSpan) -> XmlStr:
    if span.end == span.start:
        return XmlStr.empty()
    return XmlStr(1, span.start, span.end - span.start)


def _intern_copy(mut unescaped: String, s: String) raises -> XmlStr:
    var n = s.byte_length()
    if n == 0:
        return XmlStr.empty()
    var off = unescaped.byte_length()
    if off + n > MAX_ARENA_LEN:
        raise Error("SVG is too large")
    unescaped += s
    return XmlStr(2, off, n)


def _link_child(mut nodes: List[XmlNode], parent: NodeId, child: NodeId):
    var last = nodes[parent].last_child
    if last != NO_NODE:
        nodes[last].next_sibling = child
        nodes[child].prev_sibling = last
    else:
        nodes[parent].first_child = child
    nodes[parent].last_child = child


def _lookup_ns(ns_stack: List[NsEntry], source: String, prefix: String) -> Int:
    """Returns -1 when the prefix is unbound."""
    var i = len(ns_stack) - 1
    while i >= 0:
        if ns_stack[i].prefix.resolve(source) == prefix:
            return ns_stack[i].ns
        i -= 1
    return -1


def _resolve_attrs(
    raw: RawAttrBuf,
    ns_stack: List[NsEntry],
    source: String,
    mut unescaped: String,
    mut attrs: List[XmlAttr],
) raises -> Tuple[Int, Int]:
    var start = len(attrs)
    for entry in raw.entries:
        var ap = entry.prefix.read(source)
        var al = entry.local.read(source)
        if (ap == "" and al == "xmlns") or ap == "xmlns":
            continue
        var ns: Int
        if ap == "":
            ns = NS_SVG
        elif ap == "xml":
            ns = NS_XML
        else:
            ns = _lookup_ns(ns_stack, source, ap)
            if ns < 0:
                ns = NS_OTHER
        var local = _intern_source(entry.local)
        var value: XmlStr
        if entry.decoded:
            value = _intern_copy(unescaped, entry.value(source, raw.decoded))
        else:
            value = _intern_source(entry.value_span)
        attrs.append(XmlAttr(ns, local, value))
    return (start, len(attrs) - start)


def parse_into_existing(
    source: String,
    mut budget: CompileBudget,
    fragment: Bool,
    mut unescaped: String,
    mut attrs: List[XmlAttr],
    mut nodes: List[XmlNode],
    mut scratch: XmlParseScratch,
) raises -> NodeId:
    """Parses source into the arenas; the caller clears them first.

    Rust hands the scanner's frame buffer back to the scratch for capacity reuse. That affects
    only allocation, so the frames are simply rebuilt per call here.
    """
    unescaped = String()
    attrs.clear()
    nodes.clear()
    scratch.clear()
    var frames = List[ScanFrame]()
    var scanner = XmlScanner(source, UInt(budget.max_bytes), frames^)
    var root = _parse_loop(source, budget, fragment, scanner, unescaped, attrs, nodes, scratch)
    scratch.clear()
    return root


def _parse_loop(
    source: String,
    mut budget: CompileBudget,
    fragment: Bool,
    mut scanner: XmlScanner,
    mut unescaped: String,
    mut attrs: List[XmlAttr],
    mut nodes: List[XmlNode],
    mut scratch: XmlParseScratch,
) raises -> NodeId:
    var root: NodeId = NO_NODE
    var min_stack = 0
    if fragment:
        nodes.append(XmlNode(NODE_ELEMENT, NS_SVG, XmlStr.svg_tag(), XmlStr.empty(), 0, 0, NO_NODE, NO_NODE, NO_NODE, NO_NODE, NO_NODE))
        scratch.ns_stack.append(NsEntry(NsPrefix(NSP_XLINK, 0, 0), NS_XLINK))
        scratch.stack.append(OpenElem(0, XmlStr.empty(), XmlStr.svg_tag(), 0))
        root = 0
        min_stack = 1

    while True:
        var opt = scanner.next_token_pooled(scratch.raw_attrs)
        if not opt:
            break
        var tok = opt.take()
        if tok.kind == XML_OPEN_TAG:
            var self_closing = tok.self_closing
            var limit = budget.max_xml_depth + 1 if self_closing else budget.max_xml_depth
            if len(scratch.stack) > limit:
                raise Error("SVG exceeds maximum nesting depth of " + String(budget.max_xml_depth))
            budget.charge_nodes(1)

            var ns_base = len(scratch.ns_stack)
            for entry in scratch.raw_attrs.entries:
                var ap = entry.prefix.read(source)
                var al = entry.local.read(source)
                if ap == "" and al == "xmlns":
                    var val = entry.value(source, scratch.raw_attrs.decoded)
                    scratch.ns_stack.append(NsEntry(NsPrefix(NSP_EMPTY, 0, 0), classify_ns(val)))
                elif ap == "xmlns":
                    var val = entry.value(source, scratch.raw_attrs.decoded)
                    scratch.ns_stack.append(
                        NsEntry(NsPrefix(NSP_SRC, entry.local.start, entry.local.end), classify_ns(val))
                    )

            var prefix_str = tok.prefix.read(source)
            var elem_ns: Int
            if prefix_str == "":
                elem_ns = _lookup_ns(scratch.ns_stack, source, "")
                if elem_ns < 0:
                    elem_ns = NS_SVG
            else:
                elem_ns = _lookup_ns(scratch.ns_stack, source, prefix_str)
                if elem_ns < 0:
                    elem_ns = NS_OTHER

            var attr_range = _resolve_attrs(scratch.raw_attrs, scratch.ns_stack, source, unescaped, attrs)
            var id = len(nodes)
            var tag = _intern_source(tok.local)
            var parent: NodeId = NO_NODE
            if len(scratch.stack) > 0:
                parent = scratch.stack[len(scratch.stack) - 1].id
            var node = XmlNode(
                NODE_ELEMENT, elem_ns, tag, XmlStr.empty(), attr_range[0], attr_range[1],
                parent, NO_NODE, NO_NODE, NO_NODE, NO_NODE,
            )
            nodes.append(node)
            if parent != NO_NODE:
                _link_child(nodes, parent, id)
            elif root == NO_NODE:
                root = id
            else:
                raise Error("SVG: multiple root XML elements")
            if self_closing:
                _truncate_ns(scratch.ns_stack, ns_base)
            else:
                var prefix_handle = _intern_source(tok.prefix)
                scratch.stack.append(OpenElem(id, prefix_handle, tag, ns_base))
        elif tok.kind == XML_CLOSE_TAG:
            if len(scratch.stack) <= min_stack:
                raise Error("SVG: unexpected closing XML tag")
            var top = scratch.stack.pop()
            if top.prefix.resolve(source, unescaped) != tok.prefix.read(source) or top.local.resolve(source, unescaped) != tok.local.read(source):
                raise Error("SVG: mismatched closing XML tag")
            _truncate_ns(scratch.ns_stack, top.ns_base)
        else:
            var text = tok.text(source)
            if len(scratch.stack) > 0:
                var open_id = scratch.stack[len(scratch.stack) - 1].id
                if text.byte_length() > 0:
                    budget.charge_nodes(1)
                    var id = len(nodes)
                    var handle: XmlStr
                    if tok.decoded_text:
                        handle = _intern_copy(unescaped, text)
                    else:
                        handle = _intern_source(tok.text_span)
                    nodes.append(XmlNode(NODE_TEXT, NS_SVG, XmlStr.empty(), handle, 0, 0, open_id, NO_NODE, NO_NODE, NO_NODE, NO_NODE))
                    _link_child(nodes, open_id, id)
            elif text.strip().byte_length() > 0:
                raise Error("SVG: unexpected text outside root element")

    if len(scratch.stack) != min_stack:
        raise Error("SVG: unclosed XML element")
    if root == NO_NODE:
        raise Error("SVG: empty XML document")
    return root


def _truncate_ns(mut ns_stack: List[NsEntry], n: Int):
    while len(ns_stack) > n:
        _ = ns_stack.pop()
