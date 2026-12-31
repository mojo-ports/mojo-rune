# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-knobs/src/tree_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_knobs.knob import Knob
from rune_knobs.tree import (
    Group as TreeGroup, Node, Head, Plan, TreeState, plan, rows, next_tab, refilter_first,
    tree_key, refilter, DID_NOT, DID_NOW, DID_FOLD,
    query_words, contains_icase, LAYOUT_ON_SCREEN, LAYOUT_TABS, SEEN, REST,
    HEAD_PAGE, HEAD_CAPTION, HEAD_BARE, NODE_PAGE, NODE_GROUP, NODE_KNOB,
)
from rune_core.keys import Key, KeyEvent, Mods, KeyPlatform
from rune_knobs.lib import Group, Knobs
from rune_knobs.presets import code
from rune_knobs.state import close_menu, open_choice, show, undo
from rune_knobs.keys import (
    knobs_tree_key, panel_key, tree_view, step_group_index, move_index, tab_target, plain_escape,
    keybind, prev_group_keybind, next_group_keybind, group_step_chord,
)
from rune_knobs.menu.mod import group_hits, resolve_return, Menu, HIT_GROUP, HIT_KNOB, MENU_CHOICE, MENU_CLOSED


def _groups() -> List[TreeGroup]:
    # Header, Tables under "Item page"; Rows under "Sidebar"; Dock on its own.
    var a = List[Knob]()
    a.append(Knob("Header fade", "", 0.0, 10.0, 5.0, 0.0, List[String](), "How tall the fade under the header is", List[String]()))
    var b = List[Knob]()
    var lines = List[String]()
    lines.append("Lines")
    lines.append("Zebra")
    b.append(Knob("Table look", "", 0.0, 1.0, 0.0, 1.0, lines^, "", List[String]()))
    var c = List[Knob]()
    c.append(Knob("Row gap", "", 0.0, 8.0, 2.0, 0.0, List[String](), "", List[String]()))
    var d = List[Knob]()
    d.append(Knob("Dock radius", "", 0.0, 24.0, 14.0, 0.0, List[String](), "", List[String]()))
    var out = List[TreeGroup]()
    out.append(TreeGroup("Header", "Item page", a^))
    out.append(TreeGroup("Tables", "Item page", b^))
    out.append(TreeGroup("Rows", "Sidebar", c^))
    out.append(TreeGroup("Dock", "", d^))
    return out^


def _seen(gs: List[Int]) -> List[Int]:
    return gs.copy()


def _has_row(rs: List[Node], want: Node) -> Bool:
    for i in range(len(rs)):
        if rs[i].same(want):
            return True
    return False


def test_everything_starts_folded_with_a_dot_on_whats_on_screen() raises:
    var groups = _groups()
    var p = plan(TreeState.fresh(), groups, _seen([0, 3]))
    assert_equal(len(p.sections), 3)  # Item page, Sidebar, Dock
    assert_true(p.sections[0].head.same(Head(HEAD_PAGE, "Item page")))
    for s in range(len(p.sections)):
        assert_true(p.sections[s].head.kind == HEAD_BARE or not p.sections[s].open)
        for k in range(len(p.sections[s].subs)):
            assert_false(p.sections[s].subs[k].open)
    assert_true(p.sections[0].seen and not p.sections[1].seen)
    assert_true(p.sections[0].subs[0].seen and not p.sections[0].subs[1].seen)
    assert_equal(p.sections[2].head.kind, HEAD_BARE)  # a group on its own needs no page
    var rs = rows(p)
    assert_equal(len(rs), 3)
    assert_true(rs[0].same(Node.of_page("Item page")))
    assert_true(rs[1].same(Node.of_page("Sidebar")))
    assert_true(rs[2].same(Node.of_group(3)))


def test_explicit_folds_win() raises:
    var groups = _groups()
    var st = TreeState.fresh()
    st.set_folded("Header", False)
    st.set_folded("Item page", True)
    st.set_folded("Sidebar", False)
    var p = plan(st, groups, _seen([0, 3]))
    assert_true(p.sections[0].subs[0].open and not p.sections[0].open)
    assert_true(p.sections[1].open)


