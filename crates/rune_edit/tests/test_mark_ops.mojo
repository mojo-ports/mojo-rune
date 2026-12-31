# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/color_tests.rs
# (the set_color example in the set_color doc comment), crates/rune-edit/src/marks.rs
# (toggle_mark, set_mark, remove_mark, has_mark, and the all-headings Bold rule), and
# crates/rune-edit/src/marks/has_mark_tests.rs (the reference-equivalence walk and the
# heading plus 4096-line active_marks case). The 46.5 `set_color` history_len assertions are
# covered below through the 46.10 RichEdit History integration.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_edit.html_export import Block, BlockKind
from rune_edit.mark_ops import (
    active_color,
    active_marks,
    has_mark,
    mark_matches,
    remove_mark,
    set_color,
    set_link,
    set_mark,
    toggle_mark,
)
from rune_edit.marks import (
    MARK_BOLD,
    MARK_CODE,
    MARK_COLOR,
    MARK_ITALIC,
    MARK_LINK,
    MARK_STRIKE,
    MARK_UNDERLINE,
    Mark,
    MarkRange,
)
from rune_edit.blocks import BlockStore
from rune_edit.marks import MARK_PILL, normalize_hex, normalize_marks, same_marks
from rune_edit.rich_document import DEFAULT_ALLOWED_MARKS, RichEdit
from rune_edit.history import HistMeta
from rune_edit.history_rich import history_json, restore_history_json_str
from rune_json.writer import to_string


def test_set_color_on_selection_then_clear() raises:
    var e = RichEdit(String("hello")).rich_on()
    e.allow_color(True)
    e.set_selection(0, 5)
    set_color(e, Optional[String](String("#f00")))
    assert_equal(len(e.marks), 1)
    assert_equal(e.marks[0].start, 0)
    assert_equal(e.marks[0].end, 5)
    assert_true(e.marks[0].mark.value == String("#ff0000"))
    set_color(e, None)
    assert_equal(len(e.marks), 0)


def test_set_color_is_ignored_when_colour_is_not_allowed() raises:
    var e = RichEdit(String("hello")).rich_on()
    e.set_selection(0, 5)
    set_color(e, Optional[String](String("#f00")))
    assert_equal(len(e.marks), 0)


def test_toggle_bold_twice_restores_plain_text() raises:
    var e = RichEdit(String("hello")).rich_on()
    e.set_selection(0, 5)
    toggle_mark(e, Mark(MARK_BOLD))
    assert_equal(len(e.marks), 1)
    assert_true(has_mark(e, Mark(MARK_BOLD)))
    toggle_mark(e, Mark(MARK_BOLD))
    assert_equal(len(e.marks), 0)
    assert_false(has_mark(e, Mark(MARK_BOLD)))


def test_remove_clips_a_range_around_the_selection() raises:
    var e = RichEdit(String("hello")).rich_on()
    e.set_selection(0, 5)
    set_mark(e, Mark(MARK_BOLD))
    e.set_selection(2, 3)
    remove_mark(e, Mark(MARK_BOLD))
    assert_equal(len(e.marks), 2)
    assert_equal(e.marks[0].start, 0)
    assert_equal(e.marks[0].end, 2)
    assert_equal(e.marks[1].start, 3)
    assert_equal(e.marks[1].end, 5)


def test_has_mark_needs_the_whole_selection() raises:
    var e = RichEdit(String("hello")).rich_on()
    e.set_selection(0, 3)
    set_mark(e, Mark(MARK_BOLD))
    e.set_selection(0, 5)
    assert_false(has_mark(e, Mark(MARK_BOLD)))
    e.set_selection(1, 3)
    assert_true(has_mark(e, Mark(MARK_BOLD)))


def test_bold_is_a_no_op_when_the_selection_is_all_headings() raises:
    var e = RichEdit(String("hi")).rich_on()
    var blocks = List[Block]()
    blocks.append(Block(BlockKind.Heading, 1))
    e.set_blocks(blocks)
    e.set_selection(0, 2)
    set_mark(e, Mark(MARK_BOLD))
    assert_equal(len(e.marks), 0)


def test_link_set_and_clear() raises:
    var e = RichEdit(String("docs")).rich_on()
    e.set_selection(0, 4)
    set_link(e, Optional[String](String("  https://x.test  ")))
    assert_equal(len(e.marks), 1)
    assert_equal(e.marks[0].mark.kind, MARK_LINK)
    assert_true(e.marks[0].mark.value == String("https://x.test"))
    set_link(e, None)
    assert_equal(len(e.marks), 0)


def _color_ranges(e: RichEdit) -> List[Tuple[Int, Int, String]]:
    var out = List[Tuple[Int, Int, String]]()
    for i in range(len(e.marks)):
        if e.marks[i].mark.kind == MARK_COLOR:
            out.append((e.marks[i].start, e.marks[i].end, e.marks[i].mark.value.copy()))
    return out^


