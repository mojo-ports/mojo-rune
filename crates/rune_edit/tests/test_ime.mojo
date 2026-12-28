# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/ime.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_edit.ime import (
    Clause,
    ImeEffectKind,
    ImeEvent,
    ImeEventKind,
    ImeSession,
    ImeText,
    ime_text,
    ime_text_window,
)


def _assert_clauses(actual: List[Clause], expected: List[Clause]) raises:
    assert_equal(len(actual), len(expected))
    for i in range(len(actual)):
        assert_equal(actual[i].start, expected[i].start)
        assert_equal(actual[i].end, expected[i].end)
        assert_equal(actual[i].is_target, expected[i].is_target)


def test_preedit_clamps_cursor_and_synthesizes_target_clauses() raises:
    var session = ImeSession()
    var clauses = List[Clause]()
    var effect = session.step(ImeEvent.preedit("aéz", Optional((2, 1)), clauses))
    assert_true(effect.kind == ImeEffectKind.Ignore)
    assert_true(session.is_composing())
    assert_equal(session.preedit().value(), "aéz")
    assert_equal(session.cursor().value(), (1, 1))
    _assert_clauses(session.clauses(), List[Clause]([Clause.new(0, 4)]))

    _ = session.step(ImeEvent.information(ImeEventKind.Cancel))
    var active = List[Clause]()
    var effect2 = session.step(ImeEvent.preedit("aéz", Optional((1, 3)), active))
    assert_true(effect2.kind == ImeEffectKind.Ignore)
    var made = session.clauses()
    _assert_clauses(made, List[Clause]([Clause.new(0, 1), Clause.new(1, 3, True), Clause.new(3, 4)]))
    assert_equal(session.target().value(), (1, 3))


def test_explicit_clauses_are_kept_only_when_all_ranges_are_valid() raises:
    var session = ImeSession()
    var valid = List[Clause]([Clause.new(0, 1), Clause.new(1, 3, True)])
    _ = session.step(ImeEvent.preedit("aé", None, valid))
    _assert_clauses(session.clauses(), List[Clause]([Clause.new(0, 1), Clause.new(1, 3, True)]))
    var invalid = List[Clause]([Clause.new(0, 1), Clause.new(2, 3)])
    _ = session.step(ImeEvent.preedit("aé", None, invalid))
    _assert_clauses(session.clauses(), List[Clause]([Clause.new(0, 3)]))
    _ = session.step(ImeEvent.preedit("", None, List[Clause]()))
    assert_false(session.is_composing())


def test_select_preserves_composition_and_finish_commits_marked_text() raises:
    var session = ImeSession()
    var select = session.step(ImeEvent.select(4, 9))
    assert_true(select.kind == ImeEffectKind.Select)
    assert_equal(select.start, 4)
    assert_equal(select.end, 9)
    _ = session.step(ImeEvent.preedit("marked", None, List[Clause]()))
    _ = session.step(ImeEvent.information(ImeEventKind.Enabled))
    _ = session.step(ImeEvent.information(ImeEventKind.Disabled))
    assert_true(session.is_composing())
    var finish = session.step(ImeEvent.information(ImeEventKind.Finish))
    assert_true(finish.kind == ImeEffectKind.Commit)
    assert_equal(finish.text, "marked")
    assert_false(session.is_composing())


def test_commit_and_cancel_clear_composition() raises:
    var session = ImeSession()
    _ = session.step(ImeEvent.preedit("old", None, List[Clause]()))
    var commit = session.step(ImeEvent.commit("done"))
    assert_true(commit.kind == ImeEffectKind.Commit)
    assert_equal(commit.text, "done")
    assert_false(session.is_composing())
    _ = session.step(ImeEvent.preedit("discard", None, List[Clause]()))
    _ = session.step(ImeEvent.information(ImeEventKind.Cancel))
    assert_false(session.is_composing())


def test_ime_text_is_same_paragraph_and_bounded_to_context() raises:
    var document = String("a") * 1200 + "\n" + String("b") * 1200
    var context = ime_text(document, 1100, 1100).value().copy()
    assert_equal(context.start, 76)
    assert_equal(context.selection(), (1024, 1024))
    assert_equal(context.text.byte_length(), 1124)
    assert_true(context.text == String("a") * 1124)

    var blocked = ime_text(document, 1100, 1100, True, False)
    assert_false(Bool(blocked))
    var composing = ime_text(document, 1100, 1100, False, True)
    assert_false(Bool(composing))

    var words = ImeText("hello world", 0, 0, 0)
    assert_equal(words.word_at(2), (0, 5))
    assert_equal(words.word_at(5), (5, 5))
    assert_equal(words.word_at(8), (6, 11))


def test_ime_text_window_holds_origin_and_never_splits_crlf() raises:
    var document = String("line123456\n") * 1200
    var initial = ime_text_window(document, 0, 0).value().copy()
    assert_equal(initial.start, 0)
    assert_equal(initial.text.byte_length(), 4096)

    var edge = 4096 - 512
    for pos in List[Int]([11, 110, 1100, 2200, edge]):
        var held = ime_text_window(document, pos, pos, Optional(initial.start)).value().copy()
        assert_equal(held.start, 0)
        assert_equal(held.selection(), (pos, pos))

    var recentered = ime_text_window(document, edge + 1, edge + 1, Optional(initial.start)).value().copy()
    assert_true(recentered.start > 0)
    assert_true(recentered.text.byte_length() <= 4096)
    var back = ime_text_window(document, edge, edge, Optional(recentered.start)).value().copy()
    assert_equal(back.start, recentered.start)

    var crlf = ime_text_window("ab\r\ncd", 3, 5, None, 2).value().copy()
    assert_equal(crlf.start, 3)
    assert_equal(crlf.text, "\nc")
    assert_equal(crlf.selection(), (0, 2))

    var too_large = ime_text_window(document, 0, 8192, None, 4096)
    assert_false(Bool(too_large))
    var secure = ime_text_window(document, 0, 0, None, 4096, True, False)
    assert_false(Bool(secure))
    var composing = ime_text_window(document, 0, 0, None, 4096, False, True)
    assert_false(Bool(composing))


def test_ime_text_window_keeps_utf8_boundaries_for_large_text() raises:
    var unit = "😀aé日\r\n"
    var document = unit * 6000
    for pos in List[Int]([0, 336, 1992, 4092, 9000, 36000, 71988]):
        var at = pos
        var window = ime_text_window(document, at, at).value().copy()
        assert_true(window.text.byte_length() <= 4096)
        assert_true(window.start >= 0)
        assert_true(window.start + window.text.byte_length() <= document.byte_length())
        assert_equal(window.start + window.selection_start, at)
        assert_equal(window.selection_start, window.selection_end)

    var large_selection = ime_text_window(document, 0, document.byte_length())
    assert_false(Bool(large_selection))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
