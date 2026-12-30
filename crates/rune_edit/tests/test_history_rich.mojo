# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/history_json.rs
# (the tests at the end of the file) and crates/rune-edit/src/history.rs (the step, diff, push
# and trim logic). Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Value-level: the TextEdit calls in the Rust tests (set_caret, insert, undo, redo, secure,
# history_len) are replaced by History and Change calls. undo and redo below are the same steps
# applied by hand: undo pops the newest undo step onto redo, redo pops the nearest redo step onto undo.
#
# Not ported here, with the reason:
# - restore_history_json_str_rejects_excessive_values: ported (value limit).
# - restore_history_json_clamps_wide_list_and_heading_levels: needs TextEdit::from_parts and
#   blocks() to read back; the clamp itself is covered by test_history_rich_block_levels_clamp.
# - restore_history_json_str_round_trips_and_rejects_invalid_json: ported without secure or
#   group checks (the caller's job).
# - secure_fields / undo groups (history_tests.rs a_group_*): TextEdit undo_group state, part 46.10.
# - ranged_bytes_* and wipe_* tests (history.rs, history_json.rs): zeroization is not ported.
# - history_tests.rs proptest-style and edit-driven tests (typing, paste, blocks through edits):
#   need TextEdit edit methods, part 46.10.
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_edit.blocks import count_lines
from rune_edit.history import (
    KIND_DELETE,
    KIND_DELETE_RUN,
    KIND_LINE_BREAK,
    KIND_OTHER,
    KIND_TEXT,
    HISTORY_STEPS,
    RECORD_JOIN,
    RECORD_PUSH,
    RUN_CLOSED,
    RUN_DELETING,
    RUN_INSERTING,
    History,
    HistMeta,
    Prior,
    change_between,
    diff,
    step,
)
from rune_edit.history_rich import MAX_HISTORY_JSON_VALUES, history_json, restore_history_json_str
from rune_edit.html_export import Block, BlockKind
from rune_edit.marks import Mark, MarkRange, MARK_LINK
from rune_json.writer import to_string


def _prior(leads: Bool, joins: Bool, empty: Bool, collapsed: Bool) -> Prior:
    return Prior(leads, joins, empty, collapsed)


def _undo_once(mut h: History, mut text: String):
    """Undo by hand: the newest undo step applied in reverse, moved onto redo."""
    var c = h.undo.pop()
    text = c.apply(text, True)
    h.redo.append(c^)


def _redo_once(mut h: History, mut text: String):
    """Redo by hand: the nearest redo step applied forward, moved onto undo."""
    var c = h.redo.pop()
    text = c.apply(text, False)
    h.undo.append(c^)


def test_history_rich_diff_is_the_single_changed_span() raises:
    var d = diff(String("hello"), String("hello world"))
    assert_equal(d[0], 5)
    assert_equal(d[1], 0)
    assert_equal(d[2], 6)
    var e = diff(String("abcXdef"), String("abcYYdef"))
    assert_equal(e[0], 3)
    assert_equal(e[1], 1)
    assert_equal(e[2], 2)


def test_history_rich_diff_keeps_utf8_boundaries() raises:
    # "é" is two bytes (C3 A9); "è" is two bytes (C3 A8). The shared lead byte must not split.
    var d = diff(String("aé"), String("aè"))
    assert_equal(d[0], 1)
    assert_equal(d[1], 2)
    assert_equal(d[2], 2)


def test_history_rich_change_apply_both_ways() raises:
    var before_meta = HistMeta()
    var after_meta = HistMeta()
    var c = change_between(String("hello"), String("hello world"), before_meta^, after_meta^)
    assert_true(c.leads_to(String("hello"), False))
    assert_true(c.leads_to(String("hello world"), True))
    assert_false(c.leads_to(String("hello!"), True))
    assert_equal(c.apply(String("hello world"), True), "hello")
    assert_equal(c.apply(String("hello"), False), "hello world")


