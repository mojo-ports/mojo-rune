# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/multi_caret_tests.rs,
# for RichEdit only. Ported: dedupe and merge, add_caret_above/below with simultaneous typing and
# backspace/delete, add_next_occurrence (gap rules, word select), line-matched paste, Escape
# collapse, navigation merge, IME commit at every caret, secure guard, stale carets after a direct
# text assignment, rich paste and pill replace dropping extra carets, two-byte replacement, and
# undo/redo restoring every caret (simultaneous typing is one undo run).
# Ctrl+K at every caret (apply_command DeleteToEndOfLine) with undo/redo caret restore, and copy/cut
# via selected_text() and cut_selections() (EditOutcome has no copy field, so copy is a method).
# CRLF: add_caret_above/below and Ctrl+K never split a CRLF pair (mid-CRLF carets snap before
# the CR, selections that end mid-CRLF widen over it).
# History JSON: undo/redo caret restore through history_json and restore_history_json.
# The rich half of the 25k-line splice (blocks, marks, 1,000 carets, undo/redo). The plain-text
# half is in test_plain_multi_caret_25k.mojo.
# Not ported: affinity and preferred column (RichEdit has none), snapshot/restore and
# set_primary_with_saved_carets, Tab in code blocks, and browser keys.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_edit.commands import EditCmd, EditCmdKind
from rune_edit.html_export import Block, BlockKind
from rune_edit.ime import ImeEvent
from rune_edit.marks import MARK_BOLD, Mark, MarkRange
from rune_edit.rich_document import RichEdit
from rune_edit.single_line import Key


def _check(got: List[Tuple[Int, Int]], want: List[Tuple[Int, Int]]) raises:
    assert_equal(len(got), len(want))
    for i in range(len(got)):
        assert_equal(got[i][0], want[i][0])
        assert_equal(got[i][1], want[i][1])


def test_add_carets_deduplicates_merges_overlaps_and_keeps_abutting_selections() raises:
    var e = RichEdit(String("aaaa bbbb"))
    e.set_caret(0)
    assert_false(e.has_extra_carets())
    assert_false(e.add_selection(0, 0))
    assert_true(e.add_selection(5, 5))
    assert_true(e.has_extra_carets())
    var want: List[Tuple[Int, Int]] = [(0, 0), (5, 5)]
    _check(e.carets(), want)
    assert_false(e.add_selection(5, 5))

    # An overlapping selection merges into the primary, which keeps its identity.
    e.set_selection(1, 3)
    assert_true(e.add_selection(2, 4))
    var merged: List[Tuple[Int, Int]] = [(1, 4)]
    _check(e.carets(), merged)
    assert_false(e.has_extra_carets())

    # Abutting non-empty selections stay distinct.
    e.set_selection(0, 2)
    assert_true(e.add_selection(2, 4))
    var abutting: List[Tuple[Int, Int]] = [(0, 2), (2, 4)]
    _check(e.carets(), abutting)

    # A collapsed caret inside a selection merges into it: no change.
    assert_false(e.add_selection(1, 1))
    _check(e.carets(), abutting)


def test_add_caret_below_types_and_deletes_at_every_caret() raises:
    var e = RichEdit(String("alpha\nbeta\ngamma"))
    e.set_caret(2)
    assert_false(e.add_caret_above())
    assert_true(e.add_caret_below())
    assert_true(e.add_caret_below())
    assert_false(e.add_caret_below())
    var start: List[Tuple[Int, Int]] = [(2, 2), (8, 8), (13, 13)]
    _check(e.carets(), start)

    # Simultaneous typing.
    e.key_text(String("X"))
    e.key_text(String("Y"))
    assert_true(e.text == String("alXYpha\nbeXYta\ngaXYmma"))
    var typed: List[Tuple[Int, Int]] = [(4, 4), (12, 12), (19, 19)]
    _check(e.carets(), typed)

    # Simultaneous Backspace, then Delete.
    _ = e.key(Key.Backspace)
    assert_true(e.text == String("alXpha\nbeXta\ngaXmma"))
    _ = e.key(Key.Delete)
    assert_true(e.text == String("alXha\nbeXa\ngaXma"))