def test_set_color_replace_merge_and_invalid() raises:
    """Port of color_tests.rs set_color_and_active_color_on_selection_replace_merge_and_invalid."""
    var e = RichEdit(String("hello world")).rich_on()
    e.allow_color(True)
    assert_equal(len(_color_ranges(e)), 0)

    # Shorthand uppercase hex normalizes to lowercase #rrggbb.
    e.set_selection(0, 5)
    set_color(e, Optional[String](String(" #F0A ")))
    assert_true(active_color(e).value() == String("#ff00aa"))
    assert_true(has_mark(e, Mark(MARK_COLOR, String("#ff00aa"))))
    assert_true(has_mark(e, Mark(MARK_COLOR, String("#F0A"))))
    assert_true(has_mark(e, Mark(MARK_COLOR, String(""))))
    var r1 = _color_ranges(e)
    assert_equal(len(r1), 1)
    assert_equal(r1[0][0], 0)
    assert_equal(r1[0][1], 5)
    assert_true(r1[0][2] == String("#ff00aa"))

    # Invalid inputs are ignored without changing marks.
    var bad = List[String]()
    bad.append(String("red"))
    bad.append(String("rgb(1,2,3)"))
    bad.append(String("#12"))
    bad.append(String("#1234"))
    bad.append(String("#12345"))
    bad.append(String("#12345678"))
    bad.append(String("#gggggg"))
    bad.append(String("ff00aa"))
    bad.append(String("currentColor"))
    for i in range(len(bad)):
        set_color(e, Optional[String](bad[i].copy()))
        var r = _color_ranges(e)
        assert_equal(len(r), 1)
        assert_true(r[0][2] == String("#ff00aa"))
        e.set_selection(0, 5)
        assert_true(active_color(e).value() == String("#ff00aa"))

    # Replacing a subrange splits the existing colour and overwrites the middle.
    e.set_selection(1, 4)
    set_color(e, Optional[String](String("#1A73E8")))
    var r2 = _color_ranges(e)
    assert_equal(len(r2), 3)
    assert_equal(r2[0][0], 0)
    assert_equal(r2[0][1], 1)
    assert_true(r2[0][2] == String("#ff00aa"))
    assert_equal(r2[1][0], 1)
    assert_equal(r2[1][1], 4)
    assert_true(r2[1][2] == String("#1a73e8"))
    assert_equal(r2[2][0], 4)
    assert_equal(r2[2][1], 5)
    assert_true(r2[2][2] == String("#ff00aa"))
    e.set_selection(1, 4)
    assert_true(active_color(e).value() == String("#1a73e8"))

    # Selection spanning different colours is not fully covered by one colour.
    e.set_selection(0, 5)
    assert_false(has_mark(e, Mark(MARK_COLOR, String("#ff00aa"))))
    assert_false(active_color(e).__bool__())
    # Adjacent equal colours merge into one range.
    e.set_selection(5, 11)
    set_color(e, Optional[String](String("#ff00aa")))
    var r3 = _color_ranges(e)
    assert_equal(len(r3), 3)
    assert_equal(r3[2][0], 4)
    assert_equal(r3[2][1], 11)
    assert_true(r3[2][2] == String("#ff00aa"))

    # Removing with None clears the selection's colour.
    e.set_selection(0, 5)
    set_color(e, None)
    var r4 = _color_ranges(e)
    assert_equal(len(r4), 1)
    assert_equal(r4[0][0], 5)
    assert_equal(r4[0][1], 11)

    # Removing with a blank string clears the rest.
    e.set_selection(5, 11)
    set_color(e, Optional[String](String("   ")))
    assert_equal(len(e.marks), 0)
    assert_false(active_color(e).__bool__())


def test_color_history_len_ignores_invalid_changes_and_undo_restores_marks() raises:
    var e = RichEdit("hello").rich_on()
    e.allow_color(True)
    e.set_selection(0, 5)
    assert_equal(e.history_len(), (0, 0))
    set_color(e, Optional[String](String("#f00")))
    assert_equal(e.history_len(), (1, 0))
    set_color(e, Optional[String](String("#not-a-color")))
    assert_equal(e.history_len(), (1, 0))
    set_color(e, Optional[String](String("#1a73e8")))
    assert_equal(e.history_len(), (2, 0))
    e.undo()
    assert_true(active_color(e).value() == String("#ff0000"))
    assert_equal(e.history_len(), (1, 1))
    e.redo()
    assert_true(active_color(e).value() == String("#1a73e8"))
    set_color(e, None)
    assert_equal(e.history_len(), (3, 0))
    e.undo()
    assert_true(active_color(e).value() == String("#1a73e8"))


# Port of marks/has_mark_tests.rs: has_mark_matches_reference_across_boundaries_crlf_utf8_blocks_and_directions
# and has_mark_bold_heading_plus_4096_lines_single_and_per_line_marks. The normalize_marks fuzz
# oracle and edge-case tests are ported below. Only the Rust thread-local scratch instrumentation
# is omitted: this port has no thread-local pool or rest/trim hooks.
# Collapsed-caret read and pending-style cases are covered in
# test_collapsed_caret_inherits_and_applies_pending_style below.


def _mr(start: Int, end: Int, kind: Int, var value: String = String("")) -> MarkRange:
    return MarkRange(start, end, Mark(kind, value^))


def _blocks_of(kinds: List[BlockKind], levels: List[Int]) -> List[Block]:
    var out = List[Block]()
    for i in range(len(kinds)):
        out.append(Block(kinds[i], levels[i]))
    return out^


def _ref_line_range(text: String, line_idx: Int) -> Tuple[Int, Int]:
    """Naive reference for the byte range of line `line_idx`, excluding the LF."""
    var bytes = text.as_bytes()
    var cur = 0
    var start = 0
    for i in range(len(bytes)):
        if bytes[i] == 10:
            if cur == line_idx:
                return (start, i)
            start = i + 1
            cur += 1
    if cur == line_idx:
        return (start, len(bytes))
    return (len(bytes), len(bytes))


def _ref_line_of_byte(text: String, byte: Int) -> Int:
    var bytes = text.as_bytes()
    var n = 0
    for i in range(min(byte, len(bytes))):
        if bytes[i] == 10:
            n += 1
    return n


def _ref_range_has_bold(e: RichEdit, a: Int, b: Int) -> Bool:
    if a >= b:
        return False
    var first = _ref_line_of_byte(e.text, a)
    var last = _ref_line_of_byte(e.text, b - 1)
    for idx in range(first, last + 1):
        if e.blocks.get(idx).kind == BlockKind.Heading:
            continue
        var lr = _ref_line_range(e.text, idx)
        var sub_s = max(lr[0], a)
        var sub_e = min(lr[1], b)
        if sub_s < sub_e:
            var covered = False
            for i in range(len(e.marks)):
                ref m = e.marks[i]
                if m.mark.kind == MARK_BOLD and m.start <= sub_s and sub_e <= m.end:
                    covered = True
            if not covered:
                return False
    return e.allows_mark(Mark(MARK_BOLD))


