# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-markdown/src/event.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Stable text dump of event streams (used for golden comparison against the Rust crate)."""

from rune_markdown.md_types import (
    Alignment,
    Event,
    EventKind,
    LinkType,
    ReferenceDefinitions,
    TagKind,
)


def esc(s: String) -> String:
    var o = String('"')
    var hex = "0123456789abcdef".as_bytes()
    for b in s.as_bytes():
        if b >= 0x20 and b < 0x7F and b != 92 and b != 34:
            o.append(Codepoint(unsafe_unchecked_codepoint=UInt32(b)))
        else:
            o += "\\x"
            o.append(Codepoint(unsafe_unchecked_codepoint=UInt32(hex[Int(b >> 4)])))
            o.append(Codepoint(unsafe_unchecked_codepoint=UInt32(hex[Int(b & 15)])))
    o += '"'
    return o^


def link_type_name(t: LinkType) -> String:
    if t == LinkType.Inline:
        return "Inline"
    if t == LinkType.Reference:
        return "Reference"
    if t == LinkType.ReferenceUnknown:
        return "ReferenceUnknown"
    if t == LinkType.Collapsed:
        return "Collapsed"
    if t == LinkType.CollapsedUnknown:
        return "CollapsedUnknown"
    if t == LinkType.Shortcut:
        return "Shortcut"
    if t == LinkType.ShortcutUnknown:
        return "ShortcutUnknown"
    if t == LinkType.Autolink:
        return "Autolink"
    return "Email"


def tag_name(t: TagKind) -> String:
    if t == TagKind.Paragraph:
        return "Paragraph"
    if t == TagKind.Heading:
        return "Heading"
    if t == TagKind.BlockQuote:
        return "BlockQuote"
    if t == TagKind.CodeBlock:
        return "CodeBlock"
    if t == TagKind.HtmlBlock:
        return "HtmlBlock"
    if t == TagKind.List:
        return "List"
    if t == TagKind.Item:
        return "Item"
    if t == TagKind.FootnoteDefinition:
        return "FootnoteDefinition"
    if t == TagKind.Table:
        return "Table"
    if t == TagKind.TableHead:
        return "TableHead"
    if t == TagKind.TableRow:
        return "TableRow"
    if t == TagKind.TableCell:
        return "TableCell"
    if t == TagKind.Emphasis:
        return "Emphasis"
    if t == TagKind.Strong:
        return "Strong"
    if t == TagKind.Strikethrough:
        return "Strikethrough"
    if t == TagKind.Link:
        return "Link"
    return "Image"


def dump_event(e: Event) -> String:
    var s: String
    var k = e.kind
    if k == EventKind.Start:
        s = "S " + tag_name(e.tag)
        if e.tag == TagKind.Heading:
            s += " " + String(e.level) + " id=" + (esc(e.text) if e.flag else String("-"))
            s += " classes=["
            for i in range(len(e.classes)):
                if i > 0:
                    s += ","
                s += esc(e.classes[i])
            s += "] attrs=["
            for i in range(len(e.attr_keys)):
                if i > 0:
                    s += ","
                s += esc(e.attr_keys[i]) + "=" + (esc(e.attr_vals[i]) if e.attr_has[i] else String("-"))
            s += "]"
        elif e.tag == TagKind.BlockQuote:
            s += " " + String(e.bq)
        elif e.tag == TagKind.CodeBlock:
            if e.flag:
                s += " fenced " + esc(e.text)
            else:
                s += " indented"
        elif e.tag == TagKind.List:
            if e.flag:
                s += " " + String(e.level)
            else:
                s += " -"
        elif e.tag == TagKind.FootnoteDefinition:
            s += " " + esc(e.text)
        elif e.tag == TagKind.Table:
            s += " "
            for i in range(len(e.aligns)):
                var a = e.aligns[i]
                if a == Alignment.Unset:
                    s += "N"
                elif a == Alignment.Left:
                    s += "L"
                elif a == Alignment.Center:
                    s += "C"
                else:
                    s += "R"
        elif e.tag == TagKind.Link or e.tag == TagKind.Image:
            s += " " + link_type_name(e.link_type) + " " + esc(e.text) + " " + esc(e.title) + " " + esc(e.id)
    elif k == EventKind.End:
        s = "E " + tag_name(e.tag)
        if e.tag == TagKind.Heading:
            s += " " + String(e.level)
        elif e.tag == TagKind.BlockQuote:
            s += " " + String(e.bq)
        elif e.tag == TagKind.List:
            s += " " + (String("1") if e.flag else String("0"))
    elif k == EventKind.Text:
        s = "T " + esc(e.text)
    elif k == EventKind.Code:
        s = "C " + esc(e.text)
    elif k == EventKind.InlineMath:
        s = "IM " + esc(e.text)
    elif k == EventKind.DisplayMath:
        s = "DM " + esc(e.text)
    elif k == EventKind.Html:
        s = "H " + esc(e.text)
    elif k == EventKind.InlineHtml:
        s = "IH " + esc(e.text)
    elif k == EventKind.FootnoteReference:
        s = "FR " + esc(e.text)
    elif k == EventKind.SoftBreak:
        s = "SB"
    elif k == EventKind.HardBreak:
        s = "HB"
    elif k == EventKind.Rule:
        s = "R"
    else:
        s = "TL " + (String("true") if e.flag else String("false"))
    s += " @" + String(e.start) + ".." + String(e.end) + "\n"
    return s^


def dump_events(events: List[Event]) -> String:
    var s = String()
    for i in range(len(events)):
        s += dump_event(events[i])
    return s^


def dump_refs(refs: ReferenceDefinitions) -> String:
    var s = String()
    var keys = refs.sorted_keys()
    for i in range(len(keys)):
        var idx = refs.get_normalized(keys[i]).value()
        ref d = refs.defs[idx]
        s += "REF " + esc(keys[i]) + " " + esc(d.dest) + " " + (esc(d.title) if d.has_title else String("-"))
        s += " @" + String(d.span_start) + ".." + String(d.span_end) + "\n"
    return s^
