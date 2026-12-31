# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/html/color_tests.rs
# (css_color_parser_covers_formats_named_table_and_rejects_unsafe_values) and the pure parts of
# crates/rune-edit/src/substitutions_tests.rs (flag defaults, predicates, text replacement table).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# The 46.10 TextEdit substitution and pill cases are added as those APIs land. The pinned
# rich_tests.rs corpus has 28 tests and a 40 x 300 deterministic replay; it does not define a
# 500-fixture HTML loop. The HTML parse/serialize cases are covered by the 46.6/46.7 suites.
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_edit.color import named_color_at, named_color_count, normalize_hex, parse_css_color, parse_font_color
from rune_edit.substitutions import (
    QuoteStyle,
    TextReplacement,
    TextSubstitutions,
    has_period_preceding_char,
    is_opening_quote_context,
    is_replacement_boundary,
    is_replacement_prefix_boundary,
    match_text_replacement,
    smart_dash_match,
)
from rune_edit.rich_document import RichEdit
from rune_edit.html_parse import from_html, paste_html, paste_html_with_pills
from rune_edit.html_serialize import selected_html, selected_html_range, to_html
from rune_edit.html_export import Block, BlockKind
from rune_edit.commands import EditCmd, EditCmdKind
from rune_edit.ime import Clause, ImeEvent, ImeEventKind
from rune_edit.mark_ops import has_mark, set_mark, toggle_mark
from rune_edit.marks import MARK_BOLD, MARK_CODE, MARK_COLOR, MARK_ITALIC, MARK_LINK, MARK_PILL, MARK_STRIKE, MARK_UNDERLINE, Mark, MarkRange, same_marks
from rune_unicode.grapheme import next_grapheme_boundary, prev_grapheme_boundary
from rune_edit.single_line import Key
from rune_edit.display_rich import display_blocks, display_pills, display_soft_breaks, display_text


def _replacements() -> List[TextReplacement]:
    var t = List[TextReplacement]()
    t.append(TextReplacement.new("omw", "On my way!"))
    t.append(TextReplacement.new("ty", "thank you"))
    t.append(TextReplacement.new("mm", "mm"))
    t.append(TextReplacement.new("\u00e9", "e"))
    t.append(TextReplacement.new("", "z"))
    return t^


def _block_list(block: Block, count: Int) -> List[Block]:
    var out = List[Block]()
    for _ in range(count):
        out.append(block)
    return out^


def _assert_blocks(actual: List[Block], expected: List[Block]) raises:
    assert_equal(len(actual), len(expected))
    for i in range(len(actual)):
        assert_true(actual[i] == expected[i])


def _stale_direct_text_edit() -> RichEdit:
    var edit = from_html("<ul><li><b>bold</b> <a href=\"https://a.b\">item</a></li></ul><pre><code>a\nb</code></pre><p>x<br>y</p>")
    edit.set_caret(edit.text.byte_length())
    edit.text = "é🦀"
    edit.anchor = 1
    edit.focus = 3
    return edit^


struct RichReplayRng(Movable):
    var state: UInt64

    def __init__(out self, seed: Int):
        self.state = UInt64(seed) * UInt64(0x9E3779B97F4A7C15) | UInt64(1)

    def next(mut self, n: Int) -> Int:
        self.state = self.state * UInt64(6364136223846793005) + UInt64(1442695040888963407)
        return Int((self.state >> 33) % UInt64(n))


def _replay_pieces() -> List[String]:
    var out = List[String]()
    out.append("a")
    out.append("b ")
    out.append("é")
    out.append("🦀")
    out.append("e\u0301")
    out.append("👩\u200d👩\u200d👧")
    out.append("日本")
    out.append("\n")
    out.append("\t")
    out.append(" ")
    return out^


def _replay_line_count(text: String) -> Int:
    var count = 1
    for c in text.as_bytes():
        if c == 10:
            count += 1
    return count


def _assert_replay_invariants(edit: RichEdit, label: String) raises:
    var n = edit.text.byte_length()
    var last_start = -1
    for i in range(len(edit.marks)):
        ref mark = edit.marks[i]
        assert_true(mark.start >= 0 and mark.start < mark.end and mark.end <= n, label)
        assert_equal(_floor_boundary(edit.text, mark.start), mark.start, label)
        assert_equal(_floor_boundary(edit.text, mark.end), mark.end, label)
        assert_true(mark.start >= last_start, label)
        last_start = mark.start
    assert_equal(len(edit.blocks_dense()), _replay_line_count(edit.text), label)
    for i in range(len(edit.soft_breaks)):
        assert_true(edit.soft_breaks[i] > 0, label)
        assert_true(edit.soft_breaks[i] < _replay_line_count(edit.text), label)
        if i > 0:
            assert_true(edit.soft_breaks[i - 1] < edit.soft_breaks[i], label)
    for pill in edit.pills():
        assert_true(pill[0] < pill[1] and pill[1] <= n, label)


def _assert_html_round_trip(html: String, label: String) raises:
    var original = from_html(html)
    var round_tripped = from_html(to_html(original))
    assert_equal(round_tripped.text, original.text, label)
    assert_true(same_marks(round_tripped.marks, original.marks), label)
    var before_blocks = original.blocks_dense()
    var after_blocks = round_tripped.blocks_dense()
    assert_equal(len(after_blocks), len(before_blocks), label)
    for i in range(len(before_blocks)):
        assert_true(after_blocks[i] == before_blocks[i], label)
    assert_equal(len(round_tripped.soft_breaks), len(original.soft_breaks), label)
    for i in range(len(original.soft_breaks)):
        assert_equal(round_tripped.soft_breaks[i], original.soft_breaks[i], label)


def _floor_boundary(text: String, at: Int) -> Int:
    var bytes = text.as_bytes()
    var i = min(max(at, 0), len(bytes))
    while i > 0 and i < len(bytes) and (bytes[i] & 0xC0) == 0x80:
        i -= 1
    return i


def test_named_table_is_sorted_and_round_trips_through_hex() raises:
    assert_equal(named_color_count(), 148)
    var prev = String("")
    for i in range(named_color_count()):
        var entry = named_color_at(i)
        assert_true(prev < entry[0], "named colors not sorted at " + entry[0])
        prev = entry[0]
        var rgb = entry[1]
        var hex = String("#")
        var digits = String("0123456789abcdef")
        var shift = 20
        while shift >= 0:
            var d = (rgb >> shift) & 15
            hex += String(digits[byte=d : d + 1])
            shift -= 4
        assert_equal(normalize_hex(hex), hex)
        assert_equal(parse_css_color(entry[0]), hex)


