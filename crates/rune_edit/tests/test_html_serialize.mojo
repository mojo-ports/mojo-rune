# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/html/serialize_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Part 46.7 test file (rtl_ltr_inheritance, nested_lists_soft_breaks..., randomized_ranges...,
# swar_escape_decode... escape part). Not ported, with reasons:
# - scratch_stats, rest_epoch, hooks_registered, assert_clean_and_capped and the scratch capacity
#   asserts in randomized_ranges...: the port has no thread-local serialize scratch, so there are no
#   pooled vector capacities or rest/trim hooks to check. Output values are still checked.
# - tls_pool_fresh_thread_bypass, tls_pool_hooks_and_reentrancy, tls_pool_panic_clears_and_returns_slot:
#   thread-local pools, fresh threads, re-entrancy and panic unwinding. Mojo has no threads or
#   unwinding in this port.
# - swar_escape_decode...: the decode_entities_cow assertions use the private `_decode` of
#   html_parse.mojo, so they are not reachable from here (its behaviour is covered by the parse
#   golden). The find_byte SWAR assertions test a Rust word helper that has no Mojo counterpart in
#   rune_edit. The escape_html / escape_html_attr assertions are ported.
# - force_dir / clear_dir: the Mojo port has no TextEdit direction field yet, so forced_dir is
#   passed as an argument (see the note at the top of html_serialize.mojo). The Rust
#   `ref_serialize_plain` used the Rust `paragraphs()` API; `_ref_lines` below rebuilds the same
#   lines from an LF split and applies the same selection and direction rules.
from std.testing import TestSuite, assert_equal, assert_true
from rune_edit.html_export import Block, BlockKind, escape_html, escape_html_attr
from rune_edit.html_serialize import PillImage, selected_html_range, serialize_html_range, to_html
from rune_edit.marks import MARK_BOLD, MARK_CODE, MARK_COLOR, MARK_ITALIC, MARK_LINK, MARK_PILL, MARK_STRIKE, MARK_UNDERLINE, Mark, MarkRange
from rune_edit.rich_document import RichEdit
from rune_text_types.tt_direction import Direction, Flow


struct _RefLine(Copyable):
    var index: Int
    var start: Int
    var end: Int
    var block: Block
    var soft: Bool

    def __init__(out self, index: Int, start: Int, end: Int, block: Block, soft: Bool):
        self.index = index
        self.start = start
        self.end = end
        self.block = block
        self.soft = soft


def _flow(code: Int) -> Optional[Flow]:
    """0 = no forced direction, 1 = LTR, 2 = RTL."""
    if code == 1:
        return Optional[Flow](Flow.Ltr)
    if code == 2:
        return Optional[Flow](Flow.Rtl)
    return Optional[Flow]()


def _dir_code(text: String) -> Int:
    var d = Direction.of(text)
    if not d:
        return 0
    return 2 if d.value() == Direction.Rtl else 1


def _ser(edit: RichEdit, start: Int, end: Int, code: Int) -> String:
    return serialize_html_range(edit, start, end, List[PillImage](), False, _flow(code))


def _sel(edit: RichEdit, start: Int, end: Int, code: Int) -> String:
    return selected_html_range(edit, start, end, _flow(code))


def _html(edit: RichEdit, code: Int) -> String:
    return to_html(edit, _flow(code))


def _ref_lines(edit: RichEdit) -> List[_RefLine]:
    """Rust paragraphs(): one line per LF-delimited piece of text."""
    var bytes = edit.text.as_bytes()
    var n = len(bytes)
    var blocks = edit.blocks_dense()
    var out = List[_RefLine]()
    var ls = 0
    var idx = 0
    while True:
        var le = ls
        while le < n and bytes[le] != 10:
            le += 1
        var blk = Block(BlockKind.Paragraph, 0)
        if idx < len(blocks):
            blk = blocks[idx]
        var soft = False
        for s in edit.soft_breaks:
            if s == idx:
                soft = True
        out.append(_RefLine(idx, ls, le, blk, soft))
        if le == n:
            break
        ls = le + 1
        idx += 1
    return out^