def _queries() -> List[Mark]:
    var q = List[Mark]()
    q.append(Mark(MARK_BOLD))
    q.append(Mark(MARK_ITALIC))
    q.append(Mark(MARK_UNDERLINE))
    q.append(Mark(MARK_STRIKE))
    q.append(Mark(MARK_CODE))
    q.append(Mark(MARK_LINK, String("")))
    q.append(Mark(MARK_LINK, String("https://a.test")))
    q.append(Mark(MARK_COLOR, String("")))
    q.append(Mark(MARK_COLOR, String("#FF0000")))
    return q^


def _assert_matches_reference_all_pairs(mut e: RichEdit, label: String) raises:
    var queries = _queries()
    var n = e.text.byte_length()
    for anchor in range(n + 1):
        for focus in range(n + 1):
            e.set_selection(anchor, focus)
            var rng = e.range()
            if rng[0] == rng[1]:
                continue
            var active = active_marks(e)
            assert_equal(
                has_mark(e, Mark(MARK_BOLD)),
                _ref_range_has_bold(e, rng[0], rng[1]),
                label + ": bold mismatch",
            )
            for qi in range(len(queries)):
                var want = False
                for ai in range(len(active)):
                    if mark_matches(active[ai], queries[qi]):
                        want = True
                assert_equal(has_mark(e, queries[qi]), want, label + ": has_mark mismatch")


def test_has_mark_matches_reference_across_boundaries() raises:
    # 1. Heading + single bold body + trailing LF.
    var e1 = RichEdit(String("Title\nbold1\nbold2\n")).rich_on()
    var b1 = List[Block]()
    b1.append(Block(BlockKind.Heading, 1))
    e1.set_blocks(b1)
    var m1 = List[MarkRange]()
    m1.append(_mr(6, 18, MARK_BOLD))
    e1.set_marks(m1^)
    _assert_matches_reference_all_pairs(e1, "single-bold-trailing-lf")

    # 2. Heading + per-line bold excluding LF + blank LF lines + overlapping marks.
    var e2 = RichEdit(String("H1\naa\n\nbb\n")).rich_on()
    e2.allow_color(True)
    var b2 = List[Block]()
    b2.append(Block(BlockKind.Heading, 1))
    e2.set_blocks(b2)
    var m2 = List[MarkRange]()
    m2.append(_mr(3, 5, MARK_BOLD))
    m2.append(_mr(7, 9, MARK_BOLD))
    m2.append(_mr(0, 9, MARK_ITALIC))
    m2.append(_mr(3, 7, MARK_COLOR, String("#ff0000")))
    m2.append(_mr(0, 5, MARK_LINK, String("https://a.test")))
    e2.set_marks(m2^)
    _assert_matches_reference_all_pairs(e2, "per-line-blank-lf-overlapping")

    # 3. CRLF: CR is treated as text before LF.
    var crlf = String("T\r\n\r\nb\r\n")
    for variant in range(3):
        var e = RichEdit(crlf.copy()).rich_on()
        var b = List[Block]()
        b.append(Block(BlockKind.Heading, 1))
        e.set_blocks(b)
        var m = List[MarkRange]()
        if variant == 0:
            m.append(_mr(5, 6, MARK_BOLD))
        elif variant == 1:
            m.append(_mr(3, 4, MARK_BOLD))
            m.append(_mr(5, 7, MARK_BOLD))
        else:
            m.append(_mr(3, 8, MARK_BOLD))
        e.set_marks(m^)
        _assert_matches_reference_all_pairs(e, "crlf-" + String(variant))

    # 4. Multi-byte UTF-8, with selections clamped to char boundaries.
    var e4 = RichEdit(String("標\n日語\n普通\n😀")).rich_on()
    var s1 = String("標\n").byte_length()
    var s2 = String("標\n日語\n").byte_length()
    var s3 = String("標\n日語\n普通\n").byte_length()
    var end4 = e4.text.byte_length()
    var b4 = List[Block]()
    b4.append(Block(BlockKind.Heading, 2))
    b4.append(Block(BlockKind.Paragraph, 0))
    b4.append(Block(BlockKind.Quote, 0))
    b4.append(Block(BlockKind.Heading, 1))
    e4.set_blocks(b4)
    var m4 = List[MarkRange]()
    m4.append(_mr(s1, s2 - 1, MARK_BOLD))
    m4.append(_mr(s2, s3 - 1, MARK_BOLD))
    m4.append(_mr(0, end4, MARK_STRIKE))
    e4.set_marks(m4^)
    _assert_matches_reference_all_pairs(e4, "multibyte-utf8")

    # 5. Multiple headings, code block (non-empty and empty), rule, and trailing heading.
    var e5 = RichEdit(String("H\ncd\n\n\nB\nH2")).rich_on()
    var b5 = List[Block]()
    b5.append(Block(BlockKind.Heading, 1))
    b5.append(Block(BlockKind.Code, 0))
    b5.append(Block(BlockKind.Code, 0))
    b5.append(Block(BlockKind.Rule, 0))
    b5.append(Block(BlockKind.Paragraph, 0))
    b5.append(Block(BlockKind.Heading, 3))
    e5.set_blocks(b5)
    var m5 = List[MarkRange]()
    m5.append(_mr(7, 8, MARK_BOLD))
    m5.append(_mr(0, 11, MARK_UNDERLINE))
    e5.set_marks(m5^)
    _assert_matches_reference_all_pairs(e5, "headings-code-rule")

    # 6. Heading-only doc, then bold disallowed via allowed_marks (Italic only).
    var e6 = RichEdit(String("H1\nH2")).rich_on()
    var b6 = List[Block]()
    b6.append(Block(BlockKind.Heading, 1))
    b6.append(Block(BlockKind.Heading, 2))
    e6.set_blocks(b6)
    _assert_matches_reference_all_pairs(e6, "headings-only")
    e6.allowed_marks = Optional[Int](1 << MARK_ITALIC)
    e6.sync_invariants()
    _assert_matches_reference_all_pairs(e6, "bold-disallowed")

    # 7. Heading at the end with no bold marks.
    var e8 = RichEdit(String("a\n\nb\nH")).rich_on()
    var b8 = List[Block]()
    b8.append(Block(BlockKind.Paragraph, 0))
    b8.append(Block(BlockKind.Paragraph, 0))
    b8.append(Block(BlockKind.Paragraph, 0))
    b8.append(Block(BlockKind.Heading, 1))
    e8.set_blocks(b8)
    _assert_matches_reference_all_pairs(e8, "heading-at-end-no-bold")