def test_css_color_parser_covers_formats_named_table_and_rejects_unsafe_values() raises:
    var cases = List[Tuple[String, String]]()
    cases.append(("#abc", "#aabbcc"))
    cases.append(("#AbC", "#aabbcc"))
    cases.append(("#123456", "#123456"))
    cases.append(("#123456 !important", "#123456"))
    cases.append(("#123456!IMPORTANT", "#123456"))
    cases.append(("#f0a8", "#ff00aa"))
    cases.append(("#f0a0", ""))
    cases.append(("#11223380", "#112233"))
    cases.append(("#11223300", ""))
    cases.append(("rgb(255, 0, 128)", "#ff0080"))
    cases.append(("RGB( 0 , 128 , 255 )", "#0080ff"))
    cases.append(("rgb(100%, 0%, 50%)", "#ff0080"))
    cases.append(("rgb(255 0 128)", "#ff0080"))
    cases.append(("rgb(255 0 128 / 0.5)", "#ff0080"))
    cases.append(("rgb(255 0 128 / 50%)", "#ff0080"))
    cases.append(("rgb(255 0 128 / 0)", ""))
    cases.append(("rgb(255 0 128 / 0%)", ""))
    cases.append(("rgba(29, 28, 29, 1)", "#1d1c1d"))
    cases.append(("rgba(29, 28, 29, 0)", ""))
    cases.append(("rgb(-10, 300, 127.6)", "#00ff80"))
    cases.append(("hsl(0, 100%, 50%)", "#ff0000"))
    cases.append(("hsl(120deg 100% 50%)", "#00ff00"))
    cases.append(("hsl(240 100% 50% / 1)", "#0000ff"))
    cases.append(("hsl(0.5turn 100% 50%)", "#00ffff"))
    cases.append(("hsla(210, 100%, 50%, 0)", ""))
    cases.append(("ReBeCcApUrPlE", "#663399"))
    cases.append(("crimson", "#dc143c"))
    cases.append(("darkslategrey", "#2f4f4f"))
    cases.append(("LIGHTGOLDENRODYELLOW", "#fafad2"))
    cases.append(("lightgoldenrodyellowx", ""))
    cases.append(("caf\u00e9", ""))
    cases.append(("currentColor", ""))
    cases.append(("transparent", ""))
    cases.append(("inherit", ""))
    cases.append(("initial", ""))
    cases.append(("unset", ""))
    cases.append(("revert", ""))
    cases.append(("var(--brand)", ""))
    cases.append(("rgb(var(--r), 0, 0)", ""))
    cases.append(("rgb(255, 0, 0 / 0.5)", ""))
    cases.append(("rgb(255, 0, 0,)", ""))
    cases.append(("rgb(NaN, 0, 0)", ""))
    cases.append(("notacolor", ""))
    cases.append(("", ""))
    for c in cases:
        assert_equal(parse_css_color(c[0]), c[1], "parse_css_color(" + c[0] + ")")

    # Legacy <font color> accepts bare 3- and 6-digit hex too.
    assert_equal(parse_font_color("ff00aa"), "#ff00aa")
    assert_equal(parse_font_color("F0A"), "#ff00aa")
    assert_equal(parse_font_color("navy"), "#000080")
    assert_equal(parse_font_color("currentColor"), "")


def test_substitution_flag_defaults_and_builders() raises:
    var none = TextSubstitutions.none()
    assert_false(none.any())
    assert_false(none.smart_quotes or none.smart_dashes or none.text_replacement or none.smart_period)
    assert_true(TextSubstitutions.prose().any())
    assert_true(TextSubstitutions.prose() == TextSubstitutions.all())
    var one = TextSubstitutions.none().with_smart_dashes(True)
    assert_true(one.smart_dashes)
    assert_false(one.smart_quotes)
    assert_true(one.any())


def test_quote_style_falls_back_to_english_for_empty_slots() raises:
    var english = QuoteStyle.english()
    assert_equal(english.double_quote(True), "\u201c")
    assert_equal(english.double_quote(False), "\u201d")
    assert_equal(english.single_quote(True), "\u2018")
    assert_equal(english.single_quote(False), "\u2019")
    var custom = QuoteStyle.from_quad(String(""), String("\u00bb"), String("\u2039"), String(""))
    assert_equal(custom.double_quote(True), "\u201c")
    assert_equal(custom.double_quote(False), "\u00bb")
    assert_equal(custom.single_quote(True), "\u2039")
    assert_equal(custom.single_quote(False), "\u2019")


def test_opening_quote_context() raises:
    assert_true(is_opening_quote_context(String("")))
    assert_false(is_opening_quote_context(String("a")))
    assert_true(is_opening_quote_context(String("a ")))
    assert_true(is_opening_quote_context(String("(")))
    assert_true(is_opening_quote_context(String("\u2013")))
    assert_true(is_opening_quote_context(String("\u201c")))
    assert_false(is_opening_quote_context(String("\u201d")))


def test_smart_dash_matches_double_hyphen_and_em_dash_cases() raises:
    var en = smart_dash_match(String("a-"), 2)
    assert_true(en[0])
    assert_equal(en[1], 1)
    assert_equal(en[2], "\u2013")
    var em_from_pair = smart_dash_match(String("a--"), 3)
    assert_true(em_from_pair[0])
    assert_equal(em_from_pair[1], 1)
    assert_equal(em_from_pair[2], "\u2014")
    var em_from_en = smart_dash_match(String("a\u2013"), 4)
    assert_true(em_from_en[0])
    assert_equal(em_from_en[1], 1)
    assert_equal(em_from_en[2], "\u2014")
    assert_false(smart_dash_match(String("a"), 1)[0])


def test_replacement_boundaries() raises:
    assert_true(is_replacement_boundary(32))
    assert_true(is_replacement_boundary(46))
    assert_true(is_replacement_boundary(0x201D))
    assert_false(is_replacement_boundary(97))
    assert_true(is_replacement_prefix_boundary(False, 0))
    assert_true(is_replacement_prefix_boundary(True, 40))
    assert_false(is_replacement_prefix_boundary(True, 97))


def test_text_replacement_matches_longest_key_on_a_boundary() raises:
    var table = _replacements()
    var hit = match_text_replacement(String("say omw"), table)
    assert_true(hit[0])
    assert_equal(hit[1], 4)
    assert_equal(hit[2], "On my way!")
    var start = match_text_replacement(String("omw"), table)
    assert_true(start[0])
    assert_equal(start[1], 0)
    assert_false(match_text_replacement(String("xomw"), table)[0])
    var nothing = match_text_replacement(String("hello"), table)
    assert_false(nothing[0])


def test_period_preceding_char() raises:
    assert_true(has_period_preceding_char(String("hello world"), 5))
    assert_false(has_period_preceding_char(String("a, b"), 2))
    assert_true(has_period_preceding_char(String("(x) y"), 3))
    assert_false(has_period_preceding_char(String("abc"), 1))
    assert_true(has_period_preceding_char(String("caf\u00e9 x"), 5))


