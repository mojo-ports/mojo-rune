# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/budget_tests.rs
# (the RichEdit cases: pill insertion and replacement under AllEdits and UserInputOnly budgets,
# UTF-16 versus char measurement, control-character flattening, and typed, paste, Enter and
# zero-budget rejection). TextEdit::new("").rich() maps onto RichEdit(""). Not ported: the
# multi-caret cases (RichEdit has one caret), IME commit through finish_composition, and the
# HTML paste case (paste_html needs the html_parse entry point; the paste fallback is covered
# by the plain paste assertions below). Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true

from rune_edit.budget import InputBudget, chars, utf16, utf16_user
from rune_edit.rich_document import RichEdit
from rune_edit.single_line import Key


def test_pill_insertion_respects_all_edits_budget_atomically() raises:
    var e = RichEdit(String("ab")).rich_on().with_input_budget(chars(2))
    assert_true(e.is_pristine())
    e.insert_pill(String("u:ada"), String("@Ada"))
    assert_true(e.text == String("ab"))
    assert_equal(len(e.pills()), 0)
    assert_equal(e.range(), (2, 2))
    assert_equal(e.history_len(), (0, 0))
    assert_true(e.is_pristine())

    e.replace_with_pill(1, 2, String("u:ada"), String("@Ada"))
    assert_true(e.text == String("ab"))
    assert_equal(len(e.pills()), 0)
    assert_equal(e.range(), (2, 2))
    assert_equal(e.history_len(), (0, 0))

    # One unit of room: a rejected pill leaves an open typing run intact.
    var run = RichEdit(String("a")).rich_on().with_input_budget(chars(3))
    run.key_text(String("b"))
    assert_true(run.text == String("ab"))
    assert_equal(run.history_len(), (1, 0))
    run.insert_pill(String("u:ada"), String("@Ada"))
    assert_true(run.text == String("ab"))
    assert_equal(len(run.pills()), 0)
    assert_equal(run.history_len(), (1, 0))
    run.key_text(String("c"))
    assert_true(run.text == String("abc"))
    assert_equal(run.history_len(), (1, 0))


def test_pill_replacement_exact_fit_and_cover_pills_expansion() raises:
    # "@query" (bytes 3..9) replaced by "@Ada" fits chars(7) exactly.
    var mention = RichEdit(String("hi @query")).rich_on().with_input_budget(chars(7))
    mention.replace_with_pill(3, 9, String("u:ada"), String("@Ada"))
    assert_true(mention.text == String("hi @Ada"))
    assert_equal(mention.range(), (7, 7))
    var mp = mention.pills()
    assert_equal(len(mp), 1)
    assert_equal(mp[0][0], 3)
    assert_equal(mp[0][1], 7)

    # Cutting into "@LongPill" (0..9) covers the whole pill before budgeting.
    var expand = RichEdit(String("")).rich_on().with_input_budget(chars(9))
    expand.insert_pill(String("p:orig"), String("@LongPill"))
    assert_true(expand.text == String("@LongPill"))
    var ep = expand.pills()
    assert_equal(len(ep), 1)
    assert_equal(ep[0][1], 9)

    # "@MuchLonger" (11 chars > 9) is rejected whole, keeping the original pill and id.
    var hist = expand.history_len()
    expand.replace_with_pill(2, 5, String("p:too-long"), String("@MuchLonger"))
    assert_true(expand.text == String("@LongPill"))
    var kept = expand.pills()
    assert_equal(len(kept), 1)
    assert_true(kept[0][2] == String("p:orig"))
    assert_equal(expand.history_len(), hist)

    # "@Short" (6 chars <= 9) expands the cover to 0..9 and succeeds.
    expand.replace_with_pill(2, 5, String("p:short"), String("@Short"))
    assert_true(expand.text == String("@Short"))
    assert_equal(expand.range(), (6, 6))
    var sp = expand.pills()
    assert_equal(len(sp), 1)
    assert_equal(sp[0][0], 0)
    assert_equal(sp[0][1], 6)
    assert_true(sp[0][2] == String("p:short"))


