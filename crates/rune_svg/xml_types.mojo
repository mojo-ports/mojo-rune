# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/xml/mod.rs
# (type definitions) and crates/rune-svg/src/xml/arena.rs (XmlStr).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared XML arena types: namespace kinds, interned string handles, attributes and nodes."""

comptime SVG_NS = "http://www.w3.org/2000/svg"
comptime XLINK_NS = "http://www.w3.org/1999/xlink"
comptime XML_NS = "http://www.w3.org/XML/1998/namespace"

# Index into XmlDoc.nodes; NO_NODE stands for Rust's None.
comptime NodeId = Int
comptime NO_NODE: Int = -1

# Element namespace classification.
comptime NS_SVG = 0
comptime NS_XLINK = 1
comptime NS_XML = 2
comptime NS_OTHER = 3

# XmlStr storage kinds.
comptime STR_EMPTY = 0
comptime STR_SOURCE = 1
comptime STR_UNESCAPED = 2
comptime STR_SVG_TAG = 3

# Largest offset or length the arena accepts (Rust MAX_ARENA_LEN).
comptime MAX_ARENA_LEN: Int = (1 << 31) - 1


@fieldwise_init
struct XmlStr(Copyable, ImplicitlyCopyable, Movable):
    """Offset and length handle into the document's source or unescaped string arena."""

    var kind: Int
    var off: Int
    var len: Int

    @staticmethod
    def empty() -> XmlStr:
        return XmlStr(STR_EMPTY, 0, 0)

    @staticmethod
    def svg_tag() -> XmlStr:
        return XmlStr(STR_SVG_TAG, 0, 3)

    def resolve(self, source: String, unescaped: String) -> String:
        if self.len == 0:
            return String("")
        if self.kind == STR_SVG_TAG:
            return String("svg")
        if self.kind == STR_UNESCAPED:
            return String(unsafe_from_utf8=unescaped.as_bytes()[self.off : self.off + self.len])
        return String(unsafe_from_utf8=source.as_bytes()[self.off : self.off + self.len])


@fieldwise_init
struct XmlAttr(Copyable, ImplicitlyCopyable, Movable):
    var ns: Int
    var local: XmlStr
    var value: XmlStr


comptime NODE_ELEMENT = 0
comptime NODE_TEXT = 1


@fieldwise_init
struct XmlNode(Copyable, ImplicitlyCopyable, Movable):
    """Arena node. `kind` is NODE_ELEMENT (ns, tag, attrs_start, attrs_len) or NODE_TEXT (text)."""

    var kind: Int
    var ns: Int
    var tag: XmlStr
    var text: XmlStr
    var attrs_start: Int
    var attrs_len: Int
    var parent: NodeId
    var first_child: NodeId
    var last_child: NodeId
    var prev_sibling: NodeId
    var next_sibling: NodeId

    @staticmethod
    def new(kind: Int, parent: NodeId) -> XmlNode:
        return XmlNode(
            kind,
            NS_SVG,
            XmlStr.empty(),
            XmlStr.empty(),
            0,
            0,
            parent,
            NO_NODE,
            NO_NODE,
            NO_NODE,
            NO_NODE,
        )


def classify_ns(uri: String) -> Int:
    if uri == SVG_NS:
        return NS_SVG
    if uri == XLINK_NS:
        return NS_XLINK
    if uri == XML_NS:
        return NS_XML
    return NS_OTHER