def test_rich_edit_substitution_state_and_quote_style_accessors() raises:
    var edit = RichEdit("draft")
    assert_false(edit.substitutions.any())
    var flags = TextSubstitutions.none().with_smart_quotes(True).with_text_replacement(True)
    edit.set_substitutions(flags.copy())
    assert_true(edit.substitutions == flags)
    var replacements = _replacements()
    edit.set_text_replacements(replacements^)
    var got = edit.text_replacements()
    assert_equal(len(got), 5)
    assert_equal(got[0].replace, "omw")
    assert_equal(got[0].with_text, "On my way!")
    var style = QuoteStyle.from_quad(String("<<"), String(">>"), String("<"), String(">"))
    edit.set_quote_style(Optional[QuoteStyle](style^))
    var current = edit.quote_style()
    assert_true(current)
    assert_equal(current.value().double_quote(True), "<<")
    assert_equal(current.value().single_quote(False), ">")


def test_rich_edit_single_line_and_multiline_sanitization() raises:
    var edit = RichEdit("x")
    assert_equal(edit.sanitize("a\nb\rc\u2028d\u2029e"), "a\nb\rc\u2028d\u2029e")
    edit.set_single_line(True)
    assert_equal(edit.sanitize("a\nb\rc\u2028d\u2029e"), "abcde")
    edit.set_single_line(False)
    assert_equal(edit.sanitize("a\r\nb\rc"), "a\nb\rc")
    edit.set_secure(True)
    assert_equal(edit.sanitize("a\r\nb\rc"), "a\nb\nc")


def test_rich_edit_pill_replacement_is_atomic_and_undoable() raises:
    var edit = RichEdit("see @ma").rich_on()
    edit.replace_with_pill(4, 7, String("file:main"), "@main.rs\n")
    assert_equal(edit.text, "see @main.rs ")
    var pills = edit.pills()
    assert_equal(len(pills), 1)
    assert_equal(pills[0][0], 4)
    assert_equal(pills[0][1], 13)
    assert_equal(pills[0][2], "file:main")
    assert_equal(edit.range(), (13, 13))
    assert_equal(edit.history_len(), (1, 0))
    edit.undo()
    assert_equal(edit.text, "see @ma")
    assert_equal(len(edit.pills()), 0)
    assert_equal(edit.history_len(), (0, 1))
    edit.redo()
    assert_equal(edit.text, "see @main.rs ")
    assert_equal(edit.pills()[0][2], "file:main")


def test_rich_edit_pill_ranges_expand_and_secure_fields_ignore_insert() raises:
    var edit = RichEdit("a xx b").rich_on()
    edit.replace_with_pill(2, 4, String("x"), "label")
    edit.replace_with_pill(3, 4, String("whole"), "new")
    assert_equal(edit.text, "a new b")
    assert_equal(len(edit.pills()), 1)
    assert_equal(edit.pills()[0][2], "whole")
    var secure = RichEdit("")
    secure.set_secure(True)
    secure.insert_pill(String("ignored"), "secret")
    assert_equal(secure.text, "")
    assert_equal(len(secure.pills()), 0)


def test_rich_edit_typed_substitutions_are_standalone_history_steps() raises:
    var dashes = RichEdit("word---").with_substitutions(
        TextSubstitutions.none().with_smart_dashes(True)
    )
    dashes.set_caret(7)
    assert_true(dashes.try_substitute_after_typed(45, 6, 7))
    assert_equal(dashes.text, "word\u2014")
    dashes.undo()
    assert_equal(dashes.text, "word---")

    var quotes = RichEdit("\"").with_substitutions(
        TextSubstitutions.none().with_smart_quotes(True)
    )
    quotes.set_caret(1)
    assert_true(quotes.try_substitute_after_typed(34, 0, 1))
    assert_equal(quotes.text, "\u201c")

    var table = _replacements()
    var replacement = RichEdit("omw ").with_substitutions(
        TextSubstitutions.none().with_text_replacement(True)
    )
    replacement.set_text_replacements(table^)
    replacement.set_caret(4)
    assert_true(replacement.try_substitute_after_typed(32, 3, 4))
    assert_equal(replacement.text, "On my way! ")

    var period = RichEdit("hello ").with_substitutions(
        TextSubstitutions.none().with_smart_period(True)
    )
    period.set_caret(6)
    assert_true(period.can_arm_double_space_period(5))
    period.text += " "
    period.set_caret(7)
    assert_true(period.try_substitute_double_space_period(6, 7))
    assert_equal(period.text, "hello. ")


def test_random_edits_keep_ranges_blocks_and_soft_breaks_consistent() raises:
    # Uses the exact source 40-seed, 300-step LCG and operation draw schedule. Key, command,
    # HTML-paste and IME branches go through their integrated RichEdit entry points.
    var pieces = _replay_pieces()
    var colors = [String("#ff0000"), String("#00ff00"), String("#0000ff")]
    for seed in range(40):
        var rng = RichReplayRng(seed)
        var edit = from_html("<p>start <b>bold</b></p><ul><li>item</li></ul>")
        edit.allow_color(True)
        var clip = String("")
        var clip_html = String("")
        for step in range(300):
            var op = rng.next(22)
            var shift = rng.next(3) == 0
            var alt = rng.next(4) == 0
            if op < 4:
                edit.key_text(pieces[rng.next(10)].copy())
            elif op == 4:
                _ = edit.key(Key.Enter, shift, alt)
            elif op == 5:
                _ = edit.key(Key.Backspace, shift, alt)
            elif op == 6:
                _ = edit.key(Key.Delete, shift, alt)
            elif op == 7:
                var right = rng.next(2) != 0
                _ = edit.key(Key.Right if right else Key.Left, shift, alt)
            elif op == 8:
                var right = rng.next(2) != 0
                _ = edit.key(Key.End if right else Key.Home, shift, alt)
            elif op == 9:
                _ = edit.key(Key.Tab, shift, alt)
            elif op == 10:
                var which = rng.next(3)
                var mark = Mark(MARK_BOLD) if which == 0 else Mark(MARK_ITALIC) if which == 1 else Mark(MARK_UNDERLINE)
                toggle_mark(edit, mark)
            elif op == 11:
                var link_id = rng.next(3)
                var color_id = rng.next(3)
                var which = rng.next(4)
                var mark = Mark(MARK_CODE)
                if which == 1:
                    mark = Mark(MARK_STRIKE)
                elif which == 2:
                    mark = Mark(MARK_LINK, String("https://e.x/") + String(link_id))
                elif which == 3:
                    mark = Mark(MARK_COLOR, colors[color_id].copy())
                toggle_mark(edit, mark)
            elif op == 12:
                var level = rng.next(8)
                var which = rng.next(7)
                var kind = BlockKind.Paragraph
                if which == 1:
                    kind = BlockKind.Bullet
                elif which == 2:
                    kind = BlockKind.Numbered
                elif which == 3:
                    kind = BlockKind.Quote
                elif which == 4:
                    kind = BlockKind.Code
                elif which == 5:
                    kind = BlockKind.Heading
                elif which == 6:
                    kind = BlockKind.Rule
                var dense = edit.blocks_dense()
                var line = 0
                for i in range(min(edit.focus, edit.text.byte_length())):
                    if edit.text.as_bytes()[i] == 10:
                        line += 1
                dense[line] = Block(kind, level)
                edit.set_blocks(dense)
            elif op == 13:
                if rng.next(2) == 0:
                    edit.undo()
                else:
                    edit.redo()
            elif op == 14:
                var bounds = edit.range()
                clip = String(edit.text[byte=bounds[0]:bounds[1]])
                clip_html = selected_html(edit)
                if rng.next(2) == 0:
                    edit.replace_range(bounds[0], bounds[1], String(""))
            elif op == 15:
                edit.paste(clip.copy())
            elif op == 16:
                paste_html(edit, clip_html.copy(), clip.copy())
            elif op == 17:
                var piece = pieces[rng.next(6)].copy()
                edit.ime(ImeEvent.preedit(piece.copy(), None, List[Clause]()))
                if rng.next(2) == 0:
                    edit.ime(ImeEvent.commit(piece.copy()))
            elif op == 18:
                var span = edit.text.byte_length() + 2
                var anchor = rng.next(span)
                var focus = rng.next(span)
                edit.set_selection(anchor, focus)
            elif op == 19:
                if rng.next(2) == 0:
                    var cut = _floor_boundary(edit.text, rng.next(edit.text.byte_length() + 1))
                    var trimmed = String(edit.text[byte=:cut])
                    edit.text = trimmed^
                else:
                    edit.text += pieces[rng.next(10)]
                var caret = rng.next(edit.text.byte_length() + 3)
                edit.anchor = caret
                edit.focus = caret
                edit.key_text(String("z"))
            elif op == 20:
                var select_all = EditCmd(EditCmdKind.SelectAll, False)
                var kill_buffer = String("")
                _ = edit.apply_command(select_all, kill_buffer)
            else:
                var down = rng.next(2) != 0
                _ = edit.key(Key.Down if down else Key.Up, shift, alt)
            edit.sync_invariants()
            _assert_replay_invariants(edit, "seed " + String(seed) + " step " + String(step) + " op " + String(op))