def _ref_esc(s: String, attr: Bool) -> String:
    var out = String("")
    for c in s.codepoint_slices():
        var ch = String(c)
        if ch == "&":
            out += "&amp;"
        elif ch == "<":
            out += "&lt;"
        elif ch == ">":
            out += "&gt;"
        elif ch == "\"":
            out += "&quot;"
        elif attr and ch == "'":
            out += "&#39;"
        elif attr and ch == "\x00":
            pass
        elif attr and ch == "\t":
            out += "&#9;"
        elif attr and ch == "\r":
            out += "&#13;"
        elif attr and ch == "\n":
            out += "&#10;"
        else:
            out += ch
    return out^


def _ref_emit(
    edit: RichEdit,
    paras: List[_RefLine],
    dirs: List[String],
    mut i: Int,
    tag: String,
    blk: Block,
    mut out: String,
):
    out += "<" + tag + dirs[i] + ">"
    out += _ref_esc(String(edit.text[byte = paras[i].start : paras[i].end]), False)
    i += 1
    while i < len(paras) and paras[i].soft and paras[i].block == blk:
        out += "<br>"
        out += _ref_esc(String(edit.text[byte = paras[i].start : paras[i].end]), False)
        i += 1
    out += "</" + tag + ">"


def _ref(edit: RichEdit, range_start: Int, range_end: Int, code: Int) -> String:
    """Rust ref_serialize_plain: independent reference for serialize_html_range."""
    var n = edit.text.byte_length()
    var start = min(range_start, n)
    var end = max(min(range_end, n), start)
    if start == end and edit.blocks.is_empty():
        return String("")
    var all = _ref_lines(edit)
    var paras = List[_RefLine]()
    for p in all:
        var p_end_nl = p.end + 1 if p.end < n else p.end
        if p.start <= end and p_end_nl >= start:
            var ss = max(p.start, start)
            var se = min(p.end, end)
            if ss <= se and (ss < se or start == end or (p.start >= start and p.end <= end)):
                paras.append(_RefLine(p.index, ss, se, p.block, p.soft and p.start > start))
    if len(paras) == 0:
        return String("")
    var last_idx = paras[len(paras) - 1].index
    var shown = List[Int]()
    var last = 0
    for i in range(min(last_idx + 1, len(all))):
        var line = all[i].copy()
        var c = code if code != 0 else _dir_code(String(edit.text[byte = line.start : line.end]))
        if c == 0:
            c = last
        last = c
        shown.append(c)
    var rtl = False
    for p in paras:
        var at = shown[p.index] if p.index < len(shown) else 0
        if p.block.kind != BlockKind.Code and at == 2:
            rtl = True
    var dirs = List[String]()
    for p in paras:
        var at = shown[p.index] if p.index < len(shown) else 0
        var s = String("")
        if rtl:
            if p.block.kind == BlockKind.Code or at == 1:
                s = " dir=\"ltr\""
            elif at == 2:
                s = " dir=\"rtl\""
        dirs.append(s)
    var out = String("")
    var i = 0
    var np = len(paras)
    while i < np:
        var blk = paras[i].block
        if blk.kind == BlockKind.Code:
            out += "<pre" + dirs[i] + "><code>"
            var first = True
            while i < np and paras[i].block.kind == BlockKind.Code:
                if not first:
                    out += "\n"
                first = False
                out += _ref_esc(String(edit.text[byte = paras[i].start : paras[i].end]), False)
                i += 1
            out += "</code></pre>"
        elif blk.kind == BlockKind.Bullet or blk.kind == BlockKind.Numbered:
            var open = List[Int]()
            while i < np and (paras[i].block.kind == BlockKind.Bullet or paras[i].block.kind == BlockKind.Numbered):
                var b = paras[i].block
                var k = 0 if b.kind == BlockKind.Bullet else 1
                var td = b.level + 1
                while len(open) > td:
                    out += "</ul>" if open.pop() == 0 else "</ol>"
                if len(open) == td and open[len(open) - 1] != k:
                    out += "</ul>" if open.pop() == 0 else "</ol>"
                while len(open) < td:
                    var nk = k
                    if len(open) + 1 != td and len(open) > 0:
                        nk = open[len(open) - 1]
                    out += "<ul" if nk == 0 else "<ol"
                    out += dirs[i] + ">"
                    open.append(nk)
                _ref_emit(edit, paras, dirs, i, "li", b, out)
            while len(open) > 0:
                out += "</ul>" if open.pop() == 0 else "</ol>"
        elif blk.kind == BlockKind.Quote:
            _ref_emit(edit, paras, dirs, i, "blockquote", blk, out)
        elif blk.kind == BlockKind.Heading:
            var lv = min(max(blk.level, 1), 6)
            _ref_emit(edit, paras, dirs, i, "h" + String(lv), blk, out)
        elif blk.kind == BlockKind.Rule:
            out += "<hr>"
            i += 1
        else:
            _ref_emit(edit, paras, dirs, i, "p", Block(BlockKind.Paragraph, 0), out)
    return out^