def test_pill_budget_utf16_vs_chars_and_sanitized_control_chars() raises:
    # "@🦀" is 2 scalars (chars) but 3 UTF-16 units.
    var u16_reject = RichEdit(String("a")).rich_on().with_input_budget(utf16(3))
    u16_reject.insert_pill(String("u:crab"), String("@🦀"))
    assert_true(u16_reject.text == String("a"))
    assert_equal(len(u16_reject.pills()), 0)

    var u16_fit = RichEdit(String("a")).rich_on().with_input_budget(utf16(4))
    u16_fit.insert_pill(String("u:crab"), String("@🦀"))
    assert_true(u16_fit.text == String("a@🦀"))
    var f = u16_fit.pills()
    assert_equal(len(f), 1)
    assert_equal(f[0][0], 1)
    assert_equal(f[0][1], 6)

    var chars_fit = RichEdit(String("a")).rich_on().with_input_budget(chars(3))
    chars_fit.insert_pill(String("u:crab"), String("@🦀"))
    assert_true(chars_fit.text == String("a@🦀"))
    assert_equal(len(chars_fit.pills()), 1)

    # Control characters flatten to spaces before measuring: "@a\r\n" becomes "@a  " (4 chars).
    var ctrl_reject = RichEdit(String("")).rich_on().with_input_budget(chars(3))
    ctrl_reject.insert_pill(String("u:ctrl"), String("@a\r\n"))
    assert_true(ctrl_reject.text == String(""))
    assert_equal(len(ctrl_reject.pills()), 0)

    var ctrl_fit = RichEdit(String("")).rich_on().with_input_budget(chars(4))
    ctrl_fit.insert_pill(String("u:ctrl"), String("@a\r\n"))
    assert_true(ctrl_fit.text == String("@a  "))
    var cp = ctrl_fit.pills()
    assert_equal(len(cp), 1)
    assert_equal(cp[0][1], 4)


def test_pill_insertion_stays_unrestricted_under_user_input_only() raises:
    var e = RichEdit(String("ab")).rich_on().with_input_budget(utf16_user(2))
    e.insert_pill(String("u:ada"), String("@Ada"))
    assert_true(e.text == String("ab@Ada"))
    var p = e.pills()
    assert_equal(len(p), 1)
    assert_equal(p[0][0], 2)
    assert_equal(p[0][1], 6)

    e.replace_with_pill(0, 2, String("u:crab"), String("@🦀Long"))
    assert_true(e.text == String("@🦀Long@Ada"))
    var q = e.pills()
    assert_equal(len(q), 2)
    assert_equal(q[0][1], 9)
    assert_equal(q[1][1], 13)


def test_programmatic_insert_budget_depends_on_scope() raises:
    # UserInputOnly: programmatic insert is unrestricted, typing and paste are capped.
    var u = RichEdit(String("ab")).rich_on().with_input_budget(utf16_user(4))
    u.insert(String("🦀🦀"))
    assert_true(u.text == String("ab🦀🦀"))
    u.key_text(String("z"))
    u.paste(String("zz"))
    assert_true(u.text == String("ab🦀🦀"))

    # AllEdits (default) caps programmatic insert at the budget.
    var all = RichEdit(String("ab")).rich_on().with_input_budget(utf16(4))
    all.insert(String("🦀🦀"))
    assert_true(all.text == String("ab🦀"))


def test_full_rejection_adds_no_undo_step_and_keeps_typing_run() raises:
    var e = RichEdit(String("a")).rich_on().with_input_budget(utf16_user(3))
    e.key_text(String("b"))
    assert_true(e.text == String("ab"))
    assert_equal(e.history_len(), (1, 0))

    # A rejected paste (2 UTF-16 units into 1 unit of room) adds no undo step.
    e.paste(String("🦀"))
    assert_true(e.text == String("ab"))
    assert_equal(e.history_len(), (1, 0))
    e.key_text(String("c"))
    assert_true(e.text == String("abc"))
    assert_equal(e.history_len(), (1, 0))

    # A collapsed caret at full cap rejects Shift+Enter without a line break.
    var before = e.history_len()
    _ = e.key(Key.Enter, True)
    assert_true(e.text == String("abc"))
    assert_equal(len(e.blocks_dense()), 1)
    assert_equal(e.history_len(), before)

    # Zero budget rejects user typing and keeps the selection, but permits deletion.
    var zero = RichEdit(String("xy")).rich_on().with_input_budget(utf16_user(0))
    zero.set_selection(0, 1)
    zero.key_text(String("a"))
    assert_true(zero.text == String("xy"))
    assert_equal(zero.range(), (0, 1))
    assert_equal(zero.history_len(), (0, 0))
    _ = zero.key(Key.Backspace)
    assert_true(zero.text == String("y"))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