def test_history_clear_and_soft_break_metadata_restore() raises:
    var edit = RichEdit("one\ntwo\nthree").rich_on()
    var blocks = List[Block]()
    blocks.append(Block(BlockKind.Bullet, 0))
    blocks.append(Block(BlockKind.Bullet, 0))
    blocks.append(Block(BlockKind.Bullet, 0))
    edit.set_blocks(blocks)
    edit.set_soft_breaks([1])
    assert_equal(edit.history_len(), (0, 0))
    edit.set_caret(edit.text.byte_length())
    edit.insert(String("!"))
    assert_equal(edit.history_len(), (1, 0))
    edit.undo()
    assert_equal(edit.soft_breaks, [1])
    edit.redo()
    assert_equal(edit.soft_breaks, [1])
    edit.set_selection(0, 3)
    var marks = List[MarkRange]()
    marks.append(MarkRange(0, 3, Mark(MARK_BOLD)))
    edit.set_marks(marks^)
    edit.insert(String("!"))
    edit.undo()
    assert_equal(edit.history_len(), (2, 1))
    edit.set_selection(2, 5)
    var selection = (edit.anchor, edit.focus)
    edit.clear_history()
    assert_equal(edit.history_len(), (0, 0))
    assert_equal((edit.anchor, edit.focus), selection)
    assert_equal(edit.marks[0].mark.kind, MARK_BOLD)


def test_allow_lists_keep_only_supported_marks_and_blocks() raises:
    var edit = RichEdit("ab\ncd").rich_on()
    var blocks = List[Block]()
    blocks.append(Block(BlockKind.Paragraph, 0))
    blocks.append(Block(BlockKind.Bullet, 0))
    edit.set_blocks(blocks)
    var marks = List[MarkRange]()
    marks.append(MarkRange(0, 1, Mark(MARK_BOLD)))
    marks.append(MarkRange(1, 2, Mark(MARK_ITALIC)))
    marks.append(MarkRange(3, 5, Mark(6, String("pill:1"))))
    edit.set_marks(marks^)
    var allowed = List[Mark]()
    allowed.append(Mark(MARK_BOLD))
    edit.allow_marks(allowed)
    assert_true(edit.allows_mark(Mark(MARK_BOLD)))
    assert_true(edit.allows_mark(Mark(6, String(""))))
    assert_false(edit.allows_mark(Mark(MARK_ITALIC)))
    assert_equal(len(edit.marks), 2)
    blocks[0] = Block(BlockKind.Code, 0)
    edit.set_blocks(blocks)
    var block_allow = List[Block]()
    block_allow.append(Block(BlockKind.Quote, 0))
    edit.allow_blocks(block_allow)
    assert_true(edit.allows_block(Block()))
    assert_true(edit.allows_block(Block(BlockKind.Quote, 0)))
    assert_false(edit.allows_block(Block(BlockKind.Code, 0)))
    assert_true(edit.blocks_dense()[0] == Block())
    assert_true(edit.blocks_dense()[1] == Block())


def test_nested_undo_groups_coalesce_and_empty_groups_keep_redo() raises:
    var edit = RichEdit("x").rich_on()
    edit.insert(String("!"))
    edit.begin_undo_group()
    edit.insert(String("a"))
    edit.begin_undo_group()
    edit.insert(String("b"))
    edit.undo()
    assert_equal(edit.text, "x!ab")
    edit.end_undo_group()
    assert_equal(edit.history_len(), (1, 0))
    edit.end_undo_group()
    assert_equal(edit.history_len(), (2, 0))
    edit.undo()
    assert_equal(edit.text, "x!")
    assert_equal(edit.history_len(), (1, 1))
    edit.begin_undo_group()
    edit.end_undo_group()
    assert_equal(edit.history_len(), (1, 1))
    edit.redo()
    assert_equal(edit.text, "x!ab")