def test_add_next_occurrence_selects_word_then_matches_and_rejects_touching() raises:
    var e = RichEdit(String("foo bar foo baz foo"))
    e.set_caret(1)
    assert_true(e.add_next_occurrence())
    var one: List[Tuple[Int, Int]] = [(0, 3)]
    _check(e.carets(), one)
    assert_true(e.add_next_occurrence())
    var two: List[Tuple[Int, Int]] = [(0, 3), (8, 11)]
    _check(e.carets(), two)
    assert_true(e.add_next_occurrence())
    var three: List[Tuple[Int, Int]] = [(0, 3), (8, 11), (16, 19)]
    _check(e.carets(), three)
    assert_false(e.add_next_occurrence())

    # Line-matched paste distributes one line per caret, in document order.
    e.paste(String("one\ntwo\nthree"))
    assert_true(e.text == String("one bar two baz three"))
    var placed: List[Tuple[Int, Int]] = [(3, 3), (11, 11), (21, 21)]
    _check(e.carets(), placed)

    # A paste without a matching line count goes in full at every caret.
    e.paste(String("!"))
    assert_true(e.text == String("one! bar two! baz three!"))

    # First Escape collapses extra carets without blurring; the second blurs.
    assert_true(e.has_extra_carets())
    var esc1 = e.key(Key.Escape)
    assert_false(esc1.blur)
    assert_false(e.has_extra_carets())
    var esc2 = e.key(Key.Escape)
    assert_true(esc2.blur)


def test_add_next_occurrence_gap_rules_for_collapsed_carets_and_utf8() raises:
    var touch = RichEdit(String("foo bar foo"))
    var at_8: List[Tuple[Int, Int]] = [(0, 3), (8, 8)]
    touch.set_carets(at_8)
    assert_false(touch.add_next_occurrence())
    var at_11: List[Tuple[Int, Int]] = [(0, 3), (11, 11)]
    touch.set_carets(at_11)
    assert_false(touch.add_next_occurrence())

    var utf_gap = RichEdit(String("éfoo foo"))
    var utf_start: List[Tuple[Int, Int]] = [(6, 9), (0, 0)]
    utf_gap.set_carets(utf_start)
    assert_true(utf_gap.add_next_occurrence())
    var utf_want: List[Tuple[Int, Int]] = [(6, 9), (0, 0), (2, 5)]
    _check(utf_gap.carets(), utf_want)

    var phase = RichEdit(String("aaaaaa"))
    var phase_start: List[Tuple[Int, Int]] = [(0, 2), (3, 3)]
    phase.set_carets(phase_start)
    assert_false(phase.add_next_occurrence())

    var self_ov = RichEdit(String("ababa xaba"))
    var self_start: List[Tuple[Int, Int]] = [(7, 10), (0, 0)]
    self_ov.set_carets(self_start)
    assert_false(self_ov.add_next_occurrence())

    var word = RichEdit(String("foo bar"))
    word.set_caret(5)
    assert_true(word.add_next_occurrence())
    var bar: List[Tuple[Int, Int]] = [(4, 7)]
    _check(word.carets(), bar)


def test_navigation_merges_carets_and_ime_commit_replaces_at_each() raises:
    var e = RichEdit(String("ab\ncd"))
    e.set_caret(1)
    e.add_caret(4)
    _ = e.key(Key.Right, True)
    var sel: List[Tuple[Int, Int]] = [(1, 2), (4, 5)]
    _check(e.carets(), sel)

    # IME commit replaces at every active caret.
    e.ime(ImeEvent.commit(String("Z")))
    assert_true(e.text == String("aZ\ncZ"))

    # Moving every caret to the document start merges them into one caret at 0.
    for _ in range(5):
        _ = e.key(Key.Left)
    var zero: List[Tuple[Int, Int]] = [(0, 0)]
    _check(e.carets(), zero)
    assert_false(e.has_extra_carets())

    # Secure fields refuse extra carets and clear them.
    e.add_caret(2)
    assert_true(e.has_extra_carets())
    e.set_secure(True)
    assert_false(e.has_extra_carets())
    assert_false(e.add_selection(1, 1))