def _xorshift(mut state: UInt64) -> UInt64:
    var x = state
    x ^= x << 13
    x ^= x >> 7
    x ^= x << 17
    state = x
    return x


def test_rtl_ltr_inheritance_forced_dir_and_separators() raises:
    var blocks: List[Block] = [
        Block(BlockKind.Paragraph, 0),
        Block(BlockKind.Code, 0),
        Block(BlockKind.Code, 0),
        Block(BlockKind.Paragraph, 0),
        Block(BlockKind.Paragraph, 0),
        Block(BlockKind.Paragraph, 0),
    ]
    var mixed = RichEdit.from_parts(
        "123\n456\nשלום\nhello\nمرحبا\n789", List[MarkRange](), blocks
    )
    var n = mixed.text.byte_length()
    assert_equal(_html(mixed, 0), _ref(mixed, 0, n, 0))
    var ps = _ref_lines(mixed)
    assert_equal(
        _sel(mixed, ps[0].start, ps[3].end, 0),
        _ref(mixed, ps[0].start, ps[3].end, 0),
    )
    # Code-only RTL never sets `rtl = true` or emits `dir=`.
    var code_blocks: List[Block] = [Block(BlockKind.Code, 0)]
    var code_only = RichEdit.from_parts("שלום", List[MarkRange](), code_blocks)
    assert_equal(_html(code_only, 0), "<pre><code>שלום</code></pre>")
    # A Rule inheriting RTL flips `rtl = true` for the adjacent code block.
    var rule_blocks: List[Block] = [
        Block(BlockKind.Paragraph, 0), Block(BlockKind.Code, 0), Block(BlockKind.Rule, 0)
    ]
    var rule_rtl = RichEdit.from_parts("שלום\n123\n", List[MarkRange](), rule_blocks)
    var rp = _ref_lines(rule_rtl)
    assert_equal(
        _sel(rule_rtl, rp[1].start, rule_rtl.text.byte_length(), 0),
        "<pre dir=\"ltr\"><code>123</code></pre><hr>",
    )
    # Selection starting after the leading RTL word still inherits the full-line direction.
    var partial = RichEdit("שלום hello")
    var rtl_len = String("שלום ").byte_length()
    assert_equal(_sel(partial, rtl_len, partial.text.byte_length(), 0), "<p dir=\"rtl\">hello</p>")
    # forced direction overrides natural direction; no forced direction restores it.
    var html_ltr = _html(mixed, 1)
    assert_true("dir=" not in html_ltr)
    assert_equal(_html(mixed, 2), _ref(mixed, 0, n, 2))
    var forced_blocks: List[Block] = [Block(BlockKind.Code, 0), Block(BlockKind.Code, 0)]
    var forced_code = RichEdit.from_parts("abc\ndef", List[MarkRange](), forced_blocks)
    assert_equal(_html(forced_code, 2), "<pre><code>abc\ndef</code></pre>")
    assert_equal(_html(mixed, 0), _ref(mixed, 0, n, 0))
    # Only `\n` splits paragraphs; `\r` and U+2029 stay inside one paragraph.
    var sep = RichEdit("a\rb\u2029c\nd")
    assert_equal(_html(sep, 0), "<p>a\rb\u2029c</p><p>d</p>")


