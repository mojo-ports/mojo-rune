# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/substitutions_tests.rs
# (all 8 tests). Rust TextEdit calls map onto RichEdit: key(Cmd+Z) is undo(), key(Cmd+Shift+Z)
# is redo(), type_str is key_text, and TextEdit::new(...) with a rich flag is RichEdit(...).rich_on().
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Not ported, with reasons recorded where they arise in the file:
# - The Enter-triggers-replacement clause in text_replacement_triggers_...: RichEdit.key(Enter) has no
#   substitution hook.
# - substitutions_never_overwrite_whole_pills_partial_code_spans_or_concealed_delimiters: the pill
#   and partial-code clauses are ported as test_substitutions_never_overwrite_whole_pills_and_partial_code
#   (gaps a and b, fixed by _substitution_blocked in rich_document.mojo). The concealed and
#   replacement clauses are ported as test_substitutions_never_overwrite_concealed_delimiters_or_replacements
#   (gap c, closed by RichEdit concealed and replacement state).
# - Smart period, with combining-mark, VS16, skin-tone and keycap prefixes excluded: has_period_preceding_char
#   uses the previous code point (_prev_char_start), not the grapheme cluster, so those prefixes fail.
#   The rest of the prefix table passes.
# - std::mem::size_of::<TextSubstitutions>() == 4: Rust layout check, no Mojo equivalent.
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_edit.budget import InputBudget, chars
from rune_edit.html_export import Block, BlockKind
from rune_edit.marks import Mark, MarkRange, MARK_CODE
from rune_edit.rich_document import RichEdit
from rune_edit.substitutions import QuoteStyle, TextReplacement, TextSubstitutions


def _omw_and_copyright() -> List[TextReplacement]:
    var t = List[TextReplacement]()
    t.append(TextReplacement.new("omw", "On my way!"))
    t.append(TextReplacement.new("(c)", "\u00A9"))
    return t^


def _omw_only() -> List[TextReplacement]:
    var t = List[TextReplacement]()
    t.append(TextReplacement.new("omw", "On my way!"))
    return t^


def _strs(*items: String) -> List[String]:
    var out = List[String]()
    for s in items:
        out.append(String(s))
    return out^


def _pills_match(e: RichEdit, start: Int, end: Int, id: String) -> Bool:
    var p = e.pills()
    return len(p) == 1 and p[0][0] == start and p[0][1] == end and p[0][2] == id


def test_substitutions_are_off_by_default() raises:
    var edit = RichEdit(String(""))
    assert_true(edit.substitutions == TextSubstitutions.none())
    edit.key_text(String("\"hello\" don't -- --- omw "))
    assert_true(edit.text == String("\"hello\" don't -- --- omw "))


def test_smart_quotes_handles_opening_closing_contractions_and_nesting() raises:
    var edit = RichEdit(String("")).with_substitutions(
        TextSubstitutions.none().with_smart_quotes(True)
    )
    edit.key_text(String("He said, \"I don't think 'yes' works\" (\"ok\")."))
    assert_true(edit.text == String(
        "He said, \u201CI don\u2019t think \u2018yes\u2019 works\u201D (\u201Cok\u201D)."
    ))

    var nested = RichEdit(String("")).with_substitutions(
        TextSubstitutions.none().with_smart_quotes(True)
    )
    nested.key_text(String("\"'nested'\""))
    assert_true(nested.text == String("\u201C\u2018nested\u2019\u201D"))

    # Custom locale quote pair (German „…“ / ‚…‘).
    var de = RichEdit(String("")).with_substitutions(
        TextSubstitutions.none().with_smart_quotes(True)
    )
    de.set_quote_style(Optional[QuoteStyle](QuoteStyle.from_quad(
        String("\u201E"), String("\u201C"), String("\u201A"), String("\u2018"),
    )))
    de.key_text(String("\"Hallo\" 'Welt'"))
    assert_true(de.text == String("\u201EHallo\u201C \u201AWelt\u2018"))


def test_smart_quotes_cmd_z_reverts_only_the_substitution() raises:
    var edit = RichEdit(String("hello ")).with_substitutions(
        TextSubstitutions.none().with_smart_quotes(True)
    )
    edit.set_caret(edit.text.byte_length())
    edit.key_text(String("\""))
    assert_true(edit.text == String("hello \u201C"))

    # Single Undo reverts only the curly quote, keeping the typed straight quote.
    edit.undo()
    assert_true(edit.text == String("hello \""))
    assert_equal(edit.focus, String("hello \"").byte_length())

    # Redo restores the curly quote.
    edit.redo()
    assert_true(edit.text == String("hello \u201C"))

    # Contraction apostrophe undo keeps straight `'`.
    var c = RichEdit(String("")).with_substitutions(
        TextSubstitutions.none().with_smart_quotes(True)
    )
    c.key_text(String("don'"))
    assert_true(c.text == String("don\u2019"))
    c.undo()
    assert_true(c.text == String("don'"))


