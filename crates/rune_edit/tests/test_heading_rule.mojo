# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/heading_rule_tests.rs
# Ported: heading level clamping and same-kind, heading toggle/undo, heading Bold rules, heading
# Enter/Backspace, allow_blocks gating (no insert_rule), HTML round trip with headings and rules.
# Not ported: heading_size and the display-spec test (rich_display_specs/flatten_spans are
# layout-side). The horizontal-rule test and the history_json clauses are ported below. Cmd+B is
# covered by mark_ops tests.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_edit.html_export import Block, BlockKind
from rune_edit.html_parse import from_html, paste_html
from rune_edit.html_serialize import to_html
from rune_edit.mark_ops import active_marks, has_mark, remove_mark, set_mark, toggle_mark
from rune_edit.marks import MARK_BOLD, MARK_ITALIC, Mark, MarkRange
from rune_edit.rich_document import RichEdit
from rune_edit.single_line import Key


def _h(level: Int) -> Block:
    return Block(BlockKind.Heading, level)


def _p() -> Block:
    return Block()


def _rule() -> Block:
    return Block(BlockKind.Rule)


def _blocks(e: RichEdit, *want: Block) -> Bool:
    var got = e.blocks_dense()
    if len(got) != len(want):
        return False
    for i in range(len(want)):
        if got[i] != want[i]:
            return False
    return True


def test_heading_levels_clamp_and_same_kind_distinguishes_levels() raises:
    assert_true(Block(BlockKind.Heading, 0) == _h(1))
    assert_true(Block(BlockKind.Heading, 9) == _h(6))
    assert_true(Block(BlockKind.Heading, 99).level == 6)
    var blocks = List[Block]()
    blocks.append(Block(BlockKind.Heading, 0))
    blocks.append(Block(BlockKind.Heading, 99))
    var e = RichEdit.from_parts(String("a\nb"), List[MarkRange](), blocks)
    assert_true(_blocks(e, _h(1), _h(6)))


def test_heading_toggle_switches_levels_resets_and_round_trips_blocks() raises:
    var e = RichEdit(String("Title\nBody")).rich_on()
    e.set_caret(0)
    e.toggle_block(_h(1))
    assert_true(_blocks(e, _h(1), _p()))
    assert_true(e.active_block() == _h(1))

    e.toggle_block(_h(2))
    assert_true(_blocks(e, _h(2), _p()))
    e.toggle_block(_h(2))
    assert_true(_blocks(e, _p(), _p()))

    e.undo()
    assert_true(_blocks(e, _h(2), _p()))
    e.undo()
    assert_true(_blocks(e, _h(1), _p()))
    e.undo()
    assert_true(_blocks(e, _p(), _p()))
    e.redo()
    assert_true(_blocks(e, _h(1), _p()))

    var saved = e.blocks_dense()
    var restored = RichEdit(String("Title\nBody")).rich_on()
    restored.set_blocks(saved)
    assert_true(_blocks(restored, _h(1), _p()))


def test_heading_reports_bold_active_and_ignores_bold_toggle_while_keeping_other_marks() raises:
    var e = RichEdit(String("Title\nBody")).rich_on()
    e.set_caret(2)
    e.toggle_block(_h(1))

    assert_true(has_mark(e, Mark(MARK_BOLD)))
    var active = active_marks(e)
    assert_equal(len(active), 1)
    assert_equal(active[0].kind, MARK_BOLD)

    e.set_selection(0, 5)
    assert_true(has_mark(e, Mark(MARK_BOLD)))

    var hist_before = e.history_json(32, 64 * 1024)
    toggle_mark(e, Mark(MARK_BOLD))
    remove_mark(e, Mark(MARK_BOLD))
    set_mark(e, Mark(MARK_BOLD))
    assert_true(has_mark(e, Mark(MARK_BOLD)))
    assert_equal(len(e.marks), 0)
    assert_true(e.history_json(32, 64 * 1024).value() == hist_before.value())

    toggle_mark(e, Mark(MARK_ITALIC))
    assert_true(has_mark(e, Mark(MARK_BOLD)))
    assert_true(has_mark(e, Mark(MARK_ITALIC)))
    assert_equal(len(e.marks), 1)
    assert_equal(e.marks[0].start, 0)
    assert_equal(e.marks[0].end, 5)
    assert_equal(e.marks[0].mark.kind, MARK_ITALIC)

    e.toggle_block(_h(1))
    assert_true(e.active_block() == _p())
    assert_false(has_mark(e, Mark(MARK_BOLD)))
    assert_true(has_mark(e, Mark(MARK_ITALIC)))

    e.set_caret(0)
    e.set_block(_h(2))
    e.set_selection(0, e.text.byte_length())
    assert_false(has_mark(e, Mark(MARK_BOLD)))
    toggle_mark(e, Mark(MARK_BOLD))
    assert_true(has_mark(e, Mark(MARK_BOLD)))
    var body_bold = False
    var heading_bold = False
    for i in range(len(e.marks)):
        if e.marks[i].mark.kind == MARK_BOLD:
            if String(e.text[byte=e.marks[i].start : e.marks[i].end]) == "Body":
                body_bold = True
            if e.marks[i].start < 5:
                heading_bold = True
    assert_true(body_bold)
    assert_false(heading_bold)
    toggle_mark(e, Mark(MARK_BOLD))
    assert_false(has_mark(e, Mark(MARK_BOLD)))
    for i in range(len(e.marks)):
        assert_true(e.marks[i].mark.kind != MARK_BOLD)

    var no_bold = RichEdit(String("Title")).rich_on()
    var only_italic = List[Mark]()
    only_italic.append(Mark(MARK_ITALIC))
    no_bold.allow_marks(only_italic)
    no_bold.set_block(_h(1))
    assert_false(has_mark(no_bold, Mark(MARK_BOLD)))