def test_nested_lists_soft_breaks_empty_and_trailing_newline_boundaries() raises:
    var list_blocks: List[Block] = [
        Block(BlockKind.Bullet, 0),
        Block(BlockKind.Bullet, 2),
        Block(BlockKind.Numbered, 2),
        Block(BlockKind.Numbered, 0),
        Block(BlockKind.Paragraph, 0),
        Block(BlockKind.Quote, 0),
        Block(BlockKind.Quote, 0),
        Block(BlockKind.Numbered, 1),
        Block(BlockKind.Bullet, 0),
    ]
    var soft_list: List[Int] = [1, 6]
    var list = RichEdit.from_parts("a\nb\nc\nd\ne\nf\ng\nh\ni", List[MarkRange](), list_blocks)
    list.set_soft_breaks(soft_list)
    var n = list.text.byte_length()
    assert_equal(_html(list, 0), _ref(list, 0, n, 0))
    for start in range(n + 2):
        for end in range(max(start - 1, 0), n + 2):
            assert_equal(_ser(list, start, end, 0), _ref(list, start, end, 0))
    var trailing = RichEdit("a\n\nb\n")
    var tn = trailing.text.byte_length()
    for start in range(tn + 2):
        for end in range(tn + 2):
            assert_equal(_ser(trailing, start, end, 0), _ref(trailing, start, end, 0))
    var empty_blocks: List[Block] = [Block(BlockKind.Quote, 0)]
    var styled_empty = RichEdit.from_parts("", List[MarkRange](), empty_blocks)
    assert_equal(_ser(styled_empty, 0, 0, 0), "<blockquote></blockquote>")
    assert_equal(_sel(styled_empty, 0, 0, 0), "")
    var trail_blocks: List[Block] = [Block(BlockKind.Paragraph, 0), Block(BlockKind.Quote, 0)]
    var styled_trail = RichEdit.from_parts("a\n", List[MarkRange](), trail_blocks)
    assert_equal(_ser(styled_trail, 2, 2, 0), "<blockquote></blockquote>")


def test_randomized_ranges_match_reference() raises:
    var chunks: List[String] = ["a", "hello", "123", "", "של", "م", "<&>\"", "12א"]
    var pool: List[Block] = [
        Block(BlockKind.Paragraph, 0),
        Block(BlockKind.Bullet, 0),
        Block(BlockKind.Bullet, 1),
        Block(BlockKind.Numbered, 0),
        Block(BlockKind.Numbered, 1),
        Block(BlockKind.Quote, 0),
        Block(BlockKind.Code, 0),
        Block(BlockKind.Heading, 2),
        Block(BlockKind.Rule, 0),
    ]
    var seed: UInt64 = 0x517CC1B727220A95
    for case_i in range(300):
        var lines = 1 + Int(_xorshift(seed) % 10)
        var text = String("")
        var blocks = List[Block]()
        for i in range(lines):
            if i > 0:
                text += "\n"
            var blk = pool[Int(_xorshift(seed) % UInt64(len(pool)))]
            if blk.kind != BlockKind.Rule:
                text += chunks[Int(_xorshift(seed) % UInt64(len(chunks)))]
            blocks.append(blk)
        var sb = List[Int]()
        for i in range(1, lines):
            if (_xorshift(seed) & 3) == 0:
                sb.append(i)
        var edit = RichEdit.from_parts(text, List[MarkRange](), blocks).with_soft_breaks(sb)
        var code = 0
        if case_i % 4 == 1:
            code = 2
        elif case_i % 4 == 2:
            code = 1
        var bytes = edit.text.as_bytes()
        var bounds = List[Int]()
        for i in range(len(bytes)):
            if (bytes[i] & 0xC0) != 0x80:
                bounds.append(i)
        bounds.append(len(bytes))
        var a = bounds[Int(_xorshift(seed) % UInt64(len(bounds)))]
        var b = bounds[Int(_xorshift(seed) % UInt64(len(bounds)))]
        assert_equal(_ser(edit, a, b, code), _ref(edit, a, b, code))
        if a < b:
            assert_equal(_sel(edit, a, b, code), _ref(edit, a, b, code))
    # Selecting the first two lines of a 1,000-line doc gives just those two paragraphs.
    var big_text = String("")
    for i in range(1000):
        if i > 0:
            big_text += "\n"
        big_text += "line"
    var big = RichEdit(big_text)
    assert_equal(_sel(big, 0, 9, 0), "<p>line</p><p>line</p>")