def test_stale_extra_carets_after_direct_text_assignment_are_clamped() raises:
    var e = RichEdit(String("héllo"))
    e.set_caret(0)
    e.add_caret(5)
    e.text = String("h")
    e.insert(String("x"))
    assert_true(e.text == String("xhx"))
    var both: List[Tuple[Int, Int]] = [(1, 1), (3, 3)]
    _check(e.carets(), both)

    # A stale offset inside a multi-byte character floors to its start.
    var f = RichEdit(String("abc"))
    f.set_caret(0)
    f.add_caret(2)
    f.text = String("aé")
    f.paste(String("y"))
    assert_true(f.text == String("yayé"))
    for c in f.carets():
        assert_true(c[0] <= f.text.byte_length())
        assert_true(c[1] <= f.text.byte_length())


def test_rich_paste_and_pill_replace_drop_extra_carets() raises:
    var e = RichEdit(String("hello world"))
    e.set_caret(0)
    e.add_caret(6)
    var marks = List[MarkRange]()
    marks.append(MarkRange(0, 1, Mark(MARK_BOLD)))
    e.paste_fragment(String("x"), marks^, List[Block](), List[Int]())
    assert_true(e.text == String("xhello world"))
    assert_false(e.has_extra_carets())
    e.insert(String("T"))
    assert_true(e.text == String("xThello world"))
    var caret: List[Tuple[Int, Int]] = [(2, 2)]
    _check(e.carets(), caret)

    var p = RichEdit(String("a b"))
    p.set_selection(0, 1)
    assert_true(p.add_selection(2, 3))
    p.replace_with_pill(0, 1, String("file:1"), String("@f"))
    assert_true(p.text == String("@f b"))
    assert_false(p.has_extra_carets())


def test_two_byte_replacement_under_two_carets_still_inserts_and_pastes() raises:
    var e = RichEdit(String("one\ntwo"))
    e.set_caret(0)
    e.add_caret(7)
    e.text = String("é")
    e.insert(String("y"))
    assert_true(e.text == String("yéy"))
    var want: List[Tuple[Int, Int]] = [(1, 1), (4, 4)]
    _check(e.carets(), want)

    var f = RichEdit(String("one\ntwo"))
    f.set_caret(0)
    f.add_caret(7)
    f.text = String("é")
    f.paste(String("z"))
    assert_true(f.text == String("zéz"))
    _check(f.carets(), want)


def test_simultaneous_typing_undo_and_redo_restore_every_caret() raises:
    var e = RichEdit(String("alpha\nbeta\ngamma"))
    e.set_caret(2)
    assert_false(e.add_caret_above())
    assert_true(e.add_caret_below())
    assert_true(e.add_caret_below())
    assert_false(e.add_caret_below())
    e.key_text(String("X"))
    e.key_text(String("Y"))
    assert_true(e.text == String("alXYpha\nbeXYta\ngaXYmma"))
    var typed: List[Tuple[Int, Int]] = [(4, 4), (12, 12), (19, 19)]
    _check(e.carets(), typed)

    # Single undo restores both text and all three caret positions.
    e.undo()
    assert_true(e.text == String("alpha\nbeta\ngamma"))
    var start: List[Tuple[Int, Int]] = [(2, 2), (8, 8), (13, 13)]
    _check(e.carets(), start)

    # Redo restores text and all three caret positions.
    e.redo()
    assert_true(e.text == String("alXYpha\nbeXYta\ngaXYmma"))
    _check(e.carets(), typed)

    _ = e.key(Key.Backspace)
    assert_true(e.text == String("alXpha\nbeXta\ngaXmma"))
    _ = e.key(Key.Delete)
    assert_true(e.text == String("alXha\nbeXa\ngaXma"))


