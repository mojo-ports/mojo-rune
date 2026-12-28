# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-knobs/src/tests.rs (state
# tests) and the inline test in crates/rune-knobs/src/state.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Deferred to step 129.68 (need rune::Spring, rune::TextEdit, the drag header, layer, side or
# actions): `Knobs::slide` and `fold_spring` (rune::Spring); `set_query`'s TextEdit sync;
# `panel_offset` and `reset_panel_offset` (drag header).
#
# Upstream tests: 5 pass here (4 from tests.rs, plus the inline values_and_saved_maps test in
# state.rs); test_show_close_toggle_pick is a local check. Golden (golden/presets/) not written: presets.rs and state.rs
# use crate::Group/Knobs from lib.rs, which pulls in the view and side modules and the rune
# facade, so a stub-free Rust driver is not possible yet (waits for 129.68).
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from std.math import floor
from rune_knobs.knob import Knob
from rune_knobs.lib import Group, Knobs, Preset, NamedValue, DEFAULT
from rune_knobs.presets import preset, apply, reset, active, drifted, save, delete, code
from rune_knobs.state import (
    show, close, toggle, pick, change, undo, redo, keep, keep_some, revert, random,
    open_groups, filter_groups, open_choice, hover,
)


def _a() -> Knob:
    return Knob.new("A", 0.0, 10.0, 5.0)


def _b() -> Knob:
    return Knob("B", "", -1.0, 1.0, 0.0, 0.5, List[String](), "", List[String]())


def _c() -> Knob:
    var labels = List[String]()
    labels.append("x")
    labels.append("y")
    labels.append("z")
    return Knob.choice("C", labels^, 0)


def _group() -> Group:
    # Upstream `G`: A, B, C with one preset "Wide" (A = 9).
    var knobs = List[Knob]()
    knobs.append(_a())
    knobs.append(_b())
    knobs.append(_c())
    var vals = List[NamedValue]()
    vals.append(NamedValue("A", 9.0))
    var presets = List[Preset]()
    presets.append(Preset("Wide", vals^))
    return Group("G", "g", knobs^, presets^, DEFAULT, "")


def _one(d: Knob) -> List[Knob]:
    var out = List[Knob]()
    out.append(d.copy())
    return out^


def _same(a: Dict[String, Float32], b: Dict[String, Float32]) raises -> Bool:
    if len(a) != len(b):
        return False
    for kv in a.items():
        if kv.key not in b or b[kv.key] != kv.value:
            return False
    return True


def test_show_close_toggle_pick() raises:
    var k = Knobs.default()
    show(k)
    assert_true(k.open)
    close(k)
    assert_false(k.open)
    toggle(k)
    assert_true(k.open)
    toggle(k)
    assert_false(k.open)
    pick(k, "G")
    assert_equal(k.group, "G")
    assert_false(k.picking)


def test_random_stays_in_range_and_on_steps() raises:
    var g = _group()
    var k = Knobs.default()
    for _ in range(200):
        random(k, g)
        for d in g.knobs:
            var v = k.get(d)
            assert_true(v >= d.min and v <= d.max, d.name)
        var b2 = k.get(g.knobs[1]) * 2.0
        assert_equal(b2 - floor(b2), 0.0)
        var c = k.get(g.knobs[2])
        assert_equal(c - floor(c), 0.0)
    var before = k.values.copy()
    random(k, g)
    assert_true(undo(k))
    assert_true(_same(before, k.values))


def test_presets_reset_and_undo() raises:
    var g = _group()
    var a = _a()
    var k = Knobs.default()
    apply(k, g, "Wide")
    assert_equal(k.values["A"], 9.0)
    assert_equal(active(k, g), "Wide")
    k.set(a, 2.0)
    assert_true(drifted(k, g, "Wide"))
    reset(k, g)
    assert_equal(k.get(a), 9.0)  # reset goes back to the active preset first
    reset(k, g)
    assert_equal(len(k.values), 0)
    assert_equal(active(k, g), "Default")
    assert_true(undo(k))
    assert_equal(k.get(a), 9.0)
    k.set(a, 3.0)
    var name = save(k, g)
    apply(k, g, DEFAULT)
    apply(k, g, name)
    assert_equal(k.get(a), 3.0)
    assert_equal(code(k, g), "A = 3\nB = 0\nC = 0 (x)")