def test_escaping_all_ascii_and_alignments() raises:
    var all_ascii = String("")
    for i in range(1, 128):
        all_ascii += chr(i)
    var got_h = String("")
    var got_a = String("")
    escape_html(all_ascii, got_h)
    escape_html_attr(all_ascii, got_a)
    assert_equal(got_h, _ref_esc(all_ascii, False))
    assert_equal(got_a, _ref_esc(all_ascii, True))

    var tokens: List[String] = [
        "&", "<", ">", "\"", "'", "\x00", "\t", "\r", "\n", "\x01", "\x1f", " ", "\x7f",
        "é", "中", "😀",
    ]
    var tails: List[Int] = [0, 1, 7, 8, 9, 24]
    for pad_len in range(25):
        var pad = String("")
        for _ in range(pad_len):
            pad += "a"
        for t in range(len(tokens)):
            for tl in tails:
                var s = pad + tokens[t]
                for _ in range(tl):
                    s += "z"
                var h = String("P:")
                var a = String("P:")
                escape_html(s, h)
                escape_html_attr(s, a)
                assert_equal(h, "P:" + _ref_esc(s, False))
                assert_equal(a, "P:" + _ref_esc(s, True))


def test_long_spanning_and_short_mark_ranges() raises:
    var text = String()
    var expected = String()
    var marks = List[MarkRange]()
    var blocks = List[Block]()
    for i in range(20):
        if i > 0:
            text += "\n"
        text += "ab"
        blocks.append(Block(BlockKind.Paragraph, 0))
        if i % 2 == 0:
            marks.append(MarkRange(i * 3, i * 3 + 1, Mark(MARK_ITALIC)))
            expected += "<p><strong><em>a</em></strong><strong>b</strong></p>"
        else:
            expected += "<p><strong>ab</strong></p>"
    marks.append(MarkRange(0, text.byte_length(), Mark(MARK_BOLD)))
    var edit = RichEdit.from_parts(text, marks^, blocks)
    assert_equal(to_html(edit), expected)
    assert_equal(
        selected_html_range(edit, 54, 59),
        "<p><strong><em>a</em></strong><strong>b</strong></p><p><strong>ab</strong></p>",
    )
    assert_equal(
        selected_html_range(edit, 55, 58),
        "<p><strong>b</strong></p><p><strong>a</strong></p>",
    )
    assert_equal(
        selected_html_range(edit, 0, 5),
        "<p><strong><em>a</em></strong><strong>b</strong></p><p><strong>ab</strong></p>",
    )


def test_sweep_skips_code_and_rule_blocks() raises:
    var blocks: List[Block] = [
        Block(BlockKind.Paragraph, 0),
        Block(BlockKind.Code, 0),
        Block(BlockKind.Rule, 0),
        Block(BlockKind.Paragraph, 0),
    ]
    var marks: List[MarkRange] = [MarkRange(0, 12, Mark(MARK_BOLD))]
    var edit = RichEdit.from_parts("hi\ncode\n\nbye", marks^, blocks)
    assert_equal(
        to_html(edit),
        "<p><strong>hi</strong></p><pre><code>code</code></pre><hr><p><strong>bye</strong></p>",
    )