def test_has_mark_bold_heading_plus_4096_lines() raises:
    var n = 4096
    var row = String("abcdefg abcdefg abcdefg abcdefg\n")
    var text = String("Title\n")
    for _ in range(n):
        text += row
    var length = text.byte_length()
    assert_true(length > 128 * 1024)

    # 1. Single bold mark over the whole body (6..length).
    var edit = RichEdit(text.copy()).rich_on()
    var bl = List[Block]()
    bl.append(Block(BlockKind.Heading, 1))
    edit.set_blocks(bl)
    var one = List[MarkRange]()
    one.append(_mr(6, length, MARK_BOLD))
    edit.set_marks(one^)
    edit.set_selection(0, length)
    assert_true(has_mark(edit, Mark(MARK_BOLD)))
    assert_false(has_mark(edit, Mark(MARK_ITALIC)))
    assert_false(has_mark(edit, Mark(MARK_UNDERLINE)))
    assert_false(has_mark(edit, Mark(MARK_STRIKE)))
    assert_false(has_mark(edit, Mark(MARK_CODE)))
    var am = active_marks(edit)
    assert_equal(len(am), 1)
    assert_equal(am[0].kind, MARK_BOLD)

    # Reverse selection, then a gap on the last line.
    edit.set_selection(length, 0)
    assert_true(has_mark(edit, Mark(MARK_BOLD)))
    var gap = List[MarkRange]()
    gap.append(_mr(6, length - 2, MARK_BOLD))
    edit.set_marks(gap^)
    edit.set_selection(0, length)
    assert_false(has_mark(edit, Mark(MARK_BOLD)))
    edit.set_selection(0, length - 2)
    assert_true(has_mark(edit, Mark(MARK_BOLD)))

    # 2. One bold and one italic mark per line, with a Heading(2) in the middle (line 2048).
    var per_line = _per_line_edit(text.copy(), n, False)
    per_line.set_selection(0, length)
    assert_true(has_mark(per_line, Mark(MARK_BOLD)))
    assert_false(has_mark(per_line, Mark(MARK_ITALIC)))

    # Drop bold on the final line only: the whole selection is no longer bold.
    var dropped = _per_line_edit(text.copy(), n, True)
    dropped.set_selection(0, length)
    assert_false(has_mark(dropped, Mark(MARK_BOLD)))
    dropped.set_selection(0, length - row.byte_length())
    assert_true(has_mark(dropped, Mark(MARK_BOLD)))


def _per_line_edit(var text: String, n: Int, drop_last_bold: Bool) raises -> RichEdit:
    var row_len = String("abcdefg abcdefg abcdefg abcdefg\n").byte_length()
    var blocks = List[Block]()
    for _ in range(n + 1):
        blocks.append(Block(BlockKind.Paragraph, 0))
    blocks[0] = Block(BlockKind.Heading, 1)
    blocks[2048] = Block(BlockKind.Heading, 2)
    var marks = List[MarkRange]()
    var offset = 6
    for i in range(1, n + 1):
        var line_end = offset + row_len - 1
        marks.append(_mr(offset, line_end, MARK_ITALIC))
        if i != 2048 and not (drop_last_bold and i == n):
            marks.append(_mr(offset, line_end, MARK_BOLD))
        offset += row_len
    var e = RichEdit(text^).rich_on()
    e.set_blocks(blocks)
    e.set_marks(marks^)
    return e^


def _rnd(mut seed: UInt64) -> UInt64:
    """Port of xorshift64 in has_mark_tests.rs."""
    var x = seed
    x ^= x << 13
    x ^= x >> 7
    x ^= x << 17
    seed = x
    return x


def _pick(mut seed: UInt64, n: Int) -> Int:
    return Int(_rnd(seed) % UInt64(n))


def _floor_char(text: String, idx: Int) -> Int:
    """Rust floor_char_boundary: move down to a UTF-8 code point start, clamped to the length."""
    var b = text.as_bytes()
    var n = text.byte_length()
    var i = min(idx, n)
    while i > 0 and i < n and (b[i] & 0xC0) == 0x80:
        i -= 1
    return i


def _pill_less(a: MarkRange, b: MarkRange) -> Bool:
    return a.start < b.start or (a.start == b.start and a.end < b.end)


def _out_less(a: MarkRange, b: MarkRange) -> Bool:
    if a.start != b.start:
        return a.start < b.start
    if a.end != b.end:
        return a.end < b.end
    return a.mark.kind < b.mark.kind