def test_history_rich_step_joins_typing_and_deletes_as_chromium_does() raises:
    var run = RUN_CLOSED
    assert_equal(step(run, KIND_TEXT, False), RECORD_PUSH)
    assert_equal(run, RUN_INSERTING)
    assert_equal(step(run, KIND_TEXT, False), RECORD_JOIN)
    assert_equal(step(run, KIND_LINE_BREAK, False), RECORD_JOIN)
    assert_equal(step(run, KIND_DELETE, False), RECORD_PUSH)
    assert_equal(run, RUN_DELETING)
    assert_equal(step(run, KIND_DELETE, False), RECORD_JOIN)
    assert_equal(step(run, KIND_TEXT, False), RECORD_JOIN)
    assert_equal(run, RUN_INSERTING)
    assert_equal(step(run, KIND_DELETE_RUN, False), RECORD_PUSH)
    assert_equal(run, RUN_DELETING)
    assert_equal(step(run, KIND_OTHER, False), RECORD_PUSH)
    assert_equal(run, RUN_CLOSED)


def test_history_rich_first_character_in_an_empty_field_is_its_own_step() raises:
    var run = RUN_CLOSED
    assert_equal(step(run, KIND_TEXT, True), RECORD_PUSH)
    assert_equal(run, RUN_CLOSED)
    assert_equal(step(run, KIND_TEXT, False), RECORD_PUSH)
    assert_equal(run, RUN_INSERTING)


def test_history_rich_typing_run_is_one_undo_step() raises:
    var text: String
    var h = History()
    var m0 = HistMeta()
    var m1 = HistMeta()
    var c1 = change_between(String("ab"), String("abc"), m0^, m1.copy())
    h.push_change(False, c1^, _prior(True, False, False, True), KIND_TEXT, String("abc"))
    var m2 = HistMeta()
    var c2 = change_between(String("abc"), String("abcd"), m1.copy(), m2.copy())
    h.push_change(False, c2^, _prior(True, True, False, True), KIND_TEXT, String("abcd"))
    assert_equal(len(h.undo), 1)
    assert_equal(len(h.redo), 0)
    text = String("abcd")
    _undo_once(h, text)
    assert_equal(text, "ab")


def test_history_rich_edit_that_does_not_lead_to_history_drops_it() raises:
    var h = History()
    var c1 = change_between(String("a"), String("ab"), HistMeta(), HistMeta())
    h.push_change(False, c1^, _prior(True, False, False, True), KIND_OTHER, String("ab"))
    var c2 = change_between(String("x"), String("xy"), HistMeta(), HistMeta())
    h.push_change(False, c2^, _prior(False, False, False, True), KIND_OTHER, String("xy"))
    assert_equal(len(h.undo), 1)
    assert_equal(h.undo[0].at, 1)


def test_history_rich_redo_stack_is_cleared_by_a_new_edit() raises:
    var h = History()
    var c1 = change_between(String("a"), String("ab"), HistMeta(), HistMeta())
    h.push_change(False, c1^, _prior(True, False, False, True), KIND_OTHER, String("ab"))
    var text = String("ab")
    _undo_once(h, text)
    assert_equal(len(h.redo), 1)
    var c2 = change_between(String("a"), String("ac"), HistMeta(), HistMeta())
    h.push_change(False, c2^, _prior(True, False, False, True), KIND_OTHER, String("ac"))
    assert_equal(len(h.redo), 0)
    assert_equal(len(h.undo), 1)


def test_history_rich_steps_are_bounded_and_keep_the_newest() raises:
    var h = History()
    var text = String("")
    for _ in range(HISTORY_STEPS + 5):
        var after = text + "x"
        var c = change_between(text.copy(), after.copy(), HistMeta(), HistMeta())
        h.push_change(False, c^, _prior(True, False, False, True), KIND_OTHER, after.copy())
        text = after^
    assert_equal(len(h.undo), HISTORY_STEPS)
    assert_equal(h.undo[len(h.undo) - 1].inserted, "x")