def test_pills_and_canonical_mark_slots() raises:
    var marks = List[MarkRange]()
    marks.append(MarkRange(0, 8, Mark(MARK_LINK, "https://ex.test")))
    marks.append(MarkRange(1, 7, Mark(MARK_COLOR, "#ff0000")))
    marks.append(MarkRange(2, 4, Mark(MARK_PILL, "p1")))
    marks.append(MarkRange(4, 6, Mark(MARK_PILL, "p2")))
    marks.append(MarkRange(2, 4, Mark(MARK_BOLD)))
    marks.append(MarkRange(5, 6, Mark(MARK_ITALIC)))
    var blocks: List[Block] = [Block(BlockKind.Paragraph, 0)]
    var edit = RichEdit.from_parts("x @a@b y", marks^, blocks)
    var images = List[PillImage]()
    images.append(PillImage("p1", "a.png", 1, ""))
    var expected = String("<p><a href=\"https://ex.test\">x</a>")
    expected += "<a href=\"https://ex.test\"><span style=\"color:#ff0000\"> </span></a>"
    expected += "<a href=\"https://ex.test\"><span style=\"color:#ff0000\"><strong><img src=\"a.png\" alt=\"@a\"></strong></span></a>"
    expected += "<span data-pill=\"p2\"><a href=\"https://ex.test\"><span style=\"color:#ff0000\">@</span></a>"
    expected += "<a href=\"https://ex.test\"><span style=\"color:#ff0000\"><em>b</em></span></a></span>"
    expected += "<a href=\"https://ex.test\"><span style=\"color:#ff0000\"> </span></a>"
    expected += "<a href=\"https://ex.test\">y</a></p>"
    assert_equal(serialize_html_range(edit, 0, 8, images, True), expected)

    var all_marks = List[MarkRange]()
    all_marks.append(MarkRange(0, 1, Mark(MARK_CODE)))
    all_marks.append(MarkRange(0, 1, Mark(MARK_STRIKE)))
    all_marks.append(MarkRange(0, 1, Mark(MARK_UNDERLINE)))
    all_marks.append(MarkRange(0, 1, Mark(MARK_ITALIC)))
    all_marks.append(MarkRange(0, 1, Mark(MARK_BOLD)))
    all_marks.append(MarkRange(0, 1, Mark(MARK_COLOR, "#112233")))
    all_marks.append(MarkRange(0, 1, Mark(MARK_LINK, "https://ex.test")))
    var all = RichEdit.from_parts("z", all_marks^, blocks)
    assert_equal(
        to_html(all),
        "<p><a href=\"https://ex.test\"><span style=\"color:#112233\"><strong><em><u><s><code>z</code></s></u></em></strong></span></a></p>",
    )


def test_duplicate_order_and_empty_pill_ranges() raises:
    var raw = RichEdit("ab")
    var raw_marks = List[MarkRange]()
    raw_marks.append(MarkRange(0, 2, Mark(MARK_LINK, "https://a.test")))
    raw_marks.append(MarkRange(0, 2, Mark(MARK_LINK, "https://b.test")))
    raw_marks.append(MarkRange(0, 2, Mark(MARK_BOLD)))
    raw_marks.append(MarkRange(1, 1, Mark(MARK_ITALIC)))
    raw.marks = raw_marks^
    assert_equal(
        serialize_html_range(raw, 0, 2, List[PillImage](), False),
        "<p><a href=\"https://a.test\"><a href=\"https://b.test\"><strong>a</strong></a></a>"
        + "<a href=\"https://a.test\"><a href=\"https://b.test\"><strong>b</strong></a></a></p>",
    )

    var empty = RichEdit("ab")
    var empty_marks = List[MarkRange]()
    empty_marks.append(MarkRange(0, 0, Mark(MARK_BOLD)))
    empty_marks.append(MarkRange(0, 0, Mark(MARK_PILL, "ep")))
    empty_marks.append(MarkRange(0, 2, Mark(MARK_ITALIC)))
    empty_marks.append(MarkRange(2, 2, Mark(MARK_PILL, "ep2")))
    empty.marks = empty_marks^
    var images = List[PillImage]()
    images.append(PillImage("ep", "ep.png", 0, ""))
    images.append(PillImage("ep2", "ep2.png", 0, ""))
    assert_equal(
        serialize_html_range(empty, 0, 2, images, True),
        "<p><strong><em><img src=\"ep.png\"></em></strong><em>ab</em><em><img src=\"ep2.png\"></em></p>",
    )


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