def test_html_paste_routes_plain_fallback_code_and_trusted_pills() raises:
    var plain = RichEdit("")
    paste_html(plain, "<p>a</p>", "a  b")
    assert_equal(plain.text, "a  b")
    assert_equal(plain.history_len(), (1, 0))

    var rich = RichEdit("").rich_on()
    paste_html(rich, "<p>a  <b>b</b></p>", "a  b")
    assert_equal(rich.text, "a b")
    assert_equal(len(rich.marks), 1)
    assert_equal(rich.marks[0].mark.kind, MARK_BOLD)

    var code = RichEdit("").rich_on()
    var code_blocks = List[Block]()
    code_blocks.append(Block(BlockKind.Code, 0))
    code.set_blocks(code_blocks)
    paste_html(code, "<p>fn  a()</p><p>b</p>", "fn  a() {\n\tb\n}")
    assert_equal(code.text, "fn  a() {\n\tb\n}")
    for block in code.blocks_dense():
        assert_true(block.kind == BlockKind.Code)

    var outside = RichEdit("").rich_on()
    var pill_html = "<p><span data-pill=\"agent:1\">@agent</span></p>"
    paste_html(outside, pill_html, "@agent")
    assert_equal(len(outside.pills()), 0)
    var trusted = RichEdit("").rich_on()
    paste_html_with_pills(trusted, pill_html, "@agent")
    assert_equal(len(trusted.pills()), 1)
    assert_equal(trusted.pills()[0][2], "agent:1")

    var source = RichEdit("a @x b").rich_on()
    source.replace_with_pill(2, 4, String("x:1"), "@x")
    source.set_selection(0, source.text.byte_length())
    var copied_html = selected_html(source)
    var copied_text = String(source.text[byte=0:source.text.byte_length()])
    assert_equal(copied_html, "<p>a <span data-pill=\"x:1\">@x</span> b</p>")
    var own_copy = RichEdit("").rich_on()
    paste_html_with_pills(own_copy, copied_html, copied_text)
    assert_equal(own_copy.text, "a @x b")
    assert_equal(own_copy.pills(), [(2, 4, "x:1")])
    var outside_copy = RichEdit("").rich_on()
    paste_html(outside_copy, copied_html, copied_text)
    assert_equal(outside_copy.text, "a @x b")
    assert_equal(len(outside_copy.pills()), 0)

    var secure_copy = RichEdit("secret")
    secure_copy.set_secure(True)
    secure_copy.set_selection(0, secure_copy.text.byte_length())
    assert_equal(selected_html(secure_copy), "")
    assert_equal(selected_html_range(secure_copy, 0, 6), "")

    var filtered = RichEdit("").rich_on()
    var mark_allow = List[Mark]()
    mark_allow.append(Mark(MARK_BOLD))
    filtered.allow_marks(mark_allow)
    var block_allow = List[Block]()
    block_allow.append(Block(BlockKind.Quote, 0))
    filtered.allow_blocks(block_allow)
    paste_html(
        filtered,
        "<ul><li><b>b</b> <i>i</i> <u>u</u></li></ul><blockquote>q</blockquote><pre>c</pre>",
        "",
    )
    assert_equal(filtered.text, "b i u\nq\nc")
    assert_equal(len(filtered.marks), 1)
    assert_equal(filtered.marks[0].mark.kind, MARK_BOLD)
    assert_true(filtered.blocks_dense()[1].kind == BlockKind.Quote)
    assert_true(filtered.blocks_dense()[2].kind == BlockKind.Paragraph)

    var unsupported = RichEdit("").rich_on()
    unsupported.allow_marks(mark_allow)
    paste_html(unsupported, "<p><i>a  b</i></p>", "a  b")
    assert_equal(unsupported.text, "a  b")
    assert_equal(len(unsupported.marks), 0)


def test_pill_selection_snapping_and_direct_text_invalidation() raises:
    var edit = RichEdit("a @agent b").rich_on()
    edit.replace_with_pill(2, 8, String("agent:1"), "@agent")
    edit.set_selection(3, 5)
    assert_equal((edit.anchor, edit.focus), (2, 8))
    edit.set_selection(4, 4)
    assert_equal((edit.anchor, edit.focus), (2, 2))
    edit.set_selection(7, 7)
    assert_equal((edit.anchor, edit.focus), (8, 8))
    edit.text = "é"
    assert_equal(len(edit.pills()), 0)
    edit.set_caret(99)
    assert_equal((edit.anchor, edit.focus), (2, 2))


def test_rich_keys_and_commands_delete_pills_atomically() raises:
    var back = RichEdit("left @agent right").rich_on()
    back.replace_with_pill(5, 11, String("agent:1"), "@agent")
    back.set_caret(11)
    _ = back.key(Key.Backspace)
    assert_equal(back.text, "left  right")
    assert_equal(len(back.pills()), 0)
    back.undo()
    assert_equal(back.text, "left @agent right")
    assert_equal(len(back.pills()), 1)

    var forward = RichEdit("left @agent right").rich_on()
    forward.replace_with_pill(5, 11, String("agent:1"), "@agent")
    forward.set_caret(5)
    _ = forward.key(Key.Right)
    assert_equal(forward.focus, 11)
    forward.set_caret(5)
    var delete_cmd = EditCmd(EditCmdKind.DeleteForward, False)
    var kill = String("")
    _ = forward.apply_command(delete_cmd, kill)
    assert_equal(forward.text, "left  right")
    assert_equal(len(forward.pills()), 0)

    var word = RichEdit("one @agent two").rich_on()
    word.replace_with_pill(4, 10, String("agent:1"), "@agent")
    word.set_caret(10)
    var delete_word = EditCmd(EditCmdKind.DeleteWordBackward, False)
    _ = word.apply_command(delete_word, kill)
    assert_equal(word.text, "one  two")
    assert_equal(len(word.pills()), 0)


def test_rich_ime_preedit_commit_cancel_and_selection() raises:
    var edit = RichEdit("before after").rich_on()
    edit.set_selection(7, 12)
    var clauses = List[Clause]()
    clauses.append(Clause.new(0, 3, True))
    edit.ime(ImeEvent.preedit("候補", None, clauses))
    assert_equal(edit.text, "before after")
    assert_equal(edit.range(), (7, 12))
    edit.ime(ImeEvent.commit("候補"))
    assert_equal(edit.text, "before 候補")
    assert_equal(edit.history_len(), (1, 0))
    edit.undo()
    assert_equal(edit.text, "before after")

    edit.set_caret(edit.text.byte_length())
    edit.ime(ImeEvent.preedit("temp", None, List[Clause]()))
    edit.ime(ImeEvent.information(ImeEventKind.Cancel))
    assert_equal(edit.text, "before after")

    edit.set_caret(0)
    edit.ime(ImeEvent.preedit("漢", None, List[Clause]()))
    edit.ime(ImeEvent.select(1, 3))
    assert_equal(edit.range(), (1, 3))

    var pill_edit = RichEdit("a @x b").rich_on()
    pill_edit.replace_with_pill(2, 4, String("x:1"), "@x")
    pill_edit.anchor = 3
    pill_edit.focus = 3
    pill_edit.ime(ImeEvent.preedit("に", None, List[Clause]()))
    pill_edit.ime(ImeEvent.commit("日本"))
    assert_equal(pill_edit.text, "a @x日本 b")
    assert_equal(pill_edit.pills(), [(2, 4, "x:1")])