def test_ctrl_k_kills_to_eol_then_each_line_break_and_undo_redo_restore_carets() raises:
    var e = RichEdit(String("alpha one\nbeta two\ngamma three"))
    e.set_caret(5)
    e.add_caret(14)
    e.add_caret(24)
    var kill = String("")
    var to_eol = EditCmd(EditCmdKind.DeleteToEndOfLine, False)

    # First Ctrl+K kills to the end of each line in one undo step.
    _ = e.apply_command(to_eol, kill, False, True)
    assert_true(e.text == String("alpha\nbeta\ngamma"))
    var first_kill: List[Tuple[Int, Int]] = [(5, 5), (10, 10), (16, 16)]
    _check(e.carets(), first_kill)

    # Second Ctrl+K at each line end removes that line break.
    _ = e.apply_command(to_eol, kill, False, True)
    assert_true(e.text == String("alphabetagamma"))
    var line_breaks: List[Tuple[Int, Int]] = [(5, 5), (9, 9), (14, 14)]
    _check(e.carets(), line_breaks)

    e.undo()
    assert_true(e.text == String("alpha\nbeta\ngamma"))
    _check(e.carets(), first_kill)
    e.undo()
    assert_true(e.text == String("alpha one\nbeta two\ngamma three"))
    var original: List[Tuple[Int, Int]] = [(5, 5), (14, 14), (24, 24)]
    _check(e.carets(), original)
    e.redo()
    assert_true(e.text == String("alpha\nbeta\ngamma"))
    _check(e.carets(), first_kill)
    e.redo()
    assert_true(e.text == String("alphabetagamma"))
    _check(e.carets(), line_breaks)

    # Multibyte text: every caret stays on a char boundary, and undo/redo restore both carets.
    var u = RichEdit(String("héllo world\nfóo bar"))
    u.set_caret(3)
    u.add_caret(16)
    _ = u.apply_command(to_eol, kill, False, True)
    assert_true(u.text == String("hé\nfó"))
    var utf: List[Tuple[Int, Int]] = [(3, 3), (7, 7)]
    _check(u.carets(), utf)
    u.undo()
    assert_true(u.text == String("héllo world\nfóo bar"))
    var utf_start: List[Tuple[Int, Int]] = [(3, 3), (16, 16)]
    _check(u.carets(), utf_start)
    u.redo()
    assert_true(u.text == String("hé\nfó"))
    _check(u.carets(), utf)