def test_history_rich_json_round_trips_and_rejects_invalid_json() raises:
    var source = History()
    var c = change_between(String("hello"), String("hello world"), HistMeta(), HistMeta())
    source.push_change(False, c^, _prior(True, False, False, True), KIND_OTHER, String("hello world"))
    var v = history_json(String("hello world"), source, 8, 1 << 20)
    assert_true(Bool(v))
    var json = to_string(v.value())

    var restored = History()
    assert_false(restore_history_json_str(String(""), String("hello world"), HistMeta(), restored))
    assert_false(restore_history_json_str(String("{not json"), String("hello world"), HistMeta(), restored))
    assert_false(restore_history_json_str(String("{}"), String("hello world"), HistMeta(), restored))
    assert_equal(len(restored.undo), 0)
    assert_equal(len(restored.redo), 0)

    assert_true(restore_history_json_str(json, String("hello world"), HistMeta(), restored))
    assert_equal(len(restored.undo), 1)
    assert_equal(len(restored.redo), 0)

    assert_false(restore_history_json_str(String("{bad"), String("hello world"), HistMeta(), restored))
    assert_equal(len(restored.undo), 1)

    var text = String("hello world")
    _undo_once(restored, text)
    assert_equal(text, "hello")
    _redo_once(restored, text)
    assert_equal(text, "hello world")


def test_history_rich_json_escapes_round_trip() raises:
    # Ported from the escape case of restore_history_json_str_handles_escapes_growth_v1_and_multi_hunk:
    # quotes, a backslash and a newline in the stored text survive JSON save and restore.
    var before = String('alpha\n"beta"\\gamma ') * 4
    var after = before + "z"
    var source = History()
    var c = change_between(before.copy(), after.copy(), HistMeta(), HistMeta())
    source.push_change(False, c^, _prior(True, False, False, True), KIND_OTHER, after.copy())
    var json = to_string(history_json(after.copy(), source, 8, 1 << 20).value())

    var restored = History()
    assert_true(restore_history_json_str(json, after.copy(), HistMeta(), restored))
    var text = after.copy()
    _undo_once(restored, text)
    assert_equal(text, before)
    _redo_once(restored, text)
    assert_equal(text, after)


def test_history_rich_json_rejects_excessive_values() raises:
    var source = History()
    var c = change_between(String("hello"), String("hello world"), HistMeta(), HistMeta())
    source.push_change(False, c^, _prior(True, False, False, True), KIND_OTHER, String("hello world"))
    var json = to_string(history_json(String("hello world"), source, 8, 1 << 20).value())
    var prefix = String(json[byte = 0 : json.byte_length() - 1])

    var small = prefix + ",\"pad\":[0]}"
    var ok = History()
    assert_true(restore_history_json_str(small, String("hello world"), HistMeta(), ok))

    var zeros = String("0,") * MAX_HISTORY_JSON_VALUES
    var huge = prefix + ",\"pad\":[" + zeros + "0]}"
    var rejected = History()
    assert_false(restore_history_json_str(huge, String("hello world"), HistMeta(), rejected))
    assert_equal(len(rejected.undo), 0)


def test_history_rich_multi_hunk_step_restores_and_redoes() raises:
    # Ported from restore_history_json_str_handles_escapes_growth_v1_and_multi_hunk.
    var multi = String(
        '{"v":2,"d":"1111X2222","undo":[{"h":[[0,"a","1111"],[2,"b","2222"]],"bl":3,"al":9,'
        '"b":{"a":0,"f":0,"m":[],"k":[],"s":[]},"a":{"a":0,"f":0,"m":[],"k":[],"s":[]}}],'
        '"redo":[{"at":9,"r":"","i":"!","bl":9,"al":10,'
        '"b":{"a":0,"f":0,"m":[],"k":[],"s":[]},"a":{"a":10,"f":10,"m":[],"k":[],"s":[]}}]}'
    )
    var h = History()
    assert_true(restore_history_json_str(multi, String("1111X2222"), HistMeta(), h))
    var text = String("1111X2222")
    _undo_once(h, text)
    assert_equal(text, "aXb")
    _redo_once(h, text)
    assert_equal(text, "1111X2222")
    _redo_once(h, text)
    assert_equal(text, "1111X2222!")