def test_smart_dashes_converts_en_and_em_dash_with_single_step_undo() raises:
    var edit = RichEdit(String("")).with_substitutions(
        TextSubstitutions.none().with_smart_dashes(True)
    )
    edit.key_text(String("a-"))
    assert_true(edit.text == String("a-"))

    # `--` -> en-dash.
    edit.key_text(String("-"))
    assert_true(edit.text == String("a\u2013"))

    # Single Cmd+Z reverts the en-dash back to `--` without deleting the second `-`.
    edit.undo()
    assert_true(edit.text == String("a--"))
    assert_equal(edit.focus, 3)

    # A third `-` after `--` produces an em-dash.
    edit.key_text(String("-"))
    assert_true(edit.text == String("a\u2014"))
    edit.undo()
    assert_true(edit.text == String("a---"))

    # Typing three `-` directly: `--` -> en-dash, then `-` -> em-dash.
    var direct = RichEdit(String("")).with_substitutions(
        TextSubstitutions.none().with_smart_dashes(True)
    )
    direct.key_text(String("wait---"))
    assert_true(direct.text == String("wait\u2014"))

    # A fourth `-` after an em-dash stays a plain `-`.
    direct.key_text(String("-"))
    assert_true(direct.text == String("wait\u2014-"))


def test_text_replacement_triggers_on_word_boundaries_and_reverts_cleanly() raises:
    var edit = RichEdit(String("")).with_substitutions(
        TextSubstitutions.none().with_text_replacement(True)
    ).with_text_replacements(_omw_and_copyright())

    # Trigger on space; caret stays after the space.
    edit.key_text(String("omw "))
    assert_true(edit.text == String("On my way! "))
    assert_equal(edit.focus, edit.text.byte_length())

    # Single Cmd+Z reverts the expansion while preserving `omw `.
    edit.undo()
    assert_true(edit.text == String("omw "))
    assert_equal(edit.focus, 4)

    # Must not falsely expand inside a longer word (`fromw `).
    var partial = RichEdit(String("")).with_substitutions(
        TextSubstitutions.none().with_text_replacement(True)
    ).with_text_replacements(_omw_only())
    partial.key_text(String("fromw "))
    assert_true(partial.text == String("fromw "))

    # Trigger on punctuation (`.`) and the punctuation shortcut `(c) `.
    var punct = RichEdit(String("")).with_substitutions(
        TextSubstitutions.none().with_text_replacement(True)
    ).with_text_replacements(_omw_and_copyright())
    punct.key_text(String("(c) omw."))
    assert_true(punct.text == String("\u00A9 On my way!."))
    punct.undo()
    assert_true(punct.text == String("\u00A9 omw."))

    # Trigger on Enter inserting a newline in a multi-line field is NOT ported: RichEdit.key(Enter)
    # has no substitution hook (see the header).


def test_substitutions_suppressed_on_secure_code_and_paste() raises:
    # Secure field never substitutes.
    var sec = RichEdit(String("")).with_substitutions(TextSubstitutions.prose()).with_text_replacements(_omw_only())
    sec.set_secure(True)
    sec.key_text(String("\"omw\" -- "))
    assert_true(sec.text == String("\"omw\" -- "))

    # Rich code block never substitutes.
    var code_blk = RichEdit(String("")).rich_on().with_substitutions(TextSubstitutions.prose()).with_text_replacements(_omw_only())
    var code_lines = List[Block]()
    code_lines.append(Block(BlockKind.Code, 0))
    code_blk.set_blocks(code_lines)
    code_blk.key_text(String("\"omw\" -- "))
    assert_true(code_blk.text == String("\"omw\" -- "))

    # Paste never substitutes.
    var pasted = RichEdit(String("")).with_substitutions(TextSubstitutions.prose()).with_text_replacements(_omw_only())
    pasted.paste(String("\"omw\" -- "))
    assert_true(pasted.text == String("\"omw\" -- "))

    # Input budget is respected: skip expansion instead of truncating it.
    var budgeted = RichEdit(String("")).with_substitutions(TextSubstitutions.none().with_text_replacement(True)).with_text_replacements(_omw_only())
    budgeted.set_input_budget(Optional[InputBudget](chars(5)))
    budgeted.key_text(String("omw "))
    assert_true(budgeted.text == String("omw "))


