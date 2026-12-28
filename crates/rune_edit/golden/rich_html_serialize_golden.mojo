# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/html/serialize.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver for html_serialize.mojo: 1000 generated rich documents serialized three ways,
plus the upstream serialize.rs unit-test expectations.

The Rust twin is golden/golden_rich_html_serialize/src/main.rs. Its generator and output format
are identical, so the two stdouts must match with an empty diff.
"""

from rune_edit.html_export import Block, BlockKind
from rune_edit.html_serialize import (
    HtmlImage,
    PillImage,
    selected_html_range,
    serialize_html_range,
    to_html,
    to_html_with_images,
)
from rune_edit.marks import (
    MARK_BOLD,
    MARK_CODE,
    MARK_COLOR,
    MARK_ITALIC,
    MARK_LINK,
    MARK_PILL,
    MARK_STRIKE,
    MARK_UNDERLINE,
    Mark,
    MarkRange,
)
from rune_edit.rich_document import RichEdit
from rune_text_types.tt_direction import Flow


def next_state(s: Int) -> Int:
    return (s * 1664525 + 1013904223) & 0xFFFFFFFF


def text_tokens() -> List[String]:
    var t = List[String]()
    for s in [
        "ab", "two words", " ", "\n", "&", "<", ">", '"', "'", "é", "\t", "\n\n", "  x", "שלום", "abc", "אבג",
    ]:
        t.append(String(s))
    return t^


def link_values() -> List[String]:
    var v = List[String]()
    v.append('https://a.test/x?y=1&z="2"')
    v.append("javascript:bad()")
    v.append("#frag")
    return v^


def pill_values() -> List[String]:
    var v = List[String]()
    for s in ["p1", "p2", "x&y", "e", "p3", "ep", "zz"]:
        v.append(String(s))
    return v^


def color_values() -> List[String]:
    var v = List[String]()
    for s in ["#FF0000", "#abc", "red", "#00ff00"]:
        v.append(String(s))
    return v^


def pill_exports() -> List[PillImage]:
    var t = List[PillImage]()
    t.append(PillImage("p1", "https://i.test/p1.png", 1, ""))
    t.append(PillImage("p2", "javascript:bad()", 0, ""))
    t.append(PillImage("x&y", "a b.png", 2, 'q"x'))
    t.append(PillImage("e", "e.png", 2, ""))
    t.append(PillImage("p3", "p3.png", 0, ""))
    return t^


def esc(s: String) -> String:
    return s.replace("\n", "\\n")


def block_for(r: Int) -> Block:
    var k = r % 9
    var level = (r >> 8) % 4
    if k == 1:
        return Block(BlockKind.Bullet, level)
    if k == 2:
        return Block(BlockKind.Numbered, level)
    if k == 3:
        return Block(BlockKind.Quote, 0)
    if k == 4:
        return Block(BlockKind.Code, 0)
    if k == 5:
        return Block(BlockKind.Heading, 1 + (r >> 8) % 6)
    if k == 6:
        return Block(BlockKind.Rule, 0)
    return Block(BlockKind.Paragraph, 0)


def kind_for(r: Int) -> Int:
    var k = r % 9
    if k == 8:
        return MARK_BOLD
    return k


def fail(msg: String) raises:
    raise Error(msg)


def check_eq(name: String, got: String, want: String, mut failures: Int):
    if got != want:
        failures += 1
        print("UPSTREAM FAIL " + name)
        print("  got:  " + got)
        print("  want: " + want)


def upstream_checks() -> Int:
    """Expectations copied from serialize.rs inline tests (fast-path tests not ported here)."""
    var failures = 0

    # long_spanning_mark_survives_short_marks_and_trailing_slice
    var text = String("")
    for i in range(20):
        if i > 0:
            text += "\n"
        text += "ab"
    var marks = List[MarkRange]()
    marks.append(MarkRange(0, text.byte_length(), Mark(MARK_BOLD)))
    var expected = String("")
    for i in range(20):
        if i % 2 == 0:
            marks.append(MarkRange(i * 3, i * 3 + 1, Mark(MARK_ITALIC)))
            expected += "<p><strong><em>a</em></strong><strong>b</strong></p>"
        else:
            expected += "<p><strong>ab</strong></p>"
    var blocks = List[Block]()
    for _ in range(20):
        blocks.append(Block(BlockKind.Paragraph, 0))
    var long_edit = RichEdit.from_parts(text, marks^, blocks)
    check_eq("long to_html", to_html(long_edit), expected, failures)
    check_eq(
        "long 54..59",
        selected_html_range(long_edit, 54, 59),
        "<p><strong><em>a</em></strong><strong>b</strong></p><p><strong>ab</strong></p>",
        failures,
    )
    check_eq(
        "long 55..58",
        selected_html_range(long_edit, 55, 58),
        "<p><strong>b</strong></p><p><strong>a</strong></p>",
        failures,
    )
    check_eq(
        "long 0..5",
        selected_html_range(long_edit, 0, 5),
        "<p><strong><em>a</em></strong><strong>b</strong></p><p><strong>ab</strong></p>",
        failures,
    )

    # sweep_skips_code_and_rule_blocks_and_tracks_cursor
    var sweep_blocks = List[Block]()
    sweep_blocks.append(Block(BlockKind.Paragraph, 0))
    sweep_blocks.append(Block(BlockKind.Code, 0))
    sweep_blocks.append(Block(BlockKind.Rule, 0))
    sweep_blocks.append(Block(BlockKind.Paragraph, 0))
    var sweep_marks = List[MarkRange]()
    sweep_marks.append(MarkRange(0, 12, Mark(MARK_BOLD)))
    var sweep_want = "<p><strong>hi</strong></p><pre><code>code</code></pre><hr><p><strong>bye</strong></p>"
    var sweep_edit = RichEdit.from_parts("hi\ncode\n\nbye", sweep_marks^, sweep_blocks.copy())
    check_eq("sweep to_html", to_html(sweep_edit), sweep_want, failures)
    var raw = RichEdit.from_parts("hi\ncode\n\nbye", List[MarkRange](), sweep_blocks.copy())
    var raw_marks = List[MarkRange]()
    raw_marks.append(MarkRange(0, 12, Mark(MARK_BOLD)))
    raw.marks = raw_marks^
    check_eq("sweep raw", serialize_html_range(raw, 0, 12, List[PillImage](), False), sweep_want, failures)

    # pills_and_all_seven_canonical_mark_slots
    var pill_marks = List[MarkRange]()
    pill_marks.append(MarkRange(0, 8, Mark(MARK_LINK, "https://ex.test")))
    pill_marks.append(MarkRange(1, 7, Mark(MARK_COLOR, "#ff0000")))
    pill_marks.append(MarkRange(2, 4, Mark(MARK_PILL, "p1")))
    pill_marks.append(MarkRange(4, 6, Mark(MARK_PILL, "p2")))
    pill_marks.append(MarkRange(2, 4, Mark(MARK_BOLD)))
    pill_marks.append(MarkRange(5, 6, Mark(MARK_ITALIC)))
    var pill_blocks = List[Block]()
    pill_blocks.append(Block(BlockKind.Paragraph, 0))
    var pill_edit = RichEdit.from_parts("x @a@b y", pill_marks^, pill_blocks.copy())
    var pill_table = List[PillImage]()
    pill_table.append(PillImage("p1", "a.png", 1, ""))
    var pill_want = (
        '<p><a href="https://ex.test">x</a>'
        + '<a href="https://ex.test"><span style="color:#ff0000"> </span></a>'
        + '<a href="https://ex.test"><span style="color:#ff0000"><strong><img src="a.png" alt="@a"></strong></span></a>'
        + '<span data-pill="p2"><a href="https://ex.test"><span style="color:#ff0000">@</span></a>'
        + '<a href="https://ex.test"><span style="color:#ff0000"><em>b</em></span></a></span>'
        + '<a href="https://ex.test"><span style="color:#ff0000"> </span></a>'
        + '<a href="https://ex.test">y</a></p>'
    )
    check_eq("pills images", to_html_with_images(pill_edit, pill_table), pill_want, failures)

    var all_marks = List[MarkRange]()
    all_marks.append(MarkRange(0, 1, Mark(MARK_CODE)))
    all_marks.append(MarkRange(0, 1, Mark(MARK_STRIKE)))
    all_marks.append(MarkRange(0, 1, Mark(MARK_UNDERLINE)))
    all_marks.append(MarkRange(0, 1, Mark(MARK_ITALIC)))
    all_marks.append(MarkRange(0, 1, Mark(MARK_BOLD)))
    all_marks.append(MarkRange(0, 1, Mark(MARK_COLOR, "#112233")))
    all_marks.append(MarkRange(0, 1, Mark(MARK_LINK, "https://ex.test")))
    var all_edit = RichEdit.from_parts("z", all_marks^, pill_blocks.copy())
    check_eq(
        "all seven",
        to_html(all_edit),
        '<p><a href="https://ex.test"><span style="color:#112233"><strong><em><u><s><code>z</code></s></u></em></strong></span></a></p>',
        failures,
    )

    # duplicate_order_and_empty_marks_preserve_unnormalized_output
    var dup = RichEdit("ab")
    var dup_marks = List[MarkRange]()
    dup_marks.append(MarkRange(0, 2, Mark(MARK_LINK, "https://a.test")))
    dup_marks.append(MarkRange(0, 2, Mark(MARK_LINK, "https://b.test")))
    dup_marks.append(MarkRange(0, 2, Mark(MARK_BOLD)))
    dup_marks.append(MarkRange(1, 1, Mark(MARK_ITALIC)))
    dup.marks = dup_marks^
    check_eq(
        "dup order",
        serialize_html_range(dup, 0, 2, List[PillImage](), False),
        '<p><a href="https://a.test"><a href="https://b.test"><strong>a</strong></a></a><a href="https://a.test"><a href="https://b.test"><strong>b</strong></a></a></p>',
        failures,
    )

    var empty_pill = RichEdit("ab")
    var ep_marks = List[MarkRange]()
    ep_marks.append(MarkRange(0, 0, Mark(MARK_BOLD)))
    ep_marks.append(MarkRange(0, 0, Mark(MARK_PILL, "ep")))
    ep_marks.append(MarkRange(0, 2, Mark(MARK_ITALIC)))
    ep_marks.append(MarkRange(2, 2, Mark(MARK_PILL, "ep2")))
    empty_pill.marks = ep_marks^
    var ep_table = List[PillImage]()
    ep_table.append(PillImage("ep", "ep.png", 0, ""))
    ep_table.append(PillImage("ep2", "ep2.png", 0, ""))
    check_eq(
        "empty pills",
        serialize_html_range(empty_pill, 0, 2, ep_table, True),
        '<p><strong><em><img src="ep.png"></em></strong><em>ab</em><em><img src="ep2.png"></em></p>',
        failures,
    )
    # rtl_ltr_inheritance_forced_dir_and_separators (literal assertions; the reference-compare
    # assertions need the Rust reference serializer and are not ported).
    var hebrew = "\u05e9\u05dc\u05d5\u05dd"
    var mixed_text = "123\n456\n" + hebrew + "\nhello\n\u0645\u0631\u062d\u0628\u0627\n789"
    var mixed_blocks = List[Block]()
    mixed_blocks.append(Block(BlockKind.Paragraph, 0))
    mixed_blocks.append(Block(BlockKind.Code, 0))
    mixed_blocks.append(Block(BlockKind.Code, 0))
    mixed_blocks.append(Block(BlockKind.Paragraph, 0))
    mixed_blocks.append(Block(BlockKind.Paragraph, 0))
    mixed_blocks.append(Block(BlockKind.Paragraph, 0))
    var mixed = RichEdit.from_parts(mixed_text, List[MarkRange](), mixed_blocks.copy())
    var code_only = RichEdit.from_parts(hebrew, List[MarkRange](), [Block(BlockKind.Code, 0)])
    check_eq(
        "code only rtl",
        to_html(code_only),
        "<pre><code>" + hebrew + "</code></pre>",
        failures,
    )
    var rule_blocks = List[Block]()
    rule_blocks.append(Block(BlockKind.Paragraph, 0))
    rule_blocks.append(Block(BlockKind.Code, 0))
    rule_blocks.append(Block(BlockKind.Rule, 0))
    var rule_rtl = RichEdit.from_parts(hebrew + "\n123\n", List[MarkRange](), rule_blocks)
    check_eq(
        "rule rtl inherit",
        selected_html_range(rule_rtl, 9, rule_rtl.text.byte_length()),
        '<pre dir="ltr"><code>123</code></pre><hr>',
        failures,
    )
    var partial = RichEdit(hebrew + " hello")
    check_eq(
        "partial rtl inherit",
        selected_html_range(partial, 9, partial.text.byte_length()),
        '<p dir="rtl">hello</p>',
        failures,
    )
    var ltr_forced = to_html(mixed, Optional[Flow](Flow.Ltr))
    if ltr_forced.find("dir=").or_else(-1) >= 0:
        failures += 1
        print("UPSTREAM FAIL forced ltr: " + ltr_forced)
    var code_blocks = List[Block]()
    code_blocks.append(Block(BlockKind.Code, 0))
    code_blocks.append(Block(BlockKind.Code, 0))
    var forced_code = RichEdit.from_parts("abc\ndef", List[MarkRange](), code_blocks)
    check_eq(
        "forced rtl code",
        to_html(forced_code, Optional[Flow](Flow.Rtl)),
        "<pre><code>abc\ndef</code></pre>",
        failures,
    )
    var sep = RichEdit("a\rb\u2029c\nd")
    check_eq("separators", to_html(sep), "<p>a\rb\u2029c</p><p>d</p>", failures)

    # styled_empty / styled_trail (trailing_newline_boundaries)
    var quote_only = List[Block]()
    quote_only.append(Block(BlockKind.Quote, 0))
    var styled_empty = RichEdit.from_parts("", List[MarkRange](), quote_only.copy())
    check_eq(
        "styled empty",
        serialize_html_range(styled_empty, 0, 0, List[PillImage](), False),
        "<blockquote></blockquote>",
        failures,
    )
    check_eq("styled empty selection", selected_html_range(styled_empty, 0, 0), "", failures)
    var trail_blocks = List[Block]()
    trail_blocks.append(Block(BlockKind.Paragraph, 0))
    trail_blocks.append(Block(BlockKind.Quote, 0))
    var styled_trail = RichEdit.from_parts("a\n", List[MarkRange](), trail_blocks)
    check_eq(
        "styled trail",
        serialize_html_range(styled_trail, 2, 2, List[PillImage](), False),
        "<blockquote></blockquote>",
        failures,
    )
    return failures


def main() raises:
    # Upstream expectations are hard checks: any mismatch aborts before the golden lines print.
    var failures = upstream_checks()
    if failures > 0:
        raise Error("upstream serialize expectations failed: " + String(failures))

    var tokens = text_tokens()
    var links = link_values()
    var pills = pill_values()
    var colors = color_values()
    var exports = pill_exports()
    var state = 1357
    for case_id in range(1000):
        # Text: tokens, with the byte offset before each token recorded as a candidate boundary.
        state = next_state(state)
        var ntok = 1 + ((state >> 16) % 20)
        var text = String("")
        var bounds = List[Int]()
        for _ in range(ntok):
            state = next_state(state)
            bounds.append(text.byte_length())
            text += tokens[(state >> 16) % len(tokens)]
        bounds.append(text.byte_length())
        # Blocks: one per LF-delimited line.
        var nlines = 1
        for b in text.as_bytes():
            if b == 10:
                nlines += 1
        var blocks = List[Block]()
        for _ in range(nlines):
            state = next_state(state)
            blocks.append(block_for(state >> 16))
        # Marks: range endpoints are token boundaries, so every range is on a char boundary.
        state = next_state(state)
        var nmarks = (state >> 16) % 6
        var marks = List[MarkRange]()
        for _ in range(nmarks):
            state = next_state(state)
            var a = bounds[(state >> 16) % len(bounds)]
            state = next_state(state)
            var b = bounds[(state >> 16) % len(bounds)]
            state = next_state(state)
            var kind = kind_for(state >> 16)
            var lo = min(a, b)
            var hi = max(a, b)
            if kind == MARK_LINK:
                state = next_state(state)
                marks.append(MarkRange(lo, hi, Mark(kind, links[(state >> 16) % len(links)])))
            elif kind == MARK_PILL:
                state = next_state(state)
                marks.append(MarkRange(lo, hi, Mark(kind, pills[(state >> 16) % len(pills)])))
            elif kind == MARK_COLOR:
                state = next_state(state)
                marks.append(MarkRange(lo, hi, Mark(kind, colors[(state >> 16) % len(colors)])))
            else:
                marks.append(MarkRange(lo, hi, Mark(kind)))
        var edit = RichEdit.from_parts(text, marks^, blocks)
        var html_plain = to_html(edit)
        var html_images = to_html_with_images(edit, exports)
        state = next_state(state)
        var ra = (state >> 16) % (edit.text.byte_length() + 1)
        state = next_state(state)
        var rb = (state >> 16) % (edit.text.byte_length() + 1)
        var sel = selected_html_range(edit, ra, rb)
        print(
            String(case_id) + " " + esc(html_plain) + " | " + esc(html_images) + " | " + esc(sel)
        )