def _ref_normalize(
    text: String, blocks: List[Block], marks: List[MarkRange], allowed: Int
) -> List[MarkRange]:
    """Port of reference_normalize_marks in marks/has_mark_tests.rs (byte oracle)."""
    var b = text.as_bytes()
    var n = text.byte_length()
    var strip_all = List[Bool]()
    var strip_bold = List[Bool]()
    for _ in range(n):
        strip_all.append(False)
        strip_bold.append(False)
    var line_start = 0
    var line_idx = 0
    while line_start < n:
        var blk = Block()
        if line_idx < len(blocks):
            blk = blocks[line_idx]
        var nl = -1
        var j = line_start
        while j < n:
            if b[j] == 10:
                nl = j
                break
            j += 1
        var line_end = n if nl < 0 else nl + 1
        if blk.kind == BlockKind.Code or blk.kind == BlockKind.Rule:
            for i in range(line_start, line_end):
                strip_all[i] = True
                strip_bold[i] = True
        elif blk.kind == BlockKind.Heading:
            for i in range(line_start, line_end):
                strip_bold[i] = True
        if nl < 0:
            break
        line_start = nl + 1
        line_idx += 1

    # lanes[k][i] is an index into store (or -1); store keeps one Mark per assignment.
    var store = List[Mark]()
    var lanes = List[List[Int]]()
    for _ in range(8):
        var row = List[Int]()
        for _ in range(n):
            row.append(-1)
        lanes.append(row^)
    var pills = List[MarkRange]()
    for mi in range(len(marks)):
        ref m = marks[mi]
        var k = m.mark.kind
        if (allowed & (1 << k)) == 0:
            continue
        var start = _floor_char(text, m.start)
        var end = _floor_char(text, m.end)
        if start >= end or end > n:
            continue
        var mark = m.mark.copy()
        if k == MARK_COLOR:
            var norm = normalize_hex(m.mark.value)
            if norm is None:
                continue
            mark = Mark(MARK_COLOR, norm.value())
        if k == MARK_PILL:
            var i = start
            while i < end:
                while i < end and strip_all[i]:
                    i += 1
                var seg = i
                while i < end and not strip_all[i]:
                    i += 1
                if seg < i:
                    pills.append(MarkRange(seg, i, mark.copy()))
            continue
        var is_bold = k == MARK_BOLD
        store.append(mark.copy())
        var id = len(store) - 1
        for i in range(start, end):
            var excluded = strip_bold[i] if is_bold else strip_all[i]
            if not excluded:
                lanes[k][i] = id

    var out = List[MarkRange]()
    for k in range(8):
        if k == MARK_PILL:
            continue
        var i = 0
        while i < n:
            var id = lanes[k][i]
            if id < 0:
                i += 1
                continue
            var seg = i
            i += 1
            while i < n and lanes[k][i] >= 0 and store[lanes[k][i]].same(store[id]):
                i += 1
            out.append(MarkRange(seg, i, store[id].copy()))

    # Stable insertion sort by (start, end), then the pill tie rule.
    for a in range(1, len(pills)):
        var j = a
        while j > 0 and _pill_less(pills[j], pills[j - 1]):
            pills.swap_elements(j, j - 1)
            j -= 1
    var pill_end = 0
    for pi in range(len(pills)):
        ref p = pills[pi]
        var has_nl = False
        for q in range(p.start, p.end):
            if b[q] == 10:
                has_nl = True
        if p.start >= pill_end and not has_nl:
            pill_end = p.end
            out.append(p.copy())

    # Stable insertion sort by (start, end, kind).
    for a in range(1, len(out)):
        var j = a
        while j > 0 and _out_less(out[j], out[j - 1]):
            out.swap_elements(j, j - 1)
            j -= 1
    return out^


def test_normalize_marks_fuzz_matches_byte_oracle() raises:
    """Port of normalize_marks_fuzz_matches_byte_oracle (has_mark_tests.rs), without the Rust
    scratch-pool stats and the Rc pointer-identity check; idempotence is checked by value."""
    var chunks = List[String]()
    for c in ["a", "bc", "é", "標", "😀", "\n", "\r\n", " "]:
        chunks.append(String(c))
    var block_kinds = List[Block]()
    block_kinds.append(Block(BlockKind.Paragraph, 0))
    block_kinds.append(Block(BlockKind.Paragraph, 0))
    block_kinds.append(Block(BlockKind.Code, 0))
    block_kinds.append(Block(BlockKind.Rule, 0))
    block_kinds.append(Block(BlockKind.Heading, 1))
    block_kinds.append(Block(BlockKind.Heading, 2))
    block_kinds.append(Block(BlockKind.Quote, 0))
    block_kinds.append(Block(BlockKind.Bullet, 0))
    var urls = List[String]()
    for u in ["https://a.test", "https://b.test", "https://c.test", ""]:
        urls.append(String(u))
    var colors = List[String]()
    for c in ["#ff0000", "#F00", " #0aB ", "#00aa11", "#12345", "red", ""]:
        colors.append(String(c))
    var pills = List[String]()
    for p in ["p1", "p2", "p3"]:
        pills.append(String(p))
    var seed = UInt64(0x51A7_9C03_D4E2_7711)

    for case_i in range(400):
        var piece_count = _pick(seed, 18)
        var text = String("")
        for _ in range(piece_count):
            text += chunks[_pick(seed, len(chunks))]
        var line_count = 1
        var tb = text.as_bytes()
        for q in range(text.byte_length()):
            if tb[q] == 10:
                line_count += 1
        var blocks = List[Block]()
        for _ in range(line_count):
            blocks.append(block_kinds[_pick(seed, len(block_kinds))])
        var allowed: Int
        if case_i % 4 == 0:
            allowed = 0xFF
        elif case_i % 4 == 1:
            allowed = 0x7F
        elif case_i % 4 == 2:
            allowed = 0
        else:
            allowed = Int(_rnd(seed) & 0xFF)
        var mark_count = _pick(seed, 36)
        var span = text.byte_length() + 4
        var marks = List[MarkRange]()
        for _ in range(mark_count):
            var start = _pick(seed, span)
            var end = _pick(seed, span)
            var kind = _pick(seed, 8)
            var mark: Mark
            if kind == 0:
                mark = Mark(MARK_BOLD)
            elif kind == 1:
                mark = Mark(1)
            elif kind == 2:
                mark = Mark(2)
            elif kind == 3:
                mark = Mark(3)
            elif kind == 4:
                mark = Mark(4)
            elif kind == 5:
                mark = Mark(MARK_LINK, urls[_pick(seed, len(urls))])
            elif kind == MARK_PILL:
                mark = Mark(MARK_PILL, pills[_pick(seed, len(pills))])
            else:
                mark = Mark(MARK_COLOR, colors[_pick(seed, len(colors))])
            marks.append(MarkRange(start, end, mark^))

        var want = _ref_normalize(text, blocks, marks, allowed)
        var store = BlockStore()
        store.set_dense(blocks)
        var got = normalize_marks(text, marks, allowed, store.runs)
        assert_true(same_marks(got, want))
        var again = normalize_marks(text, got, allowed, store.runs)
        assert_true(same_marks(again, got))