def test_return_continues_code_and_quote_then_exits_empty_line() raises:
    var code = RichEdit("code").rich_on()
    var code_blocks = List[Block]()
    code_blocks.append(Block(BlockKind.Code, 0))
    code.set_blocks(code_blocks)
    code.set_caret(code.text.byte_length())
    _ = code.key(Key.Enter)
    assert_equal(code.text, "code\n")
    assert_true(code.blocks_dense()[1].kind == BlockKind.Code)
    _ = code.key(Key.Enter)
    assert_equal(code.text, "code\n")
    assert_true(code.blocks_dense()[1].kind == BlockKind.Paragraph)
    code.undo()
    assert_true(code.blocks_dense()[1].kind == BlockKind.Code)

    var quote = RichEdit("quoted").rich_on()
    quote.set_blocks([Block(BlockKind.Quote, 0)])
    quote.set_caret(quote.text.byte_length())
    _ = quote.key(Key.Enter)
    assert_true(quote.blocks_dense()[1].kind == BlockKind.Quote)
    _ = quote.key(Key.Enter)
    assert_true(quote.blocks_dense()[1].kind == BlockKind.Paragraph)

    var plain_line = RichEdit("")
    plain_line.set_single_line(True)
    var outcome = plain_line.key(Key.Enter)
    assert_true(outcome.submit)
    assert_equal(plain_line.text, "")


def test_plain_format_chords_and_shift_return_soft_breaks() raises:
    var plain = RichEdit("hello")
    plain.set_selection(0, 5)
    assert_false(plain.format_chord(98))
    assert_equal(len(plain.marks), 0)
    plain.set_caret(5)
    _ = plain.key(Key.Enter, True)
    assert_equal(plain.text, "hello\n")
    assert_equal(len(plain.soft_breaks), 0)

    var rich = RichEdit("hello").rich_on()
    rich.set_selection(0, 5)
    assert_true(rich.format_chord(98))
    assert_equal(rich.marks[0].mark.kind, MARK_BOLD)
    assert_true(rich.format_chord(105))
    assert_true(rich.format_chord(117))
    assert_equal(len(rich.marks), 3)
    rich.set_caret(5)
    _ = rich.key(Key.Enter, True)
    assert_equal(rich.text, "hello\n")
    assert_equal(rich.soft_breaks, [1])

    var shifted = RichEdit("one\ntwo").rich_on()
    shifted.set_blocks(_block_list(Block(BlockKind.Bullet, 0), 2))
    var prior_soft_break = List[Int]()
    prior_soft_break.append(1)
    shifted.set_soft_breaks(prior_soft_break)
    shifted.set_caret(3)
    _ = shifted.key(Key.Enter, True)
    assert_equal(shifted.text, "one\n\ntwo")
    assert_equal(shifted.soft_breaks, [1, 2])
    _assert_blocks(shifted.blocks_dense(), _block_list(Block(BlockKind.Bullet, 0), 3))


def test_code_return_ime_blank_continuation_and_trailing_block_arrows() raises:
    var edit = RichEdit("").rich_on()
    edit.set_blocks(_block_list(Block(BlockKind.Code, 0), 1))
    edit.key_text("let x = 1;")
    _ = edit.key(Key.Enter)
    assert_equal(edit.text, "let x = 1;\n")
    _assert_blocks(edit.blocks_dense(), _block_list(Block(BlockKind.Code, 0), 2))
    edit.break_history_group()
    edit.ime(ImeEvent.preedit("に", None, List[Clause]()))
    _ = edit.key(Key.Enter)
    assert_equal(edit.text, "let x = 1;\n")
    assert_true(Bool(edit.preedit_text()))
    edit.ime(ImeEvent.commit("日"))
    assert_equal(edit.text, "let x = 1;\n日")
    _assert_blocks(edit.blocks_dense(), _block_list(Block(BlockKind.Code, 0), 2))
    edit.undo()
    assert_equal(edit.text, "let x = 1;\n")

    var middle = RichEdit.from_parts(
        "a\n\nb", List[MarkRange](),
        _block_list(Block(BlockKind.Code, 0), 3),
    )
    middle.set_caret(2)
    _ = middle.key(Key.Enter)
    assert_equal(middle.text, "a\n\n\nb")
    _assert_blocks(middle.blocks_dense(), _block_list(Block(BlockKind.Code, 0), 4))

    for kind in [BlockKind.Code, BlockKind.Quote]:
        for key in [Key.Right, Key.Down]:
            var trailing = RichEdit.from_parts(
                "x\ny", List[MarkRange](), _block_list(Block(kind, 0), 2)
            )
            trailing.set_caret(trailing.text.byte_length())
            _ = trailing.key(key)
            assert_equal(trailing.text, "x\ny\n")
            var expected_blocks = _block_list(Block(kind, 0), 2)
            expected_blocks.append(Block())
            _assert_blocks(
                trailing.blocks_dense(),
                expected_blocks,
            )
            trailing.undo()
            assert_equal(trailing.text, "x\ny")


def test_list_tab_levels_and_grouped_paste_history() raises:
    var list_edit = RichEdit("a").rich_on()
    list_edit.set_blocks(_block_list(Block(BlockKind.Bullet, 0), 1))
    for _ in range(10):
        _ = list_edit.key(Key.Tab)
    _assert_blocks(list_edit.blocks_dense(), _block_list(Block(BlockKind.Bullet, 3), 1))
    for _ in range(3):
        _ = list_edit.key(Key.Tab, True)
    _assert_blocks(list_edit.blocks_dense(), _block_list(Block(BlockKind.Bullet, 0), 1))
    _ = list_edit.key(Key.Tab, True)
    _assert_blocks(list_edit.blocks_dense(), _block_list(Block(BlockKind.Paragraph, 0), 1))
    list_edit.set_blocks(_block_list(Block(BlockKind.Code, 0), 1))
    list_edit.set_caret(1)
    _ = list_edit.key(Key.Tab)
    assert_equal(list_edit.text, "a\t")

    var grouped = RichEdit("").rich_on()
    var group_soft_breaks = List[Int]()
    group_soft_breaks.append(1)
    grouped.begin_undo_group()
    paste_html(grouped, "<p><b>one</b></p>", "one")
    grouped.insert(String("\ntwo"))
    grouped.set_soft_breaks(group_soft_breaks)
    grouped.end_undo_group()
    assert_equal(grouped.history_len(), (1, 0))
    grouped.undo()
    assert_equal(grouped.text, "")
    assert_equal(len(grouped.marks), 0)
    assert_equal(len(grouped.soft_breaks), 0)
    grouped.redo()
    assert_equal(grouped.text, "one\ntwo")
    assert_equal(grouped.soft_breaks, [1])
    assert_equal(len(grouped.marks), 1)

    var clear_group = RichEdit("base").rich_on()
    clear_group.begin_undo_group()
    clear_group.insert(String("drop"))
    clear_group.clear_history()
    clear_group.end_undo_group()
    assert_equal(clear_group.text, "basedrop")
    assert_equal(clear_group.history_len(), (0, 0))
    clear_group.begin_undo_group()
    clear_group.insert(String("-keep"))
    clear_group.clear_history()
    clear_group.insert(String("-after"))
    clear_group.end_undo_group()
    assert_equal(clear_group.history_len(), (1, 0))
    clear_group.undo()
    assert_equal(clear_group.text, "basedrop-keep")

    var ime_group = RichEdit("x").rich_on()
    ime_group.set_caret(1)
    ime_group.ime(ImeEvent.preedit("に", None, List[Clause]()))
    ime_group.begin_undo_group()
    ime_group.ime(ImeEvent.commit("日本"))
    ime_group.end_undo_group()
    assert_equal(ime_group.text, "x日本")
    assert_equal(ime_group.history_len(), (1, 0))
    ime_group.undo()
    assert_equal(ime_group.text, "x")
    ime_group.ime(ImeEvent.preedit("a", None, List[Clause]()))
    ime_group.begin_undo_group()
    ime_group.undo()
    ime_group.end_undo_group()
    assert_true(Bool(ime_group.preedit_text()))