def test_add_caret_vertical_and_ctrl_k_never_split_crlf() raises:
    # "abcd"=0..4, "\r\n"=4..6, "ef"=6..8, "\r\n"=8..10, ""=10..10, "\r\n"=10..12, "ghi"=12..15.
    var e = RichEdit(String("abcd\r\nef\r\n\r\nghi"))
    e.set_caret(4)
    assert_true(e.add_caret_below())
    assert_true(e.add_caret_below())
    assert_true(e.add_caret_below())
    assert_false(e.add_caret_below())
    var down: List[Tuple[Int, Int]] = [(4, 4), (8, 8), (10, 10), (12, 12)]
    _check(e.carets(), down)

    # Stepping up from a longer line clamps before the CRLF.
    var up = RichEdit(String("abcd\r\nef\r\nghi"))
    up.set_caret(13)
    assert_true(up.add_caret_above())
    assert_true(up.add_caret_above())
    var up_want: List[Tuple[Int, Int]] = [(13, 13), (2, 2), (8, 8)]
    _check(up.carets(), up_want)

    # A mid-CRLF caret snaps before its CR for the column and the line it starts from.
    var mid_down = RichEdit(String("abcd\r\nef\r\nghi"))
    mid_down.set_caret(5)
    assert_true(mid_down.add_caret_below())
    var mid_down_want: List[Tuple[Int, Int]] = [(5, 5), (8, 8)]
    _check(mid_down.carets(), mid_down_want)

    var mid_up = RichEdit(String("abcd\r\nef\r\nghi"))
    mid_up.set_caret(9)
    assert_true(mid_up.add_caret_above())
    var mid_up_want: List[Tuple[Int, Int]] = [(9, 9), (2, 2)]
    _check(mid_up.carets(), mid_up_want)

    # Multi-byte UTF-8 and a CRLF line: the target clamps before the CR.
    var utf8 = RichEdit(String("ééé\r\na\r\n"))
    utf8.set_caret(6)
    assert_true(utf8.add_caret_below())
    var utf8_want: List[Tuple[Int, Int]] = [(6, 6), (9, 9)]
    _check(utf8.carets(), utf8_want)

    # Two-step Ctrl+K on CRLF: the first strips the text before each CRLF, the second removes
    # the CRLF whole.
    var k = RichEdit(String("ab1\r\ncd2\r\nef3"))
    var k_carets: List[Tuple[Int, Int]] = [(2, 2), (7, 7), (12, 12)]
    k.set_carets(k_carets)
    var kill = String("")
    var to_eol = EditCmd(EditCmdKind.DeleteToEndOfLine, False)
    _ = k.apply_command(to_eol, kill, False, True)
    assert_true(k.text == String("ab\r\ncd\r\nef"))
    var k_first: List[Tuple[Int, Int]] = [(2, 2), (6, 6), (10, 10)]
    _check(k.carets(), k_first)
    _ = k.apply_command(to_eol, kill, False, True)
    assert_true(k.text == String("abcdef"))
    var k_second: List[Tuple[Int, Int]] = [(2, 2), (4, 4), (6, 6)]
    _check(k.carets(), k_second)
    k.undo()
    assert_true(k.text == String("ab\r\ncd\r\nef"))
    _check(k.carets(), k_first)
    k.undo()
    assert_true(k.text == String("ab1\r\ncd2\r\nef3"))
    k.redo()
    k.redo()
    assert_true(k.text == String("abcdef"))

    # Collapsed mid-CRLF carets, including two that overlap the same CRLF, delete it atomically.
    var kill_modes: List[EditCmd] = [
        EditCmd(EditCmdKind.DeleteToEndOfLine, False),
        EditCmd(EditCmdKind.DeleteToEndOfParagraph, False),
    ]
    for mode in kill_modes:
        var m = RichEdit(String("ab\r\ncd\r\nef"))
        var m_carets: List[Tuple[Int, Int]] = [(2, 2), (3, 3), (7, 7)]
        m.set_carets(m_carets)
        _ = m.apply_command(mode, kill, False, True)
        assert_true(m.text == String("abcdef"))
        var m_want: List[Tuple[Int, Int]] = [(2, 2), (4, 4)]
        _check(m.carets(), m_want)

    # A non-collapsed selection that ends mid-CRLF widens over the whole CRLF.
    var s = RichEdit(String("a\r\nb"))
    var s_carets: List[Tuple[Int, Int]] = [(1, 2), (4, 4)]
    s.set_carets(s_carets)
    _ = s.apply_command(to_eol, kill, False, True)
    assert_true(s.text == String("ab"))
    var s_want: List[Tuple[Int, Int]] = [(1, 1), (2, 2)]
    _check(s.carets(), s_want)

    # Backspace over a selection that starts mid-CRLF widens back over the CRLF.
    var bs = RichEdit(String("a\r\nb"))
    var bs_carets: List[Tuple[Int, Int]] = [(2, 3), (0, 0)]
    bs.set_carets(bs_carets)
    _ = bs.key(Key.Backspace)
    assert_true(bs.text == String("ab"))
    var bs_want: List[Tuple[Int, Int]] = [(1, 1), (0, 0)]
    _check(bs.carets(), bs_want)


def _padded5(i: Int) -> String:
    var digits = String(i)
    var out = String("")
    for _ in range(5 - digits.byte_length()):
        out += "0"
    return out + digits