def test_history_rich_join_preserves_disjoint_hunks_and_merges_overlaps() raises:
    var base = String("abcdefghij")
    var middle = String("aXbcdefghij")
    var after = String("aXbcdefgYhij")
    var before_meta = HistMeta()
    var middle_meta = HistMeta()
    middle_meta.anchor = 2
    middle_meta.focus = 2
    var after_meta = HistMeta()
    after_meta.anchor = 2
    after_meta.focus = 2

    var first = change_between(
        base.copy(), middle.copy(), before_meta.copy(), middle_meta.copy()
    )
    var second = change_between(
        middle.copy(), after.copy(), middle_meta.copy(), after_meta.copy()
    )
    var history = History()
    history.push_change(
        False,
        first^,
        _prior(True, False, False, True),
        KIND_TEXT,
        middle.copy(),
    )
    history.push_change(
        False,
        second^,
        _prior(True, True, False, True),
        KIND_TEXT,
        after.copy(),
    )

    assert_equal(len(history.undo), 1)
    assert_equal(history.undo[0].at, 1)
    assert_equal(history.undo[0].removed, "")
    assert_equal(history.undo[0].inserted, "X")
    assert_equal(len(history.undo[0].extra), 1)
    assert_equal(history.undo[0].extra[0].at, 7)
    assert_equal(history.undo[0].extra[0].removed, "")
    assert_equal(history.undo[0].extra[0].inserted, "Y")

    var json = to_string(
        history_json(after.copy(), history, 8, 1 << 20).value()
    )
    assert_true(
        json.find(String('"h":[[1,"","X"],[7,"","Y"]]')).value() >= 0
    )
    var text = after.copy()
    _undo_once(history, text)
    assert_equal(text, base)
    _redo_once(history, text)
    assert_equal(text, after)

    var overlapping_before = String("abc")
    var overlapping_middle = String("aXbc")
    var overlapping_after = String("aYbc")
    var first_overlap = change_between(
        overlapping_before.copy(),
        overlapping_middle.copy(),
        HistMeta(),
        HistMeta(),
    )
    var second_overlap = change_between(
        overlapping_middle.copy(),
        overlapping_after.copy(),
        HistMeta(),
        HistMeta(),
    )
    var overlapping_history = History()
    overlapping_history.push_change(
        False,
        first_overlap^,
        _prior(True, False, False, True),
        KIND_TEXT,
        overlapping_middle.copy(),
    )
    overlapping_history.push_change(
        False,
        second_overlap^,
        _prior(True, True, False, True),
        KIND_TEXT,
        overlapping_after.copy(),
    )
    assert_equal(len(overlapping_history.undo), 1)
    assert_equal(len(overlapping_history.undo[0].extra), 0)
    assert_equal(overlapping_history.undo[0].at, 1)
    assert_equal(overlapping_history.undo[0].removed, "")
    assert_equal(overlapping_history.undo[0].inserted, "Y")


def test_history_rich_version_one_snapshots_restore() raises:
    # Ported from the version 1 case of restore_history_json_str_handles_escapes_growth_v1_and_multi_hunk.
    var v1 = String(
        '{"v":1,"undo":[{"b":{"t":"hi","a":2,"f":2,"m":[],"k":[],"s":[]},'
        '"a":{"t":"hi!","a":3,"f":3,"m":[],"k":[],"s":[]}}],"redo":[]}'
    )
    var h = History()
    assert_true(restore_history_json_str(v1, String("hi!"), HistMeta(), h))
    var text = String("hi!")
    _undo_once(h, text)
    assert_equal(text, "hi")


def test_history_rich_restore_rejects_a_bad_step_without_touching_history() raises:
    var target = History()
    var bad = String(
        '{"v":2,"d":"abc","undo":[{"at":0,"r":"","i":"abc","bl":0,"al":3,'
        '"b":{"a":0,"f":0,"m":[[0,1,["l","https://example.test/x"]],[1,2,["p","pill-1"]],'
        '[2,3,["fg","#112233"]]],"k":[],"s":[]},"a":{"a":3,"f":3,"m":[],"k":[],"s":[]}}],"redo":[]}'
    )
    assert_false(restore_history_json_str(bad, String("abc"), HistMeta(), target))
    assert_equal(len(target.undo), 0)
    # A mark that is empty (start == end) is rejected by the boundary check.
    var empty_mark = String(
        '{"v":2,"d":"abc","undo":[{"at":0,"r":"","i":"abc","bl":0,"al":3,'
        '"b":{"a":0,"f":0,"m":[[1,1,"b"]],"k":[],"s":[]},"a":{"a":3,"f":3,"m":[],"k":[],"s":[]}}],"redo":[]}'
    )
    assert_false(restore_history_json_str(empty_mark, String("abc"), HistMeta(), target))