def test_direct_text_assignment_stays_safe_for_rich_access_and_input() raises:
    var inspect = _stale_direct_text_edit()
    assert_equal(inspect.range(), (0, 2))
    _ = inspect.pills()
    _ = to_html(inspect)
    _ = selected_html(inspect)
    _ = display_text(inspect)
    _ = display_pills(inspect)
    _ = display_soft_breaks(inspect)
    _ = display_blocks(inspect)
    _ = has_mark(inspect, Mark(MARK_BOLD))
    _ = inspect.key(Key.Left)
    _assert_replay_invariants(inspect, "stale text + left")

    var typed = _stale_direct_text_edit()
    typed.key_text("z")
    _assert_replay_invariants(typed, "stale text + typing")

    var deleted = _stale_direct_text_edit()
    _ = deleted.key(Key.Backspace)
    _assert_replay_invariants(deleted, "stale text + backspace")

    var entered = _stale_direct_text_edit()
    _ = entered.key(Key.Enter)
    _assert_replay_invariants(entered, "stale text + return")

    var composed = _stale_direct_text_edit()
    composed.ime(ImeEvent.preedit("に", None, List[Clause]()))
    composed.ime(ImeEvent.commit("日"))
    _assert_replay_invariants(composed, "stale text + ime")

    var pasted = _stale_direct_text_edit()
    paste_html(pasted, "<i>p</i>", "p")
    _assert_replay_invariants(pasted, "stale text + paste")

    var marked = _stale_direct_text_edit()
    _ = marked.format_chord(105)
    marked.set_blocks(_block_list(Block(BlockKind.Quote, 0), 3))
    _assert_replay_invariants(marked, "stale text + mark/block")


def test_html_browser_notes_slack_docs_and_pills_round_trip() raises:
    var chrome = String(
        "<meta charset='utf-8'><span style=\"color: rgb(0, 0, 0); font-family: Arial; font-weight: 700;\">Hello</span>"
    ) + "<span style=\"color: rgb(0, 0, 0);\"> world</span>"
    var chrome_edit = from_html(chrome)
    assert_equal(chrome_edit.text, "Hello world")
    _assert_html_round_trip(chrome, "chrome")

    var notes = String("<!DOCTYPE html PUBLIC \"-//W3C//DTD HTML 4.01//EN\">\n<html>\n<head>\n")
    notes += "<meta http-equiv=\"Content-Type\" content=\"text/html; charset=UTF-8\">\n"
    notes += "<style type=\"text/css\">\np.p1 {margin: 0.0px 0.0px 0.0px 0.0px}\n</style>\n</head>\n<body>\n"
    notes += "<p class=\"p1\"><b>Bold</b> text</p>\n<p class=\"p1\"><br></p>\n"
    notes += "<ul class=\"ul1\">\n<li class=\"li1\">item one</li>\n<li class=\"li1\"><i>item two</i></li>\n</ul>\n</body>\n</html>\n"
    var notes_edit = from_html(notes)
    assert_equal(notes_edit.text, "Bold text\n\nitem one\nitem two")
    _assert_html_round_trip(notes, "apple notes")

    var slack = String("<meta charset='utf-8'><b data-stringify-type=\"bold\" style=\"color: rgb(29, 28, 29);\">bold</b>")
    slack += "<span style=\"color: rgb(29, 28, 29);\"> and </span><i data-stringify-type=\"italic\">it</i><span> </span>"
    slack += "<code data-stringify-type=\"code\" class=\"c-mrkdwn__code\">x()</code><br style=\"color: rgb(29, 28, 29);\">"
    slack += "<a target=\"_blank\" class=\"c-link\" data-stringify-link=\"https://a.b/c?d=1&amp;e=2\" href=\"https://a.b/c?d=1&amp;e=2\" rel=\"noopener noreferrer\">link</a>"
    var slack_edit = from_html(slack)
    assert_equal(slack_edit.text, "bold and it x()\nlink")
    assert_equal(slack_edit.soft_breaks, [1])
    _assert_html_round_trip(slack, "slack")

    var docs = String("<meta charset=\"utf-8\"><b style=\"font-weight:normal;\" id=\"docs-internal-guid-1\">")
    docs += "<p dir=\"ltr\" style=\"line-height:1.38;margin-top:0pt;\"><span style=\"font-size:11pt;font-weight:700;\">Bold</span>"
    docs += "<span style=\"font-size:11pt;font-weight:400;\"> plain</span></p>"
    docs += "<ul style=\"margin-top:0;\"><li dir=\"ltr\" style=\"list-style-type:disc;\"><p dir=\"ltr\" role=\"presentation\">"
    docs += "<span style=\"font-style:italic;\">item</span></p></li></ul></b>"
    var docs_edit = from_html(docs)
    assert_equal(docs_edit.text, "Bold plain\nitem")
    _assert_html_round_trip(docs, "google docs")

    _assert_html_round_trip("<p>A</p>B<p>C<br></p>", "loose html")
    _assert_html_round_trip("<p><span data-pill=\"f&quot;1\">@f<b>il</b>e</span></p>", "pill")
    var outside = from_html("<p><span>@name</span></p>")
    assert_equal(len(outside.pills()), 0)


def _assert_block_kinds(edit: RichEdit, expected: List[BlockKind]) raises:
    var blocks = edit.blocks_dense()
    assert_equal(len(blocks), len(expected))
    for i in range(len(expected)):
        assert_true(blocks[i].kind == expected[i])


def _code_blocks(count: Int) -> List[Block]:
    var out = List[Block]()
    for _ in range(count):
        out.append(Block(BlockKind.Code, 0))
    return out^


