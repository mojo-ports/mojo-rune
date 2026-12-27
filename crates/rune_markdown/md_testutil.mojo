# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-markdown/tests/*.rs (helpers)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared helpers for the ported `rune-markdown` tests."""

from std.testing import assert_equal, assert_true

from rune_markdown.md_parser import ParseResult, parse_ext, parse_inline_only
from rune_markdown.md_types import Event, EventKind, LinkType, MAX_NESTING_DEPTH, Options, TagKind
from rune_markdown.md_util import push_cp, sub, to_bytes


def u(cp: Int) -> String:
    var s = String()
    push_cp(s, UInt32(cp))
    return s^


def rep(s: String, n: Int) -> String:
    var out = String()
    for _ in range(n):
        out += s
    return out^


def validate(src: String, events: List[Event]) raises:
    """The `parse_checked` assertions: ranges in bounds, on char boundaries, tags balanced."""
    var b = to_bytes(src)
    var n = len(b)
    var stack = List[TagKind]()
    for i in range(len(events)):
        ref e = events[i]
        assert_true(e.start <= e.end and e.end <= n, "out-of-bounds range")
        if e.start < n:
            assert_true((b[e.start] & 0xC0) != 0x80, "range start not on a char boundary")
        if e.end < n:
            assert_true((b[e.end] & 0xC0) != 0x80, "range end not on a char boundary")
        if e.kind == EventKind.Start:
            stack.append(e.tag)
        elif e.kind == EventKind.End:
            assert_true(len(stack) > 0, "End without Start")
            assert_true(stack.pop() == e.tag, "mismatched End")
    assert_equal(len(stack), 0)


def checked(src: String, bits: Int, depth: Int = MAX_NESTING_DEPTH) raises -> List[Event]:
    var r = parse_ext(src, Options(bits), depth)
    validate(src, r.events)
    return r.events.copy()


def checked_inline(src: String, bits: Int) raises -> List[Event]:
    var ev = parse_inline_only(src, Options(bits))
    validate(src, ev)
    return ev^


def count_start(events: List[Event], tag: TagKind) -> Int:
    var n = 0
    for i in range(len(events)):
        if events[i].kind == EventKind.Start and events[i].tag == tag:
            n += 1
    return n


def has_start(events: List[Event], tag: TagKind) -> Bool:
    return count_start(events, tag) > 0


def count_kind(events: List[Event], kind: EventKind) -> Int:
    var n = 0
    for i in range(len(events)):
        if events[i].kind == kind:
            n += 1
    return n


def texts(events: List[Event], kind: EventKind) -> List[String]:
    var out = List[String]()
    for i in range(len(events)):
        if events[i].kind == kind:
            out.append(events[i].text)
    return out^


def has_text(events: List[Event], kind: EventKind, text: String) -> Bool:
    for i in range(len(events)):
        if events[i].kind == kind and events[i].text == text:
            return True
    return False


def all_text(events: List[Event]) -> String:
    var s = String()
    for i in range(len(events)):
        if events[i].kind == EventKind.Text:
            s += events[i].text
    return s^


def link_dests(events: List[Event], lt: LinkType) -> List[String]:
    var out = List[String]()
    for i in range(len(events)):
        if events[i].kind == EventKind.Start and events[i].tag == TagKind.Link and events[i].link_type == lt:
            out.append(events[i].text)
    return out^


def expect_list(got: List[String], want: List[String], what: String = "") raises:
    var ok = len(got) == len(want)
    if ok:
        for i in range(len(got)):
            if got[i] != want[i]:
                ok = False
    if not ok:
        var g = String("[")
        for i in range(len(got)):
            g += "<" + got[i] + ">"
        var w = String("[")
        for i in range(len(want)):
            w += "<" + want[i] + ">"
        raise Error("list mismatch " + what + ": got " + g + "] want " + w + "]")


def slice_of(src: String, start: Int, end: Int) -> String:
    return sub(to_bytes(src), start, end)


def parse(src: String, bits: Int, depth: Int = MAX_NESTING_DEPTH) -> ParseResult:
    return parse_ext(src, Options(bits), depth)


def kind_name(k: EventKind) -> String:
    if k == EventKind.Start:
        return "Start"
    if k == EventKind.End:
        return "End"
    if k == EventKind.Text:
        return "Text"
    if k == EventKind.Code:
        return "Code"
    if k == EventKind.InlineMath:
        return "InlineMath"
    if k == EventKind.DisplayMath:
        return "DisplayMath"
    if k == EventKind.Html:
        return "Html"
    if k == EventKind.InlineHtml:
        return "InlineHtml"
    if k == EventKind.FootnoteReference:
        return "FootnoteReference"
    if k == EventKind.SoftBreak:
        return "SoftBreak"
    if k == EventKind.HardBreak:
        return "HardBreak"
    if k == EventKind.Rule:
        return "Rule"
    return "TaskListMarker"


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


def sig(e: Event) -> String:
    """Compact one-line form `Kind[:Tag][:text]@start..end` used to compare event lists."""
    var s = kind_name(e.kind)
    if e.kind == EventKind.Start or e.kind == EventKind.End:
        s += ":" + tag_name(e.tag)
    if e.kind == EventKind.Text or e.kind == EventKind.Code or e.kind == EventKind.InlineMath or e.kind == EventKind.DisplayMath or e.kind == EventKind.Html or e.kind == EventKind.InlineHtml or e.kind == EventKind.FootnoteReference:
        s += ":" + e.text
    return s + "@" + String(e.start) + ".." + String(e.end)


def sigs(events: List[Event]) -> List[String]:
    var out = List[String]()
    for i in range(len(events)):
        out.append(sig(events[i]))
    return out^


def sigs_nopos(events: List[Event]) -> List[String]:
    """Like `sigs` but without ranges."""
    var out = List[String]()
    for i in range(len(events)):
        var s = sig(events[i])
        var at = s.rfind("@")
        out.append(String(s[byte = 0:at]))
    return out^