def test_history_rich_link_mark_round_trips_through_json() raises:
    var before = HistMeta()
    before.marks.append(MarkRange(0, 3, Mark(MARK_LINK, String("https://example.test/a"))))
    var after = HistMeta()
    after.anchor = 3
    after.focus = 3
    var h = History()
    var c = change_between(String("abc"), String("abcd"), before^, after.copy())
    h.push_change(False, c^, _prior(True, False, False, True), KIND_OTHER, String("abcd"))
    var json = to_string(history_json(String("abcd"), h, 8, 1 << 20).value())
    var out = History()
    assert_true(restore_history_json_str(json, String("abcd"), after, out))
    assert_equal(len(out.undo), 1)
    assert_equal(out.undo[0].before.marks[0].mark.kind, MARK_LINK)
    assert_equal(out.undo[0].before.marks[0].mark.value, "https://example.test/a")


def test_history_rich_block_levels_clamp() raises:
    # Ported from restore_history_json_clamps_wide_list_and_heading_levels: wide levels clamp
    # to the crate's maxima instead of wrapping. The Block constructor applies the clamp.
    var b = Block(BlockKind.Bullet, 256)
    assert_equal(b.level, 3)
    var hd = Block(BlockKind.Heading, 0)
    assert_equal(hd.level, 1)
    var hd2 = Block(BlockKind.Heading, 99)
    assert_equal(hd2.level, 6)
    assert_equal(count_lines(String("a\nb\nc")), 3)


def test_history_rich_stored_soft_break_past_u32_is_rejected() raises:
    # Port of history_tests.rs a_stored_soft_break_past_u32_is_rejected_not_wrapped at value level:
    # the stored soft break 2^32+1 is patched into the JSON after-state; the unpatched JSON restores.
    var source = History()
    var c = change_between(String("a\nb"), String("a\ncb"), HistMeta(), HistMeta())
    source.push_change(False, c^, _prior(True, False, False, True), KIND_OTHER, String("a\ncb"))
    var json = to_string(history_json(String("a\ncb"), source, 8, 1 << 20).value())
    var patched = json.replace(String("\"s\":[]}}],\"redo\""), String("\"s\":[4294967297]}}],\"redo\""))
    assert_true(patched != json)

    var control = History()
    assert_true(restore_history_json_str(json, String("a\ncbd"), HistMeta(), control))
    var rejected = History()
    assert_false(restore_history_json_str(patched, String("a\ncbd"), HistMeta(), rejected))
    assert_equal(len(rejected.undo), 0)


def test_history_rich_stored_step_at_end_of_memory_is_rejected() raises:
    # Port of history_tests.rs a_stored_step_at_the_end_of_memory_is_rejected_not_overflowed:
    # "at" = u64::MAX must not overflow when the inserted length is added to it.
    var source = History()
    var c = change_between(String("a"), String("ab"), HistMeta(), HistMeta())
    source.push_change(False, c^, _prior(True, False, False, True), KIND_OTHER, String("ab"))
    var json = to_string(history_json(String("ab"), source, 8, 1 << 20).value())
    var patched = json.replace(
        String("\"at\":1,\"r\":\"\",\"i\":\"b\""), String("\"at\":18446744073709551615,\"r\":\"\",\"i\":\"x\"")
    )
    assert_true(patched != json)

    var control = History()
    assert_true(restore_history_json_str(json, String("abc"), HistMeta(), control))
    var rejected = History()
    assert_false(restore_history_json_str(patched, String("abc"), HistMeta(), rejected))
    assert_equal(len(rejected.undo), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