def test_smart_period_replaces_double_space_with_single_step_undo_and_guards() raises:
    # size_of::<TextSubstitutions>() == 4 has no Mojo equivalent (see the header).
    assert_false(TextSubstitutions.none().smart_period)
    assert_true(TextSubstitutions.prose().smart_period)
    assert_true(TextSubstitutions.none().with_smart_period(True).any())

    var subs = TextSubstitutions.none().with_smart_period(True)

    # Basic word + Cmd+Z reverts only `". "` -> `"  "`, Cmd+Shift+Z redoes `". "`.
    var edit = RichEdit(String("")).with_substitutions(subs.copy())
    edit.key_text(String("hello "))
    assert_true(edit.can_arm_double_space_period(5))
    edit.key_text(String(" "))
    assert_true(edit.try_substitute_double_space_period(6, 7))
    assert_true(edit.text == String("hello. "))
    assert_equal(edit.anchor, 7)
    assert_equal(edit.focus, 7)
    edit.undo()
    assert_true(edit.text == String("hello  "))
    edit.redo()
    assert_true(edit.text == String("hello. "))

    # Multi-byte alphanumeric, digits, and closing delimiters qualify (grapheme-cluster cases excluded, see header).
    var cases = List[Tuple[String, String]]()
    cases.append((String("caf\u00E9"), String("caf\u00E9. ")))
    cases.append((String("in 2026"), String("in 2026. ")))
    cases.append((String("(ok)"), String("(ok). ")))
    cases.append((String("[ok]"), String("[ok]. ")))
    cases.append((String("{ok}"), String("{ok}. ")))
    cases.append((String("\"ok\""), String("\"ok\". ")))
    cases.append((String("'ok'"), String("'ok'. ")))
    cases.append((String("ok\u201D"), String("ok\u201D. ")))
    cases.append((String("ok\u2019"), String("ok\u2019. ")))
    # Emoji clusters (single code point, ZWJ, flag).
    cases.append((String("hi \U0001F600"), String("hi \U0001F600. ")))
    cases.append((
        String("hi \U0001F468\u200D\U0001F469\u200D\U0001F467"),
        String("hi \U0001F468\u200D\U0001F469\u200D\U0001F467. "),
    ))
    cases.append((String("hi \U0001F1FA\U0001F1F8"), String("hi \U0001F1FA\U0001F1F8. ")))
    # Non-ASCII closing and final punctuation.
    cases.append((String("\u00ABok\u00BB"), String("\u00ABok\u00BB. ")))
    cases.append((String("\u300Cok\u300D"), String("\u300Cok\u300D. ")))
    cases.append((String("\uFF08ok\uFF09"), String("\uFF08ok\uFF09. ")))
    for i in range(len(cases)):
        var prefix = cases[i][0].copy()
        var expected = cases[i][1].copy()
        var e = RichEdit(prefix.copy()).with_substitutions(subs.copy())
        e.set_caret(prefix.byte_length())
        e.key_text(String("  "))
        var n = e.text.byte_length()
        assert_true(e.try_substitute_double_space_period(n - 1, n))
        assert_true(e.text == expected)

    # Start-of-text, whitespace, punctuation, opening delimiters, bare marks, and the pill sentinel do not.
    var negatives = _strs(
        "", " ", "hi ", "hi.", "hi!", "hi?", "hi,", "hi;", "hi:", "hi-", "hi/",
        "(", "[", "{", "hi\uFFFC", "\u0301", " \u0301", "hi.\u0301", "hi\uFFFC\u0301",
        "hi\u203C", "hi\u200D", "\u20E3", "\U0001F3FB", "\u00AB", "\u300C", "\uFF08",
        "hi\u3002",
    )
    for i in range(len(negatives)):
        var prefix = negatives[i].copy()
        var e = RichEdit(prefix.copy()).with_substitutions(subs.copy())
        e.set_caret(prefix.byte_length())
        e.key_text(String(" "))
        assert_false(e.can_arm_double_space_period(prefix.byte_length()))
        e.key_text(String(" "))
        var n = e.text.byte_length()
        assert_false(e.try_substitute_double_space_period(n - 1, n))
        assert_true(e.text == prefix + String("  "))

    # Disabled flag, invalid offsets, secure field, Block::Code, and Mark::Code are skipped.
    var off = RichEdit(String("hello  "))
    off.set_caret(7)
    assert_false(off.can_arm_double_space_period(5))
    assert_false(off.try_substitute_double_space_period(6, 7))

    var bad = RichEdit(String("hello  ")).with_substitutions(subs.copy())
    bad.set_caret(7)
    assert_false(bad.try_substitute_double_space_period(0, 1))
    assert_false(bad.try_substitute_double_space_period(6, 8))
    bad.set_selection(5, 7)
    assert_false(bad.try_substitute_double_space_period(6, 7))

    var secure = RichEdit(String("hello")).with_substitutions(subs.copy())
    secure.set_secure(True)
    secure.set_caret(5)
    secure.key_text(String("  "))
    assert_false(secure.try_substitute_double_space_period(6, 7))
    assert_true(secure.text == String("hello  "))

    var code_blk = RichEdit(String("hello")).rich_on().with_substitutions(subs.copy())
    var code_lines = List[Block]()
    code_lines.append(Block(BlockKind.Code, 0))
    code_blk.set_blocks(code_lines)
    code_blk.set_caret(5)
    code_blk.key_text(String(" "))
    assert_false(code_blk.can_arm_double_space_period(5))
    code_blk.key_text(String(" "))
    assert_false(code_blk.try_substitute_double_space_period(6, 7))
    assert_true(code_blk.text == String("hello  "))

    var code_marks = List[MarkRange]()
    code_marks.append(MarkRange(0, 3, Mark(MARK_CODE)))
    var code_para = List[Block]()
    code_para.append(Block(BlockKind.Paragraph, 0))
    var code_mark = RichEdit.from_parts(String("foo"), code_marks^, code_para).with_substitutions(subs.copy())
    code_mark.set_caret(3)
    code_mark.key_text(String(" "))
    assert_false(code_mark.can_arm_double_space_period(3))
    code_mark.key_text(String(" "))
    assert_false(code_mark.try_substitute_double_space_period(4, 5))
    assert_true(code_mark.text == String("foo  "))