def test_normalize_marks_edge_cases_later_wins_pill_ties_and_hex_color() raises:
    """Port of has_mark_tests.rs normalize_marks_edge_cases_later_wins_pill_ties_and_hex_color.
    The Rust thread-local hook calls have no counterpart here (no thread-local pools)."""
    # Later Link/Color starting earlier than an earlier mark must overwrite the overlap.
    var e = RichEdit(String("0123456789")).rich_on()
    e.allow_color(True)
    var raw = List[MarkRange]()
    raw.append(MarkRange(2, 8, Mark(MARK_LINK, String("https://old.test"))))
    raw.append(MarkRange(0, 5, Mark(MARK_LINK, String("https://new.test"))))
    raw.append(MarkRange(3, 7, Mark(MARK_COLOR, String("#00ff00"))))
    raw.append(MarkRange(1, 6, Mark(MARK_COLOR, String(" #F0A "))))
    raw.append(MarkRange(0, 10, Mark(MARK_COLOR, String("not-hex"))))
    e.set_marks(raw^)
    var want = List[MarkRange]()
    want.append(MarkRange(0, 5, Mark(MARK_LINK, String("https://new.test"))))
    want.append(MarkRange(1, 6, Mark(MARK_COLOR, String("#ff00aa"))))
    want.append(MarkRange(5, 8, Mark(MARK_LINK, String("https://old.test"))))
    want.append(MarkRange(6, 7, Mark(MARK_COLOR, String("#00ff00"))))
    assert_true(same_marks(e.marks, want))

    # Same-span Pill ties keep the first original entry even when input is unsorted; multiline
    # pills are dropped without blocking an overlapping single-line pill at the same offset.
    var pills = RichEdit(String("ab\ncd ef")).rich_on()
    var praw = List[MarkRange]()
    praw.append(MarkRange(6, 8, Mark(MARK_PILL, String("tail"))))
    praw.append(MarkRange(0, 5, Mark(MARK_PILL, String("multiline"))))
    praw.append(MarkRange(0, 2, Mark(MARK_PILL, String("first"))))
    praw.append(MarkRange(0, 2, Mark(MARK_PILL, String("second"))))
    praw.append(MarkRange(1, 2, Mark(MARK_PILL, String("inner"))))
    pills.set_marks(praw^)
    var pwant = List[MarkRange]()
    pwant.append(MarkRange(0, 2, Mark(MARK_PILL, String("first"))))
    pwant.append(MarkRange(6, 8, Mark(MARK_PILL, String("tail"))))
    assert_true(same_marks(pills.marks, pwant))

    # Earlier Link split by a Code line is still overwritten by a later Link on both fragments.
    var split = RichEdit(String("aa\ncc\nbb")).rich_on()
    var sblocks = List[Block]()
    sblocks.append(Block(BlockKind.Paragraph, 0))
    sblocks.append(Block(BlockKind.Code, 0))
    sblocks.append(Block(BlockKind.Paragraph, 0))
    split.blocks.set_dense(sblocks)
    var sraw = List[MarkRange]()
    sraw.append(MarkRange(0, 8, Mark(MARK_LINK, String("https://old.test"))))
    sraw.append(MarkRange(0, 1, Mark(MARK_LINK, String("https://new.test"))))
    sraw.append(MarkRange(6, 7, Mark(MARK_LINK, String("https://new.test"))))
    split.set_marks(sraw^)
    var swant = List[MarkRange]()
    swant.append(MarkRange(0, 1, Mark(MARK_LINK, String("https://new.test"))))
    swant.append(MarkRange(1, 3, Mark(MARK_LINK, String("https://old.test"))))
    swant.append(MarkRange(6, 7, Mark(MARK_LINK, String("https://new.test"))))
    swant.append(MarkRange(7, 8, Mark(MARK_LINK, String("https://old.test"))))
    assert_true(same_marks(split.marks, swant))

    # Mid-codepoint offsets clamp downward via floor_char_boundary; Heading strips only Bold.
    var utf8 = RichEdit(String("H標\n😀x")).rich_on()
    var ublocks = List[Block]()
    ublocks.append(Block(BlockKind.Heading, 1))
    ublocks.append(Block(BlockKind.Paragraph, 0))
    utf8.blocks.set_dense(ublocks)
    var uraw = List[MarkRange]()
    uraw.append(MarkRange(1, 3, Mark(MARK_ITALIC)))  # both clamp into "標" (1..4) -> empty
    uraw.append(MarkRange(0, 5, Mark(MARK_BOLD)))  # stripped on line 0 (0..5)
    uraw.append(MarkRange(0, 5, Mark(MARK_ITALIC)))
    uraw.append(MarkRange(6, 10, Mark(MARK_UNDERLINE)))  # 6 clamps to 5 ("😀")
    utf8.set_marks(uraw^)
    var uwant = List[MarkRange]()
    uwant.append(MarkRange(0, 5, Mark(MARK_ITALIC)))
    uwant.append(MarkRange(5, 10, Mark(MARK_UNDERLINE)))
    assert_true(same_marks(utf8.marks, uwant))