def test_reopening_folds_all_but_the_group_last_left_open() raises:
    var groups = _groups()
    var st = TreeState.fresh()
    st.set_folded("Sidebar", False)
    st.set_folded("Rows", False)
    st.set_folded("Item page", False)
    st.set_folded("Tables", False)
    st.group = "Tables"
    st.show_from_shut()  # close, then show again
    var p = plan(st, groups, _seen([]))
    assert_true(p.sections[0].open and p.sections[0].subs[1].open, "Tables and its page open")
    assert_true(not p.sections[0].subs[0].open and not p.sections[1].open, "the rest folded")
    st.set_folded("Tables", True)
    st.show_from_shut()
    p = plan(st, groups, _seen([]))
    assert_false(p.sections[0].open, "folded last, so nothing stays open")


def test_on_screen_layout_lists_whats_showing_first() raises:
    var groups = _groups()
    var st = TreeState.fresh()
    st.layout = LAYOUT_ON_SCREEN
    var p = plan(st, groups, _seen([1, 3]))
    assert_true(p.sections[0].head.same(Head(HEAD_CAPTION, SEEN)))
    assert_equal(p.sections[0].subs[0].g, 1)
    assert_equal(p.sections[0].subs[1].g, 3)
    assert_true(p.sections[0].subs[0].full, "it names its page")
    assert_true(p.sections[1].head.same(Head(HEAD_CAPTION, REST)))
    assert_false(p.sections[1].subs[0].open)
    assert_false(p.sections[1].subs[1].open)


def test_tabs_layout_opens_on_the_page_thats_showing() raises:
    var groups = _groups()
    var st = TreeState.fresh()
    st.layout = LAYOUT_TABS
    var p = plan(st, groups, _seen([2]))
    assert_equal(p.tab, "Sidebar")
    assert_equal(len(p.tabs), 3)
    assert_equal(len(p.sections[0].subs), 1)
    assert_equal(p.sections[0].subs[0].g, 2)
    st.tab = next_tab(p, False)
    assert_equal(plan(st, groups, _seen([2])).tab, "Dock")


def test_slash_then_a_query_filters_by_name_and_description() raises:
    # The filter's result side; the key side (`/`, typing, Esc) is in the next test.
    var groups = _groups()
    var st = TreeState.fresh()
    st.query = "tall"
    var first = refilter_first(st, groups, _seen([]))
    var p = plan(st, groups, _seen([]))
    var rs = rows(p)
    assert_equal(len(rs), 2)
    assert_true(rs[0].same(Node.of_group(0)))
    assert_true(rs[1].same(Node.of_knob(0, 0)), "matches the description of Header fade")
    assert_true(first.same(Node.of_knob(0, 0)), "the keyboard lands on the first match")


def test_query_words_are_lowercase_and_split() raises:
    var w = query_words("  Tall   FADE ")
    assert_equal(len(w), 2)
    assert_equal(w[0], "tall")
    assert_equal(w[1], "fade")
    assert_true(contains_icase("How TALL it is", "tall"))


def test_row_walk_and_tab_targets() raises:
    # The arithmetic under ↑ ↓ and Tab (the key handlers are deferred with `tree_key`).
    assert_equal(move_index(3, -1, True), 0)
    assert_equal(move_index(3, -1, False), 2)
    assert_equal(move_index(3, 2, True), 2)
    assert_equal(move_index(3, 0, False), 0)
    var heads = List[Int]()
    heads.append(0)
    heads.append(4)
    heads.append(9)
    assert_equal(tab_target(heads, 4, False), 9)
    assert_equal(tab_target(heads, 9, False), 0, "wraps")
    assert_equal(tab_target(heads, 4, True), 0)
    assert_equal(tab_target(heads, -1, True), 9)


def test_group_hits_lists_groups_then_knobs() raises:
    var groups = _groups()
    var all = group_hits(groups, "")
    assert_equal(len(all), 4)
    var hits = group_hits(groups, "fade")
    assert_equal(len(hits), 1)
    assert_equal(hits[0].kind, HIT_KNOB)
    assert_equal(hits[0].g, 0)
    assert_equal(hits[0].i, 0)
    var names = List[String]()
    names.append("Header")
    names.append("Tables")
    assert_equal(step_group_index(names, "Tables", False), 0)