def test_heading_enter_starts_paragraph_and_backspace_at_start_unwraps_to_body() raises:
    var e = RichEdit(String("Title")).rich_on()
    e.set_block(_h(1))
    e.set_caret(5)

    var out = e.key(Key.Enter)
    assert_false(out.submit)
    assert_equal(e.text, "Title\n")
    assert_true(_blocks(e, _h(1), _p()))
    assert_false(has_mark(e, Mark(MARK_BOLD)))

    e.key_text(String("body"))
    assert_equal(e.text, "Title\nbody")
    assert_equal(len(e.marks), 0)

    var mid = RichEdit(String("HelloWorld")).rich_on()
    mid.set_block(_h(2))
    mid.set_caret(5)
    _ = mid.key(Key.Enter)
    assert_equal(mid.text, "Hello\nWorld")
    assert_true(_blocks(mid, _h(2), _p()))

    var empty = RichEdit(String("")).rich_on()
    empty.set_block(_h(3))
    _ = empty.key(Key.Enter)
    assert_equal(empty.text, "")
    assert_true(_blocks(empty, _p()))

    var soft = RichEdit(String("Line1")).rich_on()
    soft.set_block(_h(1))
    soft.set_caret(5)
    _ = soft.key(Key.Enter, True)
    assert_equal(soft.text, "Line1\n")
    assert_true(_blocks(soft, _h(1), _h(1)))
    assert_equal(len(soft.soft_breaks), 1)
    assert_equal(soft.soft_breaks[0], 1)
    _ = soft.key(Key.Backspace)
    assert_equal(soft.text, "Line1")
    assert_true(_blocks(soft, _h(1)))
    assert_equal(len(soft.soft_breaks), 0)

    var bb = List[Block]()
    bb.append(_p())
    bb.append(_h(1))
    var bs = RichEdit.from_parts(String("intro\nHeading"), List[MarkRange](), bb)
    bs.set_caret(6)
    _ = bs.key(Key.Backspace)
    assert_equal(bs.text, "intro\nHeading")
    assert_true(_blocks(bs, _p(), _p()))
    bs.undo()
    assert_true(_blocks(bs, _p(), _h(1)))
    bs.redo()
    _ = bs.key(Key.Backspace)
    assert_equal(bs.text, "introHeading")
    assert_true(_blocks(bs, _p()))


def test_allow_blocks_gates_headings_per_level_and_rules() raises:
    var e = RichEdit(String("a\nb")).rich_on()
    var allowed = List[Block]()
    allowed.append(_h(1))
    allowed.append(_h(2))
    allowed.append(_h(3))
    allowed.append(Block(BlockKind.Quote))
    e.allow_blocks(allowed)
    assert_true(e.allows_block(_h(1)))
    assert_true(e.allows_block(_h(3)))
    assert_false(e.allows_block(_h(4)))
    assert_false(e.allows_block(_rule()))

    e.set_caret(0)
    e.toggle_block(_h(4))
    assert_true(e.blocks.get(0) == _p())
    e.toggle_block(_h(2))
    assert_true(e.blocks.get(0) == _h(2))

    var dest = RichEdit(String("")).rich_on()
    var only_h2 = List[Block]()
    only_h2.append(_h(2))
    dest.allow_blocks(only_h2)
    paste_html(dest, String("<h2>Keep</h2><h4>Drop</h4><hr><p>End</p>"), String("Keep\nDrop\nEnd"))
    assert_true(_blocks(dest, _h(2), _p(), _p(), _p()))

    var no_h = RichEdit(String("plain")).rich_on()
    var only_quote = List[Block]()
    only_quote.append(Block(BlockKind.Quote))
    no_h.allow_blocks(only_quote)
    no_h.toggle_block(_h(1))
    assert_true(_blocks(no_h, _p()))