def test_mark_color_same_kind_and_default_allowed() raises:
    """Port of color_tests.rs mark_color_helpers_and_same_kind (same_kind and
    DEFAULT_ALLOWED_MARKS). color_hex and kind_order are not in marks.mojo, so they are skipped."""
    var red = Mark(MARK_COLOR, String("#d93025"))
    var blue = Mark(MARK_COLOR, String("#1a73e8"))
    assert_true(red.same_kind(blue))
    assert_true(red.same_kind(Mark(MARK_COLOR, String(""))))
    assert_false(red.same_kind(Mark(MARK_BOLD, String(""))))
    assert_false(red.same_kind(Mark(MARK_LINK, String("https://example.com"))))
    # DEFAULT_ALLOWED_MARKS holds the 7 pre-existing kinds (bits 0..6, includes Pill) and not Color.
    assert_equal(DEFAULT_ALLOWED_MARKS, 0x7F)
    assert_equal(DEFAULT_ALLOWED_MARKS & (1 << MARK_COLOR), 0)


def test_allow_marks_code_block_and_secure_gate_color() raises:
    """Non-HTML part of color_tests.rs allow_marks_code_block_and_secure_gate_color.
    The from_html_with_color and paste_html steps need the HTML parser (46.6) and are not ported here."""
    var e = RichEdit(String("red")).rich_on()
    e.allow_color(True)
    e.set_selection(0, 3)
    set_mark(e, Mark(MARK_BOLD))
    set_color(e, Optional[String](String("#ff0000")))
    assert_equal(len(_color_ranges(e)), 1)
    var bold_only = List[Mark]()
    bold_only.append(Mark(MARK_BOLD))
    bold_only.append(Mark(MARK_LINK, String("")))
    e.allow_marks(bold_only)
    assert_false(e.allows_mark(Mark(MARK_COLOR, String(""))))
    assert_false(e.allows_mark(Mark(MARK_COLOR, String("#ff0000"))))
    assert_equal(len(_color_ranges(e)), 0)
    assert_equal(len(e.marks), 1)
    assert_equal(e.marks[0].start, 0)
    assert_equal(e.marks[0].end, 3)
    assert_equal(e.marks[0].mark.kind, MARK_BOLD)

    e.set_selection(0, 3)
    set_color(e, Optional[String](String("#00ff00")))
    set_mark(e, Mark(MARK_COLOR, String("#00ff00")))
    toggle_mark(e, Mark(MARK_COLOR, String("#00ff00")))
    assert_equal(len(_color_ranges(e)), 0)

    # Allowing Color("") permits any colour.
    var any_color = List[Mark]()
    any_color.append(Mark(MARK_COLOR, String("")))
    var allowed = RichEdit(String("hi")).rich_on()
    allowed.allow_marks(any_color)
    assert_true(allowed.allows_mark(Mark(MARK_COLOR, String("#123456"))))
    allowed.set_selection(0, 2)
    set_color(allowed, Optional[String](String("#123456")))
    assert_true(active_color(allowed).value() == String("#123456"))

    # Code blocks strip colour and report None for active_color.
    var code = RichEdit(String("let x = 1;")).rich_on()
    code.allow_color(True)
    code.set_selection(0, 3)
    set_color(code, Optional[String](String("#ff0000")))
    var code_blocks = List[Block]()
    code_blocks.append(Block(BlockKind.Code, 0))
    code.set_blocks(code_blocks)
    assert_equal(len(_color_ranges(code)), 0)
    code.set_caret(3)
    set_color(code, Optional[String](String("#00ff00")))
    assert_false(active_color(code).__bool__())

    # Secure fields ignore colour.
    var sec = RichEdit(String("secret")).rich_on()
    sec.allow_color(True)
    sec.set_secure(True)
    sec.set_selection(0, 6)
    set_color(sec, Optional[String](String("#ff0000")))
    assert_equal(len(sec.marks), 0)
    assert_false(active_color(sec).__bool__())


def test_collapsed_caret_inherits_and_applies_pending_style() raises:
    var edit = RichEdit(String("a bcde\nfg")).rich_on()
    edit.allow_color(True)
    var marks = List[MarkRange]()
    marks.append(MarkRange(2, 9, Mark(MARK_BOLD)))
    marks.append(MarkRange(2, 4, Mark(MARK_COLOR, String("#ff0000"))))
    edit.set_marks(marks^)

    # The start edge does not inherit; an interior caret inherits both styles.
    edit.set_selection(2, 2)
    assert_equal(len(active_marks(edit)), 0)
    assert_false(has_mark(edit, Mark(MARK_BOLD)))
    edit.set_selection(4, 4)
    assert_true(has_mark(edit, Mark(MARK_BOLD)))
    assert_true(has_mark(edit, Mark(MARK_COLOR, String(""))))
    assert_true(active_color(edit).value() == String("#ff0000"))

    # Pending changes use the inherited style as their base and are consumed by insertion.
    set_mark(edit, Mark(MARK_ITALIC))
    set_color(edit, Optional[String](String("#00ff00")))
    remove_mark(edit, Mark(MARK_BOLD))
    toggle_mark(edit, Mark(MARK_ITALIC))
    assert_false(has_mark(edit, Mark(MARK_BOLD)))
    assert_false(has_mark(edit, Mark(MARK_ITALIC)))
    assert_true(active_color(edit).value() == String("#00ff00"))
    edit.insert(String("Y"))
    assert_equal(edit.text, String("a bcYde\nfg"))

    var bold_ranges = List[Tuple[Int, Int]]()
    var green_ranges = List[Tuple[Int, Int]]()
    for i in range(len(edit.marks)):
        ref mark = edit.marks[i]
        if mark.mark.kind == MARK_BOLD:
            bold_ranges.append((mark.start, mark.end))
        elif mark.mark.kind == MARK_COLOR and mark.mark.value == String("#00ff00"):
            green_ranges.append((mark.start, mark.end))
    assert_equal(len(bold_ranges), 2)
    assert_equal(bold_ranges[0][0], 2)
    assert_equal(bold_ranges[0][1], 4)
    assert_equal(bold_ranges[1][0], 5)
    assert_equal(bold_ranges[1][1], 10)
    assert_equal(len(green_ranges), 1)
    assert_equal(green_ranges[0][0], 4)
    assert_equal(green_ranges[0][1], 5)
    assert_false(has_mark(edit, Mark(MARK_BOLD)))
    assert_true(has_mark(edit, Mark(MARK_COLOR, String("#00ff00"))))

    # A line-start caret never inherits the mark spanning the newline.
    edit.set_selection(8, 8)
    assert_equal(len(active_marks(edit)), 0)