def test_resolve_return_prefers_a_real_key() raises:
    var closed = Menu.closed()
    assert_equal(resolve_return(closed, "knobs-row-3"), "knobs-row-3")
    assert_equal(resolve_return(closed, "#x"), "knobs-panel")


def _knobs_key(mut k: Knobs, groups: List[TreeGroup], seen: List[Int], ev: KeyEvent) -> Int:
    var p = plan(tree_view(k), groups, seen)
    return knobs_tree_key(k, groups, p, ev)


def test_number_keys_pick_the_keyboard_choices_option() raises:
    # tree_tests.rs `number_keys_pick_the_keyboard_choices_option`, on the Knobs value store.
    var groups = _groups()
    var k = Knobs.default()
    k.open = True
    k.set_folded("Item page", False)
    k.set_folded("Tables", False)
    var seen = _seen([0, 3])
    var p = plan(tree_view(k), groups, seen)
    k.at = Node.of_knob(1, 0)
    k.has_at = True
    assert_true(_has_row(rows(p), Node.of_knob(1, 0)))
    var table = groups[1].knobs[0].copy()
    assert_equal(_knobs_key(k, groups, seen, KeyEvent.from_key(Key.Text("2"))), DID_NOW)
    assert_equal(k.get(table), 1.0, "2 picks Zebra")
    _ = _knobs_key(k, groups, seen, KeyEvent.from_key(Key.Text("3")))
    assert_equal(k.get(table), 1.0, "past the last option does nothing")
    assert_true(undo(k))
    assert_equal(k.get(table), 0.0, "undoable")


def test_arrows_walk_rows_and_fold_headers() raises:
    # tree_tests.rs `arrows_walk_rows_and_fold_headers`, on the Knobs value store.
    var groups = _groups()
    var k = Knobs.default()
    k.open = True
    var none = _seen([])
    assert_equal(_knobs_key(k, groups, none, KeyEvent.from_key(Key.Down())), DID_NOW)
    assert_true(k.at.kind == NODE_PAGE and k.at.page == "Item page")
    assert_equal(_knobs_key(k, groups, none, KeyEvent.from_key(Key.Right())), DID_FOLD)
    assert_true("Item page" in k.unfolded)
    assert_equal(_knobs_key(k, groups, none, KeyEvent.from_key(Key.Left())), DID_FOLD)
    assert_true("Item page" in k.folded)
    assert_equal(_knobs_key(k, groups, none, KeyEvent.from_key(Key.Down())), DID_NOW)
    assert_true(k.at.kind == NODE_PAGE and k.at.page == "Sidebar", "the folded page's rows are skipped")
    assert_equal(_knobs_key(k, groups, none, KeyEvent.from_key(Key.Right())), DID_FOLD)
    assert_true("Sidebar" in k.unfolded)
    assert_equal(_knobs_key(k, groups, none, KeyEvent.from_key(Key.Right())), DID_NOW)
    assert_true(k.at.kind == NODE_GROUP and k.at.g == 2, "→ on an open header goes in")
    _ = _knobs_key(k, groups, none, KeyEvent.from_key(Key.Right()))
    _ = _knobs_key(k, groups, none, KeyEvent.from_key(Key.Right()))
    assert_true(k.at.kind == NODE_KNOB and k.at.g == 2 and k.at.i == 0)
    var row_gap = groups[2].knobs[0].copy()
    assert_equal(_knobs_key(k, groups, none, KeyEvent.from_key(Key.Right())), DID_NOW)
    assert_true(abs(k.get(row_gap) - 2.08) < 1e-4, "→ on a knob steps it")
    assert_equal(k.group, "Rows")