def test_change_undoes_and_redoes_and_a_new_change_drops_redo() raises:
    var a = _a()
    var c = _c()
    var b = _b()
    var k = Knobs.default()
    change(k, a, 7.0)
    change(k, a, 7.0)
    change(k, c, 2.0)
    assert_true(undo(k))
    assert_equal(k.get(a), 7.0)
    assert_equal(k.get(c), 0.0)
    assert_true(redo(k))
    assert_equal(k.get(c), 2.0)
    assert_true(undo(k))
    assert_true(undo(k))
    assert_equal(len(k.values), 0)  # a repeat of the same value is no change
    assert_false(undo(k))
    assert_true(redo(k))
    change(k, b, 0.5)
    assert_false(k.can_redo())


def test_keep_marks_what_differs_and_revert_goes_back_undoably() raises:
    var g = _group()
    var a = _a()
    var b = _b()
    var c = _c()
    var k = Knobs.default()
    k.set(a, 8.0)
    assert_true(k.differs(a))  # nothing kept yet: the defaults are
    keep(k)
    assert_false(k.differs(a))
    change(k, a, 1.0)
    change(k, c, 1.0)
    assert_true(k.differs(a) and k.differs(c) and not k.differs(b))
    revert(k, _one(a))
    assert_equal(k.get(a), 8.0)
    assert_equal(k.get(c), 1.0)
    revert(k, g.knobs)
    assert_equal(k.get(c), 0.0)
    assert_false("C" in k.values)  # kept at its default, so back to no value
    assert_true(undo(k))
    assert_equal(k.get(c), 1.0)
    keep_some(k, _one(c))
    change(k, a, 3.0)
    revert(k, g.knobs)
    assert_equal(k.get(a), 8.0)
    assert_equal(k.get(c), 1.0)


def test_values_and_saved_maps_work_without_panel_state() raises:
    # Upstream inline test in state.rs, with the panel feature on (the crate's test build).
    var a = Knob.new("A", 0.0, 10.0, 5.0)
    var b = Knob.new("B", 0.0, 4.0, 1.0)
    var knobs = List[Knob]()
    knobs.append(a.copy())
    knobs.append(b.copy())
    var vals = List[NamedValue]()
    vals.append(NamedValue("A", 9.0))
    vals.append(NamedValue("B", 1.0))
    var presets = List[Preset]()
    presets.append(Preset("Wide", vals^))
    var g = Group("G", "g", knobs^, presets^, DEFAULT, "")

    var k = Knobs.default()
    assert_equal(len(k.values), 0)
    assert_equal(len(k.saved), 0)
    assert_false(k.can_undo())
    assert_false(k.can_redo())
    assert_false(undo(k))
    assert_false(redo(k))

    k.set(a, 8.0)
    assert_equal(k.values["A"], 8.0)
    k.set(a, 99.0)
    assert_equal(k.values["A"], 10.0)

    var wide = preset(k, g, "Wide")
    assert_true(Bool(wide))
    assert_equal(wide.value()["A"], 9.0)
    assert_equal(wide.value()["B"], 1.0)
    assert_false(Bool(preset(k, g, "Missing")))

    apply(k, g, "Wide")
    assert_equal(k.values["A"], 9.0)
    assert_false("B" in k.values)

    var saved_name = save(k, g)
    assert_equal(saved_name, "Saved 1")
    assert_equal(len(k.saved[g.name]), 1)
    assert_true(Bool(preset(k, g, saved_name)))
    assert_equal(code(k, g), "A = 9\nB = 1")

    delete(k, g, saved_name)
    assert_equal(len(k.saved[g.name]), 0)
    assert_false(Bool(preset(k, g, saved_name)))

    apply(k, g, "Default")
    assert_equal(len(k.values), 0)

    hover(k, "A", -1)
    var groups = List[Group]()
    groups.append(g.copy())
    open_groups(k, groups)
    filter_groups(k, groups, "a")
    assert_false(open_choice(k, groups, "A"))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