def test_insert_inherits_only_at_the_correct_caret_edges() raises:
    # Insertion at a mark's start does not inherit it.
    var at_start = RichEdit(String("abcd")).rich_on()
    var start_marks = List[MarkRange]()
    start_marks.append(MarkRange(1, 4, Mark(MARK_BOLD)))
    at_start.set_marks(start_marks^)
    at_start.set_selection(1, 1)
    at_start.insert(String("X"))
    assert_equal(at_start.text, String("aXbcd"))
    assert_equal(len(at_start.marks), 1)
    assert_equal(at_start.marks[0].start, 2)
    assert_equal(at_start.marks[0].end, 5)

    # Insertion at the trailing edge inherits the mark and joins its range.
    var at_end = RichEdit(String("abcd")).rich_on()
    var end_marks = List[MarkRange]()
    end_marks.append(MarkRange(1, 4, Mark(MARK_BOLD)))
    at_end.set_marks(end_marks^)
    at_end.set_selection(4, 4)
    at_end.insert(String("Y"))
    assert_equal(at_end.text, String("abcdY"))
    assert_equal(len(at_end.marks), 1)
    assert_equal(at_end.marks[0].start, 1)
    assert_equal(at_end.marks[0].end, 5)

    # A newline-spanning mark is split at a new line's start; an armed style still applies.
    var line_start = RichEdit(String("a\nb")).rich_on()
    var line_marks = List[MarkRange]()
    line_marks.append(MarkRange(0, 3, Mark(MARK_BOLD)))
    line_start.set_marks(line_marks^)
    line_start.set_selection(2, 2)
    line_start.insert(String("Z"))
    assert_equal(line_start.text, String("a\nZb"))
    assert_equal(len(line_start.marks), 2)
    assert_equal(line_start.marks[0].start, 0)
    assert_equal(line_start.marks[0].end, 2)
    assert_equal(line_start.marks[1].start, 3)
    assert_equal(line_start.marks[1].end, 4)

    var armed = RichEdit(String("a\nb")).rich_on()
    armed.set_selection(2, 2)
    set_mark(armed, Mark(MARK_ITALIC))
    armed.insert(String("W"))
    assert_equal(len(armed.marks), 1)
    assert_equal(armed.marks[0].start, 2)
    assert_equal(armed.marks[0].end, 3)
    assert_equal(armed.marks[0].mark.kind, MARK_ITALIC)


def test_collapsed_caret_heading_and_code_behavior() raises:
    var edit = RichEdit(String("H\ncd")).rich_on()
    var blocks = List[Block]()
    blocks.append(Block(BlockKind.Heading, 1))
    blocks.append(Block(BlockKind.Code, 0))
    edit.set_blocks(blocks)
    edit.set_selection(0, 0)
    assert_true(has_mark(edit, Mark(MARK_BOLD)))
    set_mark(edit, Mark(MARK_ITALIC))
    assert_true(has_mark(edit, Mark(MARK_BOLD)))
    assert_true(has_mark(edit, Mark(MARK_ITALIC)))
    edit.set_selection(2, 2)
    assert_equal(len(active_marks(edit)), 0)
    set_mark(edit, Mark(MARK_ITALIC))
    assert_false(has_mark(edit, Mark(MARK_ITALIC)))


def _copy_mark_ranges(src: List[MarkRange]) -> List[MarkRange]:
    var out = List[MarkRange]()
    for i in range(len(src)):
        out.append(MarkRange(src[i].start, src[i].end, Mark(src[i].mark.kind, String(src[i].mark.value))))
    return out^


def test_undo_redo_and_history_json_preserve_color() raises:
    # Port of color_tests.rs undo_redo_and_history_json_preserve_color. The invalid-hex
    # mutation check on the saved JSON is not ported (it edits the JSON value tree).
    var e = RichEdit(String("hello")).rich_on()
    e.allow_color(True)
    e.set_selection(0, 5)
    set_color(e, Optional[String](String("#d93025")))
    set_color(e, Optional[String](String("#1a73e8")))
    assert_true(active_color(e).value() == String("#1a73e8"))

    e.undo()
    assert_true(active_color(e).value() == String("#d93025"))
    e.undo()
    assert_false(Bool(active_color(e)))
    e.redo()
    assert_true(active_color(e).value() == String("#d93025"))
    e.redo()
    assert_true(active_color(e).value() == String("#1a73e8"))

    # Persisted JSON undo/redo history round-trips Mark::Color.
    var saved = to_string(history_json(e.text, e.history, 32, 64 * 1024).value())
    var restored = RichEdit(String("hello")).rich_on()
    restored.allow_color(True)
    restored.marks = _copy_mark_ranges(e.marks)
    restored.set_selection(0, 5)
    var now = HistMeta()
    now.anchor = 0
    now.focus = 5
    now.marks = _copy_mark_ranges(e.marks)
    var now_text = restored.text.copy()
    assert_true(restore_history_json_str(saved, now_text, now, restored.history))
    restored.undo()
    assert_true(active_color(restored).value() == String("#d93025"))
    restored.redo()
    assert_true(active_color(restored).value() == String("#1a73e8"))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