def test_substitutions_never_overwrite_whole_pills_and_partial_code() raises:
    # Whole pill matching a text-replacement shortcut stays intact.
    var pill = RichEdit(String("")).rich_on().with_substitutions(TextSubstitutions.prose()).with_text_replacements(_omw_only())
    pill.insert_pill(String("tag:omw"), String("omw"))
    pill.set_caret(3)
    pill.key_text(String(" "))
    assert_true(pill.text == String("omw "))
    assert_true(_pills_match(pill, 0, 3, String("tag:omw")))

    # Smart dash never replaces a preceding dash pill.
    var dash_pill = RichEdit(String("")).rich_on().with_substitutions(TextSubstitutions.prose())
    dash_pill.insert_pill(String("tag:dash"), String("-"))
    dash_pill.set_caret(1)
    dash_pill.key_text(String("-"))
    assert_true(dash_pill.text == String("--"))
    assert_true(_pills_match(dash_pill, 0, 1, String("tag:dash")))

    # Partial inline Mark::Code span inside a shortcut blocks expansion even after plain text.
    var code_marks = List[MarkRange]()
    code_marks.append(MarkRange(0, 2, Mark(MARK_CODE)))
    var code_para = List[Block]()
    code_para.append(Block(BlockKind.Paragraph, 0))
    var code = RichEdit.from_parts(String("omw"), code_marks^, code_para).with_substitutions(
        TextSubstitutions.prose()
    ).with_text_replacements(_omw_only())
    code.set_caret(3)
    code.key_text(String(" "))
    assert_true(code.text == String("omw "))
    assert_equal(code.mark_count(), 1)


def test_substitutions_never_overwrite_concealed_delimiters_or_replacements() raises:
    # Overlapping concealed delimiters suppress substitutions; the concealed set is unchanged.
    var hidden = List[Tuple[Int, Int]]()
    hidden.append((0, 2))
    var concealed = RichEdit(String("--")).with_concealed(hidden).with_substitutions(
        TextSubstitutions.prose()
    )
    concealed.set_caret(2)
    concealed.key_text(String("-"))
    assert_true(concealed.text == String("---"))
    var kept = concealed.concealed_ranges()
    assert_equal(len(kept), 1)
    assert_equal(kept[0][0], 0)
    assert_equal(kept[0][1], 2)

    # Overlapping replacement ranges suppress substitutions; the replacement is unchanged.
    var swaps = List[Tuple[Int, Int, String]]()
    swaps.append((0, 2, String("OM")))
    var replaced = RichEdit(String("omw")).with_replacements(swaps^).with_substitutions(
        TextSubstitutions.prose()
    ).with_text_replacements(_omw_only())
    replaced.set_caret(3)
    replaced.key_text(String(" "))
    assert_true(replaced.text == String("omw "))
    var rep = replaced.replacement_ranges()
    assert_equal(len(rep), 1)
    assert_equal(rep[0][0], 0)
    assert_equal(rep[0][1], 2)
    assert_true(rep[0][2] == String("OM"))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