def test_rich_25k_line_multi_caret_splice_and_undo() raises:
    # Rich half of the 25k-line splice: 25,000 lines with quote blocks on odd lines, a heading
    # at line 1, a code line at 12,501, and 1,000 bold tokens, each selected by its own caret.
    # Inserting "X\nY" at every caret is one undo step that adds 1,000 lines and keeps the marks.
    var big = String("")
    var tok_ranges = List[Tuple[Int, Int]]()
    for i in range(25000):
        if i > 0:
            big += "\n"
        big += "l" + _padded5(i) + " "
        if i % 25 == 0:
            var ts = big.byte_length()
            big += "tok"
            tok_ranges.append((ts, big.byte_length()))
        else:
            big += "---"
    assert_equal(len(tok_ranges), 1000)

    var blocks = List[Block]()
    for i in range(25000):
        if i % 2 == 1:
            blocks.append(Block(BlockKind.Quote))
        else:
            blocks.append(Block())
    blocks[1] = Block(BlockKind.Heading, 1)
    blocks[12501] = Block(BlockKind.Code)
    var marks = List[MarkRange]()
    for r in tok_ranges:
        marks.append(MarkRange(r[0], r[1], Mark(MARK_BOLD)))

    var e = RichEdit.from_parts(big.copy(), marks^, blocks)
    e.set_carets(tok_ranges)
    assert_equal(len(e.carets()), 1000)
    e.insert(String("X\nY"))
    # "X\nY" is three bytes, the same as "tok", so the byte length is unchanged.
    assert_equal(e.text.byte_length(), big.byte_length())

    var after = e.blocks_dense()
    assert_equal(len(after), 26000)
    assert_true(after[2] == Block(BlockKind.Heading, 1))
    assert_true(after[4] == Block(BlockKind.Quote))
    assert_true(after[13002] == Block(BlockKind.Code))
    assert_equal(e.mark_count(), 1000)
    for i in range(e.mark_count()):
        ref m = e.marks[i]
        assert_true(m.mark.kind == MARK_BOLD)
        assert_true(String(e.text[byte=m.start:m.end]) == String("X\nY"))

    # One undo restores the text, the 25,000 lines with their blocks, and the 1,000 marks.
    e.undo()
    assert_true(e.text == big)
    assert_equal(len(e.blocks_dense()), 25000)
    assert_equal(e.mark_count(), 1000)
    e.redo()
    var redone = e.blocks_dense()
    assert_equal(len(redone), 26000)
    assert_true(redone[13002] == Block(BlockKind.Code))
    assert_equal(e.mark_count(), 1000)


def test_history_json_round_trip_preserves_secondary_carets() raises:
    var e = RichEdit(String("alpha\nbeta\ngamma"))
    e.set_caret(2)
    assert_true(e.add_caret_below())
    assert_true(e.add_caret_below())
    e.key_text(String("X"))
    e.key_text(String("Y"))
    _ = e.key(Key.Backspace)
    _ = e.key(Key.Delete)
    assert_true(e.text == String("alXha\nbeXa\ngaXma"))

    # Backspace and Delete join one undo run, so one undo returns to the typed state with its
    # three caret positions. The JSON keeps those positions.
    var saved = e.history_json(128, 1 << 20)
    assert_true(saved.__bool__())
    var restored = RichEdit(String("alXha\nbeXa\ngaXma"))
    var stale: List[Tuple[Int, Int]] = [(3, 3), (9, 9), (14, 14)]
    restored.set_carets(stale)
    assert_true(restored.restore_history_json(saved.value()))
    restored.undo()
    assert_true(restored.text == String("alXYpha\nbeXYta\ngaXYmma"))
    var typed: List[Tuple[Int, Int]] = [(4, 4), (12, 12), (19, 19)]
    _check(restored.carets(), typed)

    # Secure fields keep no history JSON.
    var secret = RichEdit(String("abc"))
    secret.key_text(String("x"))
    secret.set_secure(True)
    assert_false(secret.history_json(8, 1 << 20).__bool__())


def test_copy_and_cut_join_every_selection_and_cut_is_one_undo_step() raises:
    var e = RichEdit(String("one! bar two! baz three!"))
    var sel: List[Tuple[Int, Int]] = [(0, 3), (9, 12)]
    e.set_carets(sel.copy())

    # Copy joins the non-empty selections in document order with a newline.
    assert_true(e.selected_text() == String("one\ntwo"))

    # Cut copies them and deletes them together; one undo restores text and both selections.
    var cut = e.cut_selections()
    assert_true(cut == String("one\ntwo"))
    assert_true(e.text == String("! bar ! baz three!"))
    e.undo()
    assert_true(e.text == String("one! bar two! baz three!"))
    assert_true(e.has_extra_carets())
    _check(e.carets(), sel)

    # A collapsed caret is left alone by cut and copies nothing.
    var none = RichEdit(String("abc"))
    none.set_caret(1)
    assert_true(none.selected_text() == String(""))
    assert_true(none.cut_selections() == String(""))
    assert_true(none.text == String("abc"))

    # Secure fields copy and cut nothing.
    var secret = RichEdit(String("abc"))
    secret.set_secure(True)
    secret.set_selection(0, 2)
    assert_true(secret.selected_text() == String(""))
    assert_true(secret.cut_selections() == String(""))
    assert_true(secret.text == String("abc"))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