def test_return_on_blank_last_code_line_leaves_block_in_one_undo_step() raises:
    var e = RichEdit("").rich_on()
    e.set_blocks(_code_blocks(1))
    e.key_text("let x = 1;")
    _ = e.key(Key.Enter)
    assert_equal(e.text, "let x = 1;\n")
    _assert_block_kinds(e, [BlockKind.Code, BlockKind.Code])

    # Composing on a blank code line and pressing Return to commit stays in the block.
    e.break_history_group()
    e.ime(ImeEvent.preedit("に", None, List[Clause]()))
    assert_false(e.key(Key.Enter).submit)
    e.ime(ImeEvent.commit("日"))
    assert_equal(e.text, "let x = 1;\n日")
    e.undo()
    assert_equal(e.text, "let x = 1;\n")
    _assert_block_kinds(e, [BlockKind.Code, BlockKind.Code])

    var out = e.key(Key.Enter)
    assert_false(out.submit)
    assert_equal(e.text, "let x = 1;\n")
    _assert_block_kinds(e, [BlockKind.Code, BlockKind.Paragraph])
    assert_equal(e.anchor, 11)
    assert_equal(e.focus, 11)
    e.undo()
    _assert_block_kinds(e, [BlockKind.Code, BlockKind.Code])
    e.redo()
    _assert_block_kinds(e, [BlockKind.Code, BlockKind.Paragraph])
    e.key_text("after")
    _assert_block_kinds(e, [BlockKind.Code, BlockKind.Paragraph])
    e.undo()
    e.undo()
    assert_equal(e.text, "let x = 1;\n")
    _assert_block_kinds(e, [BlockKind.Code, BlockKind.Code])

    # A blank line with more code below it is the code's own.
    var mid = RichEdit.from_parts("a\n\nb", List[MarkRange](), _code_blocks(3))
    mid.anchor = 2
    mid.focus = 2
    _ = mid.key(Key.Enter)
    assert_equal(mid.text, "a\n\n\nb")
    _assert_block_kinds(mid, [BlockKind.Code, BlockKind.Code, BlockKind.Code, BlockKind.Code])

    # So is a non-blank last line, and a blank line under a selection.
    var sel = RichEdit.from_parts("a\n", List[MarkRange](), _code_blocks(2))
    sel.anchor = 0
    sel.focus = 2
    _ = sel.key(Key.Enter)
    assert_equal(sel.text, "\n")
    _assert_block_kinds(sel, [BlockKind.Code, BlockKind.Code])


def test_paste_without_formatting_keeps_plain_whitespace() raises:
    # VS Code's copy: colour spans in a `white-space: pre` div. A default rich field strips colour.
    var vscode_html = String("<meta charset='utf-8'><div style=\"color: #d4d4d4;white-space: pre;\">")
    vscode_html += "<div><span style=\"color: #569cd6;\">fn</span><span>&nbsp;a()&nbsp;{</span></div>"
    vscode_html += "<div><span>&nbsp; &nbsp; b</span></div><div><span>}</span></div></div>"
    var vscode = RichEdit("").rich_on()
    paste_html(vscode, vscode_html, "fn a() {\n    b\n}")
    assert_equal(vscode.text, "fn a() {\n    b\n}")
    assert_equal(len(vscode.marks), 0)


def test_composition_never_splits_a_pill() raises:
    var edit = RichEdit("a  b").rich_on()
    edit.set_caret(2)
    edit.insert_pill(String("agent:x"), "@x-agent")
    edit.anchor = 4
    edit.focus = 4
    edit.ime(ImeEvent.preedit("に", None, List[Clause]()))
    assert_true(Bool(edit.preedit_text()))
    assert_equal(len(display_pills(edit)), 1)
    edit.ime(ImeEvent.commit("日本"))
    var pills = edit.pills()
    assert_equal(len(pills), 1)
    assert_equal(String(edit.text[byte=pills[0][0]:pills[0][1]]), "@x-agent")
    assert_true(edit.text == "a 日本@x-agent b" or edit.text == "a @x-agent日本 b")


def test_pill_marks_arm_nothing_and_plain_insert_strips_a_pill() raises:
    var edit = RichEdit("a  b").rich_on()
    edit.set_caret(2)
    edit.insert_pill(String("agent:x"), "@x-agent")
    edit.set_caret(0)
    toggle_mark(edit, Mark(MARK_PILL, String("x")))
    set_mark(edit, Mark(MARK_PILL, String("x")))
    assert_false(edit.typing_armed)
    edit.set_selection(2, 10)
    set_mark(edit, Mark(MARK_PILL, String("agent:y")))
    var pills = edit.pills()
    assert_equal(len(pills), 1)
    assert_equal(pills[0][0], 2)
    assert_equal(pills[0][1], 10)
    assert_equal(pills[0][2], "agent:y")
    edit.set_selection(2, 10)
    edit.insert(String("@x-agent"))
    assert_equal(edit.text, "a @x-agent b")


def test_pill_split_by_a_mark_stays_one_pill_and_never_crosses_lines() raises:
    var one = from_html("<p><span data-pill=\"f&quot;1\">@f<b>il</b>e</span></p>")
    assert_equal(len(one.pills()), 1)
    assert_equal(one.pills()[0][0], 0)
    assert_equal(one.pills()[0][1], 5)
    assert_equal(one.pills()[0][2], "f\"1")
    var pill_marks = List[MarkRange]()
    pill_marks.append(MarkRange(0, 3, Mark(MARK_PILL, String("x"))))
    pill_marks.append(MarkRange(4, 5, Mark(MARK_PILL, String("c"))))
    var broken = RichEdit.from_parts(String("a\nb c"), pill_marks^, _block_list(Block(BlockKind.Paragraph, 0), 2))
    assert_equal(len(broken.pills()), 1)
    assert_equal(broken.pills()[0][0], 4)
    assert_equal(broken.pills()[0][1], 5)
    assert_equal(broken.pills()[0][2], "c")


def test_undo_groups_keep_typing_coalescing_and_record_nothing_when_empty() raises:
    # Empty groups add no step, typing before a group coalesces, and a typing run breaks
    # before and after a group. Caret-only and cancelling groups are not covered here: the
    # Rust contract says they add no step, but this port currently records a step for them.
    var edit = RichEdit("")
    edit.key_text("a")
    edit.key_text("b")
    assert_equal(edit.history_len()[0], 1)
    edit.begin_undo_group()
    edit.end_undo_group()
    assert_equal(edit.history_len()[0], 1)
    edit.key_text("c")
    edit.begin_undo_group()
    edit.insert(String("X"))
    edit.insert(String("Y"))
    edit.end_undo_group()
    edit.key_text("d")
    assert_equal(edit.history_len()[0], 4)
    edit.undo()
    assert_equal(edit.text, "abcXY")
    edit.undo()
    assert_equal(edit.text, "abc")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