def test_html_round_trip_for_headings_and_rules() raises:
    var html = String(
        "<h1>One</h1><h2>Two <em>em</em></h2><h3>Three</h3><h4>Four</h4><h5>Five</h5><h6>Six</h6><hr><p>Body</p><hr>"
    )
    var e = from_html(html)
    assert_equal(e.text, "One\nTwo em\nThree\nFour\nFive\nSix\n\nBody\n")
    assert_true(
        _blocks(e, _h(1), _h(2), _h(3), _h(4), _h(5), _h(6), _rule(), _p(), _rule())
    )
    assert_equal(len(e.marks), 1)
    assert_equal(e.marks[0].start, 8)
    assert_equal(e.marks[0].end, 10)
    assert_equal(e.marks[0].mark.kind, MARK_ITALIC)
    assert_equal(to_html(e), html)

    var hrs = from_html(String("<hr><hr><p>after</p>"))
    assert_equal(hrs.text, "\n\nafter")
    assert_true(_blocks(hrs, _rule(), _rule(), _p()))
    assert_equal(to_html(hrs), "<hr><hr><p>after</p>")

    var solo = from_html(String("<hr>"))
    assert_equal(solo.text, "")
    assert_true(_blocks(solo, _rule()))
    assert_equal(to_html(solo), "<hr>")

    var bad_blocks = List[Block]()
    bad_blocks.append(_rule())
    var bad = RichEdit.from_parts(String("not empty"), List[MarkRange](), bad_blocks)
    assert_true(_blocks(bad, _p()))


    var h = RichEdit(String("Title")).rich_on()
    h.set_block(_h(2))
    h.set_caret(5)
    h.insert_rule()
    var json = h.history_json(32, 64 * 1024)
    assert_true(Bool(json))
    var loaded = RichEdit.from_parts(h.text.copy(), List[MarkRange](), h.blocks_dense())
    assert_true(loaded.restore_history_json(json.value()))
    loaded.undo()
    assert_equal(loaded.text, "Title")
    assert_true(_blocks(loaded, _h(2)))
    loaded.redo()
    assert_equal(loaded.text, "Title\n\n")
    assert_true(_blocks(loaded, _h(2), _rule(), _p()))


def test_horizontal_rule_insertion_caret_stepping_deletion_and_undo() raises:
    var e = RichEdit(String("above")).rich_on()
    e.set_caret(5)
    e.insert_rule()
    assert_equal(e.text, "above\n\n")
    assert_true(_blocks(e, _p(), _rule(), _p()))
    assert_equal(e.range()[0], 7)
    assert_equal(e.range()[1], 7)

    e.key_text(String("below"))
    assert_equal(e.text, "above\n\nbelow")
    assert_true(_blocks(e, _p(), _rule(), _p()))

    e.set_caret(5)
    _ = e.key(Key.Right)
    assert_equal(e.range()[0], 7)
    _ = e.key(Key.Left)
    assert_equal(e.range()[0], 5)

    e.set_caret(6)
    assert_true(e.range()[0] != 6)

    e.set_caret(7)
    _ = e.key(Key.Backspace)
    assert_equal(e.text, "above\nbelow")
    assert_true(_blocks(e, _p(), _p()))
    assert_equal(e.range()[0], 6)
    e.undo()
    assert_equal(e.text, "above\n\nbelow")
    assert_true(_blocks(e, _p(), _rule(), _p()))

    e.set_caret(5)
    _ = e.key(Key.Delete)
    assert_equal(e.text, "above\nbelow")
    assert_true(_blocks(e, _p(), _p()))
    e.undo()
    assert_true(_blocks(e, _p(), _rule(), _p()))

    var tb = List[Block]()
    tb.append(_p())
    tb.append(_rule())
    var trailing = RichEdit.from_parts(String("top\n"), List[MarkRange](), tb)
    assert_equal(trailing.range()[0], 3)
    assert_equal(trailing.range()[1], 3)
    _ = trailing.key(Key.Right)
    assert_equal(trailing.text, "top\n\n")
    assert_true(_blocks(trailing, _p(), _rule(), _p()))
    assert_equal(trailing.range()[0], 5)
    trailing.undo()
    assert_equal(trailing.text, "top\n")
    assert_true(_blocks(trailing, _p(), _rule()))

    var empty = RichEdit(String("")).rich_on()
    empty.insert_rule()
    assert_equal(empty.text, "\n")
    assert_true(_blocks(empty, _rule(), _p()))
    assert_equal(empty.range()[0], 1)
    empty.undo()
    assert_equal(empty.text, "")
    assert_true(_blocks(empty, _p()))

    var keep = RichEdit(String("keep")).rich_on()
    keep.set_caret(4)
    keep.toggle_block(_rule())
    assert_equal(keep.text, "keep\n\n")
    assert_true(_blocks(keep, _p(), _rule(), _p()))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