def test_slash_filter_keys_before_the_field_is_wired() raises:
    # tree_tests.rs `slash_then_a_query_filters_by_name_and_description`, key side. The field's
    # own text (rune::TextEdit) is not here: `/` sets the editing flag and the query is set directly.
    var groups = _groups()
    var st = TreeState.fresh()
    var none = _seen([])
    assert_equal(tree_key(st, groups, plan(st, groups, none), KeyEvent.from_key(Key.Text("t"))), DID_NOT)
    assert_equal(st.query, "", "a letter alone doesn't filter")
    assert_equal(tree_key(st, groups, plan(st, groups, none), KeyEvent.from_key(Key.Text("/"))), DID_NOW)
    assert_true(st.filtering)
    assert_equal(tree_key(st, groups, plan(st, groups, none), KeyEvent.from_key(Key.Text("t"))), DID_NOT, "the field takes typing")
    assert_equal(tree_key(st, groups, plan(st, groups, none), KeyEvent.from_key(Key.Right())), DID_NOT, "and ← →")
    st.query = "tall"
    refilter(st, groups, plan(st, groups, none))
    var p = plan(st, groups, none)
    assert_true(_has_row(rows(p), Node.of_group(0)) and _has_row(rows(p), Node.of_knob(0, 0)))
    assert_true(st.at.kind == NODE_KNOB and st.at.g == 0 and st.at.i == 0, "the keyboard lands on the first match")
    assert_equal(tree_key(st, groups, plan(st, groups, none), KeyEvent.from_key(Key.Escape())), DID_NOW)
    assert_false(st.filtering)
    assert_equal(st.query, "tall", "Esc stops typing and keeps the matches")
    assert_equal(tree_key(st, groups, plan(st, groups, none), KeyEvent.from_key(Key.Escape())), DID_NOW)
    assert_equal(st.query, "", "a second Esc clears the filter")


def test_plain_escape_needs_no_modifier() raises:
    assert_true(plain_escape(KeyEvent.from_key(Key.Escape())))
    var m = Mods()
    m.shift = True
    assert_false(plain_escape(KeyEvent(Key.Escape(), m)))
    assert_false(plain_escape(KeyEvent.from_key(Key.Enter())))


def _ev(s: String, m: Mods) -> KeyEvent:
    return KeyEvent(Key.Text(s), m)


def _mods(ctrl: Bool, alt: Bool, cmd: Bool, shift: Bool) -> Mods:
    var m = Mods()
    m.ctrl = ctrl
    m.alt = alt
    m.cmd = cmd
    m.shift = shift
    return m


def test_toggle_chord_is_ctrl_alt_cmd_k_on_mac() raises:
    var kb = keybind()
    assert_true(kb.matches_on(_ev("k", _mods(True, True, True, False)), KeyPlatform.Mac))
    assert_false(kb.matches_on(_ev("k", _mods(True, True, False, True)), KeyPlatform.Mac))
    assert_false(kb.matches_on(_ev("j", _mods(True, True, True, False)), KeyPlatform.Mac))


def test_toggle_chord_is_ctrl_alt_shift_k_elsewhere() raises:
    var kb = keybind()
    assert_true(kb.matches_on(_ev("K", _mods(False, True, True, True)), KeyPlatform.Linux))
    assert_false(kb.matches_on(_ev("k", _mods(True, True, True, False)), KeyPlatform.Linux))
    assert_true(kb.matches_on(_ev("k", _mods(True, True, False, True)), KeyPlatform.Windows))
    assert_false(kb.matches_on(_ev("k", _mods(True, True, True, False)), KeyPlatform.Windows))


def test_group_steps_are_bracket_chords() raises:
    assert_true(group_step_chord(_ev("[", _mods(True, True, False, False)), KeyPlatform.Mac).value())
    assert_false(group_step_chord(_ev("]", _mods(True, True, False, False)), KeyPlatform.Mac).value())
    assert_true(group_step_chord(_ev("{", _mods(True, True, False, True)), KeyPlatform.Linux).value())
    assert_false(group_step_chord(_ev("[", _mods(False, False, False, False)), KeyPlatform.Mac))


def test_keybind_constants_match_upstream_shapes() raises:
    assert_equal(prev_group_keybind().mac.key, 91)
    assert_equal(next_group_keybind().other.key, 93)


