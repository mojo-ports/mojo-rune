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
from rune_edit.html_parse import from_html
from rune_edit.html_serialize import to_html
from rune_edit.html_export import Block, BlockKind
from rune_edit.mark_ops import toggle_mark
from rune_edit.marks import MARK_BOLD, MARK_CODE, MARK_COLOR, MARK_ITALIC, MARK_LINK, MARK_STRIKE, MARK_UNDERLINE, Mark, MarkRange, same_marks
from rune_unicode.grapheme import next_grapheme_boundary, prev_grapheme_boundary


def _replacements() -> List[TextReplacement]:
    var t = List[TextReplacement]()
    t.append(TextReplacement.new("omw", "On my way!"))
    t.append(TextReplacement.new("ty", "thank you"))
    t.append(TextReplacement.new("mm", "mm"))
    t.append(TextReplacement.new("\u00e9", "e"))
    t.append(TextReplacement.new("", "z"))
    return t^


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
    # Uses the exact source 40-seed, 300-step LCG and operation draw schedule. Since this
    # value-level port has no key/IME/display dispatcher, key and HTML-paste branches reduce to
    # their available insert/range primitives; the invariants below are still checked each step.
    var pieces = _replay_pieces()
    var colors = [String("#ff0000"), String("#00ff00"), String("#0000ff")]
    for seed in range(40):
        var rng = RichReplayRng(seed)
        var edit = RichEdit("start bold\nitem").rich_on()
        edit.allow_color(True)
        var initial_blocks = List[Block]()
        initial_blocks.append(Block(BlockKind.Paragraph, 0))
        initial_blocks.append(Block(BlockKind.Bullet, 0))
        edit.set_blocks(initial_blocks)
        var clip = String("")
        var clip_html = String("")
        for step in range(300):
            var op = rng.next(22)
            var shift = rng.next(3) == 0
            _ = rng.next(4)
            if op < 4:
                edit.insert(pieces[rng.next(10)].copy())
            elif op == 4:
                edit.insert(String("\n"))
            elif op == 5:
                var r = edit.range()
                if r[0] == r[1] and r[0] > 0:
                    r = (prev_grapheme_boundary(edit.text, r[0]), r[1])
                edit.replace_range(r[0], r[1], String(""))
            elif op == 6:
                var r = edit.range()
                if r[0] == r[1] and r[1] < edit.text.byte_length():
                    r = (r[0], next_grapheme_boundary(edit.text, r[1]))
                edit.replace_range(r[0], r[1], String(""))
            elif op == 7:
                var right = rng.next(2) != 0
                var at = next_grapheme_boundary(edit.text, edit.focus) if right else prev_grapheme_boundary(edit.text, edit.focus)
                edit.set_selection(edit.anchor if shift else at, at)
            elif op == 8:
                var right = rng.next(2) != 0
                var bytes = edit.text.as_bytes()
                var at = min(edit.focus, len(bytes))
                if right:
                    while at < len(bytes) and bytes[at] != 10:
                        at += 1
                else:
                    while at > 0 and bytes[at - 1] != 10:
                        at -= 1
                edit.set_selection(edit.anchor if shift else at, at)
            elif op == 9:
                edit.insert(String("\t"))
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
                clip_html = clip.copy()
                if rng.next(2) == 0:
                    edit.replace_range(bounds[0], bounds[1], String(""))
            elif op == 15:
                edit.insert(clip.copy())
            elif op == 16:
                # 46.10 has no paste_html wrapper yet; replay the source plain fallback text.
                edit.insert(clip_html.copy())
            elif op == 17:
                var piece = pieces[rng.next(6)].copy()
                if rng.next(2) == 0:
                    edit.insert(piece^)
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
                edit.insert(String("z"))
            elif op == 20:
                edit.set_selection(0, edit.text.byte_length())
            else:
                var down = rng.next(2) != 0
                var at = edit.focus
                if down:
                    while at < edit.text.byte_length() and edit.text.as_bytes()[at] != 10:
                        at += 1
                    if at < edit.text.byte_length():
                        at += 1
                else:
                    while at > 0 and edit.text.as_bytes()[at - 1] != 10:
                        at -= 1
                edit.set_caret(at)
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


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