def test_shifted_choice_presets_keys_menu_and_tree_use_min_offset() raises:
    # tests.rs `shifted_choice_presets_keys_menu_and_tree_use_min_offset`: choices whose value
    # range starts off zero, through the code view, the panel keys, the dropdown and the tree.
    var neg = Knob.choice("Neg", ["low", "mid", "high"], 0)
    neg.min = -2.0
    neg.max = 0.0
    neg.default = -1.0
    var pos = Knob.choice("Pos", ["alpha", "beta", "gamma"], 0)
    pos.min = 5.0
    pos.max = 7.0
    pos.default = 6.0
    var knobs = List[Knob]()
    knobs.append(neg.copy())
    knobs.append(pos.copy())
    var gs = List[Group]()
    gs.append(Group.new("Offset", "off", knobs.copy()))
    var tg = List[TreeGroup]()
    tg.append(TreeGroup("Offset", "", knobs.copy()))
    var k = Knobs.default()
    show(k)

    assert_equal(code(k, gs[0]), "Neg = -1 (mid)\nPos = 6 (beta)")
    k.set(neg, -2.0)
    k.set(pos, 7.0)
    assert_equal(code(k, gs[0]), "Neg = -2 (low)\nPos = 7 (gamma)")

    assert_true(open_choice(k, gs, "Pos"))
    assert_true(k.menu.kind == MENU_CHOICE and k.menu.cursor == 2)
    assert_true(panel_key(k, gs, KeyEvent.from_key(Key.Enter())))
    assert_true(not k.menu.is_open())
    assert_equal(k.get(pos), 7.0)

    assert_true(open_choice(k, gs, "Pos"))
    assert_true(panel_key(k, gs, KeyEvent.from_key(Key.Down())))
    assert_true(panel_key(k, gs, KeyEvent.from_key(Key.Text(" "))))
    assert_equal(k.get(pos), 5.0)

    assert_true(open_choice(k, gs, "Pos"))
    assert_true(panel_key(k, gs, KeyEvent.from_key(Key.Text("2"))))
    assert_equal(k.get(pos), 6.0)

    assert_true(open_choice(k, gs, "Neg"))
    assert_true(k.menu.kind == MENU_CHOICE and k.menu.cursor == 0)
    assert_true(panel_key(k, gs, KeyEvent.from_key(Key.Down())))
    assert_true(panel_key(k, gs, KeyEvent.from_key(Key.Enter())))
    assert_equal(k.get(neg), -1.0)

    k.cursor = 0
    assert_true(panel_key(k, gs, KeyEvent.from_key(Key.Enter())))
    assert_true(k.menu.kind == MENU_CHOICE and k.menu.cursor == 1)
    assert_true(panel_key(k, gs, KeyEvent.from_key(Key.Escape())))
    assert_true(panel_key(k, gs, KeyEvent.from_key(Key.Text(" "))))
    assert_true(k.menu.kind == MENU_CHOICE and k.menu.cursor == 1)
    assert_true(panel_key(k, gs, KeyEvent.from_key(Key.Escape())))
    assert_true(panel_key(k, gs, KeyEvent.from_key(Key.Text("3"))))
    assert_equal(k.get(neg), 0.0)

    k.cursor = 1
    assert_true(panel_key(k, gs, KeyEvent.from_key(Key.Text("1"))))
    assert_equal(k.get(pos), 5.0)

    k.set_folded("Offset", False)
    var seen = List[Int]()
    var p = plan(tree_view(k), tg, seen)
    k.has_at = True
    k.at = Node.of_knob(0, 0)
    assert_equal(knobs_tree_key(k, tg, p, KeyEvent.from_key(Key.Enter())), DID_NOW)
    assert_true(k.menu.kind == MENU_CHOICE and k.menu.cursor == 2)
    close_menu(k)
    assert_equal(knobs_tree_key(k, tg, p, KeyEvent.from_key(Key.Text(" "))), DID_NOW)
    assert_true(k.menu.kind == MENU_CHOICE and k.menu.cursor == 2)
    close_menu(k)
    assert_equal(knobs_tree_key(k, tg, p, KeyEvent.from_key(Key.Text("1"))), DID_NOW)
    assert_equal(k.get(neg), -2.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
