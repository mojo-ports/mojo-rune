# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-knobs/src/tests.rs (the
# value-store, preset, keep/revert, clamp, choice and style tests), with icon, lib and drag
# constant checks from icons.rs, lib.rs and drag.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Upstream tests.rs, 12 tests. 10 ported and passing below (group_step_keybinds and
# keybind_uses_ctrl_alt_cmd_k have their label assertions left out, since Keybind::label_on is
# not ported yet):
#   random_stays_in_range_and_on_steps, presets_reset_and_undo,
#   change_undoes_and_redoes_and_a_new_change_drops_redo,
#   keep_marks_what_differs_and_revert_goes_back_undoably,
#   clamp_handles_inverted_bounds_nan_bounds_and_nan_values,
#   light_and_dark_styles_keep_hover_distinct_from_wells_and_cards,
#   choice_index_and_value_respect_nonzero_min_and_edge_inputs,
#   clamp_and_random_stay_finite_for_infinite_and_full_f32_bounds,
#   group_step_keybinds_use_ctrl_alt_on_mac_and_ctrl_alt_shift_elsewhere (match checks only),
#   keybind_uses_ctrl_alt_cmd_k_on_mac_and_ctrl_alt_shift_k_elsewhere (match checks only).
# menu_key_guards_ime_composition_and_prunes_unmounted_menus is ported below (IME composition in
# the group picker's `Knobs.group_edit`, a rune_edit TextEdit). The shifted choice test lives in
# test_tree.mojo.
# Upstream icons.rs, lib.rs and drag.rs have no tests of their own; the checks below for them
# are local sanity checks.
from std.math import inf, nan, isfinite, floor
from std.utils.numerics import max_finite
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_knobs.drag import (
    Bounds,
    DownEvent,
    MoveEvent,
    PanelDrag,
    PanelDragEvent,
    PanelDragStep,
    UpEvent,
    Vec2,
    OptVec,
    clamp_panel_offset,
    step_panel_drag,
    MARGIN,
)
from rune_knobs.icons import CHECK, UNDO
from rune_knobs.lib import DEFAULT, DEFAULT_LABEL, SIDE_W, SIDE_MIN, SIDE_MAX, Group, Knobs, NamedValue, Preset, same_values
from rune_knobs.knob import Knob
from rune_knobs.presets import apply, reset, active, drifted, save, code
from rune_knobs.state import (
    random, change, undo, redo, keep, keep_some, revert, step, show, open_groups, open_choice,
    set_query, filter, stop_filter, menu_open, groups_open, is_composing, group_ime_preedit,
    group_ime_commit, query_edited,
)
from rune_knobs.style import Style
from rune_core.keys import Key, KeyEvent, KeyPlatform, Mods
from rune_knobs.keys import keybind, prev_group_keybind, next_group_keybind, menu_key, panel_key


def _no_bounds() -> Bounds:
    return Bounds(False, 0.0, 0.0, 0.0, 0.0)


def _knob(name: String, lo: Float32, hi: Float32, default: Float32, step: Float32) -> Knob:
    var k = Knob.new(name, lo, hi, default)
    k.step = step
    return k^


def _a() -> Knob:
    return Knob.new("A", 0.0, 10.0, 5.0)


def _b() -> Knob:
    return _knob("B", -1.0, 1.0, 0.0, 0.5)


def _c() -> Knob:
    return Knob.choice("C", ["x", "y", "z"], 0)


def _group() -> Group:
    var presets = List[Preset]()
    var vals = List[NamedValue]()
    vals.append(NamedValue("A", 9.0))
    presets.append(Preset("Wide", vals^))
    var knobs = List[Knob]()
    knobs.append(_a())
    knobs.append(_b())
    knobs.append(_c())
    return Group("G", "g", knobs^, presets^, DEFAULT_LABEL, "")


def test_icons() raises:
    assert_equal(CHECK.name, "knobs-check")
    assert_equal(UNDO.view, Float32(256.0))


def test_lib_constants() raises:
    assert_equal(DEFAULT_LABEL, "Default")
    assert_true(SIDE_MIN <= SIDE_W and SIDE_W <= SIDE_MAX)


def test_clamp_keeps_panel_inside_margin() raises:
    # Layer 800x600, panel 200x100: default dock x = 800 - 12 - 200 = 588.
    var v = clamp_panel_offset(Vec2(1000.0, 0.0), 800.0, 600.0, 200.0, 100.0)
    assert_equal(v.x, 0.0)
    v = clamp_panel_offset(Vec2(-1000.0, 0.0), 800.0, 600.0, 200.0, 100.0)
    assert_equal(v.x, MARGIN - 588.0)


def test_clamp_centres_when_window_too_small() raises:
    var v = clamp_panel_offset(Vec2(0.0, 0.0), 220.0, 600.0, 200.0, 100.0)
    # Default x = 220 - 12 - 200 = 8; centred x = 10; shift = 2.
    assert_equal(v.x, 2.0)


def test_drag_promotes_past_slop_and_commits() raises:
    var state = PanelDrag.Idle(OptVec(False, Vec2(0.0, 0.0)))
    var nb = _no_bounds()
    var step = step_panel_drag(
        state,
        PanelDragEvent.Down(DownEvent(Vec2(5.0, 5.0), Vec2(0.0, 0.0), nb, False)),
    )
    match step:
        case PanelDragStep.LiveOnly(o):
            assert_true(o.has)
        case _:
            raise Error("expected LiveOnly on press")
    # Sub-slop move keeps it pending.
    step = step_panel_drag(state, PanelDragEvent.Move(MoveEvent(1.0, 1.0, Vec2(0.0, 0.0), nb)))
    match step:
        case PanelDragStep.LiveOnly(o):
            assert_true(not o.has)
        case _:
            raise Error("expected no-op inside slop")
    # Past slop promotes.
    step = step_panel_drag(state, PanelDragEvent.Move(MoveEvent(10.0, 0.0, Vec2(0.0, 0.0), nb)))
    match step:
        case PanelDragStep.Promote(d):
            assert_equal(d.x, 15.0)
        case _:
            raise Error("expected Promote past slop")
    # Release commits the anchor plus the total travel.
    step = step_panel_drag(state, PanelDragEvent.Up(UpEvent(10.0, 0.0, nb, False)))
    match step:
        case PanelDragStep.Commit(c):
            assert_equal(c.x, 15.0)
        case _:
            raise Error("expected Commit on release")


def test_drag_cancel_restores_before() raises:
    var state = PanelDrag.Idle(OptVec(True, Vec2(3.0, 4.0)))
    var nb = _no_bounds()
    _ = step_panel_drag(state, PanelDragEvent.Down(DownEvent(Vec2(0.0, 0.0), Vec2(0.0, 0.0), nb, False)))
    _ = step_panel_drag(state, PanelDragEvent.Move(MoveEvent(20.0, 0.0, Vec2(0.0, 0.0), nb)))
    var step = step_panel_drag(state, PanelDragEvent.Up(UpEvent(20.0, 0.0, nb, True)))
    match step:
        case PanelDragStep.Commit(c):
            assert_equal(c.x, 3.0)
            assert_equal(c.y, 4.0)
        case _:
            raise Error("expected Commit on cancel")


def test_random_stays_in_range_and_on_steps() raises:
    var k = Knobs.default()
    var g = _group()
    for _ in range(200):
        random(k, g)
        for d in g.knobs:
            var v = k.values[d.name]
            assert_true(d.min <= v and v <= d.max)
        var b2 = k.values["B"] * 2.0
        assert_true(b2 == floor(b2))
        var c = k.values["C"]
        assert_true(c == floor(c))
    var before = k.values.copy()
    random(k, g)
    _ = undo(k)
    assert_true(same_values(k.values, before))


def test_presets_reset_and_undo() raises:
    var k = Knobs.default()
    var g = _group()
    var a = _a()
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
    _ = undo(k)
    assert_equal(k.get(a), 9.0)
    k.set(a, 3.0)
    var name = save(k, g)
    apply(k, g, DEFAULT)
    apply(k, g, name)
    assert_equal(k.get(a), 3.0)
    assert_equal(code(k, g), "A = 3\nB = 0\nC = 0 (x)")


def test_change_undoes_and_redoes_and_a_new_change_drops_redo() raises:
    var k = Knobs.default()
    var a = _a()
    var b = _b()
    var c = _c()
    change(k, a, 7.0)
    change(k, a, 7.0)
    change(k, c, 2.0)
    assert_true(undo(k))
    assert_equal(k.get(a), 7.0)
    assert_equal(k.get(c), 0.0)
    assert_true(redo(k))
    assert_equal(k.get(c), 2.0)
    assert_true(undo(k) and undo(k))
    assert_equal(len(k.values), 0)  # a repeat of the same value is no change
    assert_true(not undo(k))
    assert_true(redo(k))
    change(k, b, 0.5)
    assert_true(not k.can_redo())


def test_keep_marks_what_differs_and_revert_goes_back_undoably() raises:
    var k = Knobs.default()
    var g = _group()
    var a = _a()
    var b = _b()
    var c = _c()
    k.set(a, 8.0)
    assert_true(k.differs(a))  # nothing kept yet: the defaults are
    keep(k)
    assert_true(not k.differs(a))
    change(k, a, 1.0)
    change(k, c, 1.0)
    assert_true(k.differs(a) and k.differs(c) and not k.differs(b))
    var only_a = List[Knob]()
    only_a.append(a.copy())
    revert(k, only_a)
    assert_equal(k.get(a), 8.0)
    assert_equal(k.get(c), 1.0)
    revert(k, g.knobs)
    assert_equal(k.get(c), 0.0)
    assert_true(not ("C" in k.values))  # kept at its default, so back to no value
    assert_true(undo(k))
    assert_equal(k.get(c), 1.0)
    var only_c = List[Knob]()
    only_c.append(c.copy())
    keep_some(k, only_c)
    change(k, a, 3.0)
    revert(k, g.knobs)
    assert_equal(k.get(a), 8.0)
    assert_equal(k.get(c), 1.0)


def test_clamp_handles_inverted_bounds_nan_bounds_and_nan_values() raises:
    var k = Knobs.default()
    var a = _a()
    var b = _b()
    k.set(a, -5.0)
    assert_equal(k.get(a), 0.0)
    k.set(a, 42.0)
    assert_equal(k.get(a), 10.0)
    k.set(b, 0.3)
    assert_equal(k.get(b), 0.5)

    var inv = Knob.new("Inv", 10.0, 2.0, 5.0)
    var inv_step = _knob("InvStep", 10.0, 2.0, 5.0, 1.0)
    var inv_knobs = List[Knob]()
    inv_knobs.append(inv.copy())
    inv_knobs.append(inv_step.copy())
    var inv_group = Group.new("InvG", "g", inv_knobs^)
    assert_equal(k.get(inv), 10.0)
    assert_equal(k.get(inv_step), 10.0)
    k.set(inv, 4.0)
    k.set(inv_step, 4.0)
    assert_equal(k.get(inv), 10.0)
    assert_equal(k.get(inv_step), 10.0)
    step(k, inv, True, False)
    random(k, inv_group)
    assert_equal(k.get(inv), 10.0)
    assert_equal(k.get(inv_step), 10.0)

    var nan_v = nan[DType.float32]()
    k.set(a, nan_v)
    assert_equal(k.get(a), 0.0)
    k.set(b, nan_v)
    assert_equal(k.get(b), -1.0)
    var nan_default = Knob.new("NanDefault", 2.0, 8.0, nan_v)
    assert_equal(k.get(nan_default), 2.0)

    var nan_max = _knob("NanMax", 3.0, nan_v, 5.0, 0.5)
    var nan_min = _knob("NanMin", nan_v, 7.0, 5.0, 0.5)
    var both_nan = Knob.new("BothNan", nan_v, nan_v, 4.0)
    var all_nan = Knob.new("AllNan", nan_v, nan_v, nan_v)
    assert_equal(k.get(nan_max), 3.0)
    assert_equal(k.get(nan_min), 7.0)
    assert_equal(k.get(both_nan), 4.0)
    assert_equal(k.get(all_nan), 0.0)
    var edge = List[Knob]()
    edge.append(nan_max.copy())
    edge.append(nan_min.copy())
    edge.append(both_nan.copy())
    edge.append(all_nan.copy())
    for knob in edge:
        k.set(knob, 5.0)
        k.set(knob, nan_v)
        assert_true(isfinite(k.get(knob)))

    var inf_step = _knob("InfStep", 0.0, 10.0, 5.0, inf[DType.float32]())
    var nan_step = _knob("NanStep", 0.0, 10.0, 5.0, nan_v)
    var inf_bounds = _knob("InfBounds", -inf[DType.float32](), inf[DType.float32](), 5.0, 1.0)
    k.set(inf_step, 6.0)
    k.set(nan_step, 6.0)
    k.set(inf_bounds, 6.0)
    assert_equal(k.get(inf_step), 6.0)
    assert_equal(k.get(nan_step), 6.0)
    assert_equal(k.get(inf_bounds), 6.0)


def test_light_and_dark_styles_keep_hover_distinct_from_wells_and_cards() raises:
    var styles = List[Style]()
    styles.append(Style.dark())
    styles.append(Style.light())
    for st in styles:
        assert_true(not (st.fill_hover == st.inset))
        assert_true(not (st.fill_hover == st.fill))
        assert_true(not (st.fill_selected == st.fill_hover))


def test_choice_index_and_value_respect_nonzero_min_and_edge_inputs() raises:
    var neg = Knob.choice("Neg", ["low", "mid", "high"], 0)
    neg.min = -2.0
    neg.max = 0.0
    neg.default = -1.0
    var pos = Knob.choice("Pos", ["alpha", "beta", "gamma"], 0)
    pos.min = 5.0
    pos.max = 7.0
    pos.default = 6.0
    var empty = Knob.choice("Empty", List[String](), 0)
    var inf_min = Knob.choice("InfMin", ["a", "b"], 0)
    inf_min.min = -inf[DType.float32]()
    inf_min.max = 2.0
    inf_min.default = 1.0
    var nan_min = Knob.choice("NanMin", ["a", "b"], 0)
    nan_min.min = nan[DType.float32]()
    nan_min.max = 2.0
    nan_min.default = 1.0

    var neg_vals = List[Float32]()
    neg_vals.append(-2.0)
    neg_vals.append(-1.0)
    neg_vals.append(0.0)
    for i in range(3):
        assert_equal(neg.choice_value(i), neg_vals[i])
        assert_equal(neg.choice_index(neg_vals[i]), i)
    assert_equal(neg.choice_index(-10.0), 0)
    assert_equal(neg.choice_index(-1.6), 0)
    assert_equal(neg.choice_index(-1.4), 1)
    assert_equal(neg.choice_index(10.0), 2)
    assert_equal(neg.choice_value(9), 0.0)

    var pos_vals = List[Float32]()
    pos_vals.append(5.0)
    pos_vals.append(6.0)
    pos_vals.append(7.0)
    for i in range(3):
        assert_equal(pos.choice_value(i), pos_vals[i])
        assert_equal(pos.choice_index(pos_vals[i]), i)
    assert_equal(pos.choice_index(0.0), 0)
    assert_equal(pos.choice_index(5.4), 0)
    assert_equal(pos.choice_index(5.6), 1)
    assert_equal(pos.choice_index(99.0), 2)
    assert_equal(pos.choice_value(9), 7.0)

    assert_equal(empty.choice_index(0.0), 0)
    assert_equal(empty.choice_index(-3.0), 0)
    assert_equal(empty.choice_value(0), 0.0)
    assert_equal(empty.choice_value(3), 0.0)

    var bad = List[Float32]()
    bad.append(nan[DType.float32]())
    bad.append(inf[DType.float32]())
    bad.append(-inf[DType.float32]())
    for v in bad:
        assert_equal(pos.choice_index(v), 0)
    assert_equal(inf_min.choice_index(1.0), 0)
    assert_equal(nan_min.choice_index(1.0), 0)
    assert_true(isfinite(inf_min.choice_value(1)))
    assert_true(isfinite(nan_min.choice_value(1)))


def test_clamp_and_random_stay_finite_for_infinite_and_full_f32_bounds() raises:
    var pinf = inf[DType.float32]()
    var ninf = -inf[DType.float32]()
    var nn = nan[DType.float32]()
    var mx = max_finite[DType.float32]()
    var inf_both = _knob("InfBoth", ninf, pinf, 5.0, 1.0)
    var inf_lo = _knob("InfLo", ninf, 10.0, 2.0, 0.0)
    var inf_hi = _knob("InfHi", 0.0, pinf, 2.0, 0.5)
    var inf_inv = _knob("InfInv", pinf, ninf, 5.0, 0.0)
    var inf_pos_eq = _knob("InfPosEq", pinf, pinf, 3.0, 0.0)
    var inf_neg_eq = _knob("InfNegEq", ninf, ninf, nn, 0.0)
    var inf_inv_fin = _knob("InfInvFin", pinf, 2.0, 5.0, 0.0)
    var inf_default = _knob("InfDef", nn, nn, pinf, 0.0)
    var full = _knob("Full", -mx, mx, 0.0, 0.0)
    var full_step = _knob("FullStep", -mx, mx, 0.0, 1.0)
    var full_half = _knob("FullHalf", -mx, mx, 0.0, 0.5)

    var ext_knobs = List[Knob]()
    ext_knobs.append(inf_both.copy())
    ext_knobs.append(inf_lo.copy())
    ext_knobs.append(inf_hi.copy())
    ext_knobs.append(inf_inv.copy())
    ext_knobs.append(inf_pos_eq.copy())
    ext_knobs.append(inf_neg_eq.copy())
    ext_knobs.append(inf_inv_fin.copy())
    ext_knobs.append(inf_default.copy())
    ext_knobs.append(full.copy())
    ext_knobs.append(full_step.copy())
    var ext_group = Group.new("Ext", "e", ext_knobs.copy())
    var zero_inf_knobs = List[Knob]()
    zero_inf_knobs.append(inf_both.copy())
    var zero_inf = Group.new("ZeroInf", "z1", zero_inf_knobs^)
    var zero_full_knobs = List[Knob]()
    zero_full_knobs.append(full.copy())
    var zero_full = Group.new("ZeroFull", "z2", zero_full_knobs^)

    var inputs = List[Float32]()
    inputs.append(nn)
    inputs.append(ninf)
    inputs.append(pinf)
    inputs.append(-mx)
    inputs.append(0.0)
    inputs.append(6.0)
    inputs.append(mx)
    for d in ext_knobs:
        var b = d.bounds()
        var lo = b[0]
        var hi = b[1]
        assert_true(isfinite(lo) and isfinite(hi) and lo <= hi)
        for input in inputs:
            var out = d.clamp(input)
            assert_true(isfinite(out) and lo <= out and out <= hi)

    assert_equal(inf_both.clamp(6.0), 6.0)
    assert_equal(inf_both.clamp(ninf), -mx)
    assert_equal(inf_both.clamp(pinf), mx)
    assert_equal(inf_hi.clamp(2.3), 2.5)
    assert_equal(inf_hi.clamp(pinf), mx)
    assert_equal(inf_lo.clamp(20.0), 10.0)
    assert_equal(inf_inv.clamp(1.0), 5.0)
    assert_equal(inf_pos_eq.clamp(1.0), 3.0)
    assert_equal(inf_neg_eq.clamp(1.0), 0.0)
    assert_equal(inf_inv_fin.clamp(1.0), 2.0)
    assert_equal(inf_default.clamp(1.0), 0.0)
    assert_equal(full_half.clamp(6.0), 6.0)
    assert_equal(full_step.clamp(6.0), 6.0)
    assert_equal(full_half.clamp(ninf), -mx)
    assert_equal(full_half.clamp(pinf), mx)

    var k = Knobs.default()
    # Seed 1 yields `(seed >> 40) == 0` on the first xorshift64 step, exercising `f == 0.0`.
    k.seed = 1
    random(k, zero_inf)
    assert_equal(k.get(inf_both), -mx)
    k.seed = 1
    random(k, zero_full)
    assert_equal(k.get(full), -mx)

    k.seed = UInt64(0x9E3779B97F4A7C15)
    var saw_interior = False
    for _ in range(64):
        random(k, ext_group)
        for d in ext_knobs:
            var v = k.get(d)
            var b = d.bounds()
            assert_true(isfinite(v) and b[0] <= v and v <= b[1])
        if abs(k.get(full)) < mx * 0.9:
            saw_interior = True
    assert_true(saw_interior)


def _mods(shift: Bool, cmd: Bool, alt: Bool, ctrl: Bool) -> Mods:
    return Mods(shift, cmd, alt, ctrl, False)


def _non_mac_group_step(platform: KeyPlatform) raises:
    var prev = prev_group_keybind()
    var next = next_group_keybind()
    var mac_prev = KeyEvent(Key.Text("["), _mods(False, False, True, True))
    var altgr_prev = KeyEvent(Key.Text("["), _mods(False, True, True, True))
    var win_prev = KeyEvent(Key.Text("{"), _mods(True, False, True, True))
    var win_next = KeyEvent(Key.Text("}"), _mods(True, False, True, True))
    assert_true(not prev.matches_on(mac_prev, platform))
    assert_true(not prev.matches_on(altgr_prev, platform))
    assert_true(prev.matches_on(win_prev, platform))
    assert_true(next.matches_on(win_next, platform))


def test_group_step_keybinds_match_ctrl_alt_on_mac_and_ctrl_alt_shift_elsewhere() raises:
    # Ported from tests.rs group_step_keybinds_use_ctrl_alt_on_mac_and_ctrl_alt_shift_elsewhere
    # (the label assertions need Keybind::label_on, which is not ported yet).
    var prev = prev_group_keybind()
    var next = next_group_keybind()
    var mac_prev = KeyEvent(Key.Text("["), _mods(False, False, True, True))
    var mac_next = KeyEvent(Key.Text("]"), _mods(False, False, True, True))
    var win_prev = KeyEvent(Key.Text("{"), _mods(True, False, True, True))
    assert_true(prev.matches_on(mac_prev, KeyPlatform.Mac))
    assert_true(next.matches_on(mac_next, KeyPlatform.Mac))
    assert_true(not prev.matches_on(win_prev, KeyPlatform.Mac))
    _non_mac_group_step(KeyPlatform.Windows)
    _non_mac_group_step(KeyPlatform.Linux)


def test_keybind_chords_match_ctrl_alt_cmd_k_on_mac_and_ctrl_alt_shift_k_elsewhere() raises:
    # Ported from tests.rs keybind_uses_ctrl_alt_cmd_k_on_mac_and_ctrl_alt_shift_k_elsewhere
    # (the label assertions need Keybind::label_on, and the toggle and Esc steps need the
    # Knobs menu state, step 150.2; those are left out).
    var kb = keybind()
    var mac_chord = KeyEvent(Key.Text("k"), _mods(False, True, True, True))
    var old_cmd_shift_k = KeyEvent(Key.Text("k"), _mods(True, True, False, False))
    var win_chord = KeyEvent(Key.Text("k"), _mods(True, False, True, True))
    var altgr_k = KeyEvent(Key.Text("k"), _mods(False, False, True, True))
    assert_true(kb.matches_on(mac_chord, KeyPlatform.Mac))
    assert_true(not kb.matches_on(old_cmd_shift_k, KeyPlatform.Mac))
    assert_true(not kb.matches_on(altgr_k, KeyPlatform.Mac))
    assert_true(kb.matches_on(win_chord, KeyPlatform.Windows))
    assert_true(kb.matches_on(win_chord, KeyPlatform.Linux))
    assert_true(not kb.matches_on(altgr_k, KeyPlatform.Windows))
    assert_true(not kb.matches_on(altgr_k, KeyPlatform.Linux))


def test_menu_key_guards_ime_composition_and_prunes_unmounted_menus() raises:
    var d2 = _knob("Pad", 0.0, 20.0, 4.0, 1.0)
    var g2_knobs = List[Knob]()
    g2_knobs.append(d2.copy())
    var gs = List[Group]()
    gs.append(_group())
    gs.append(Group.new("Second", "g2", g2_knobs^))
    var k = Knobs.default()
    show(k)
    open_groups(k, gs)
    assert_true(groups_open(k))

    # Active IME composition owns Up, Down, Enter and Escape.
    group_ime_preedit(k, "se", Optional[Tuple[Int, Int]]((0, 2)))
    assert_true(is_composing(k))
    var keys = List[Key]()
    keys.append(Key.Down())
    keys.append(Key.Up())
    keys.append(Key.Enter())
    keys.append(Key.Escape())
    for i in range(len(keys)):
        assert_false(menu_key(k, gs, KeyEvent.from_key(keys[i].copy())).handled)
    assert_true(groups_open(k))
    assert_equal(k.group, "")

    # Once composition commits, menu navigation and Enter work again.
    group_ime_commit(k, "second")
    assert_false(is_composing(k))
    query_edited(k, gs)
    assert_true(menu_key(k, gs, KeyEvent.from_key(Key.Enter())).handled)
    assert_false(menu_open(k))
    assert_equal(k.group, "Second")

    # Filtering and query updates close any open menu.
    assert_true(open_choice(k, gs, "C"))
    assert_true(k.menu.choice_open("G", "C"))
    set_query(k, "pad")
    assert_false(menu_open(k))

    assert_true(open_choice(k, gs, "C"))
    filter(k, "pad")
    assert_false(menu_open(k))
    stop_filter(k)
    set_query(k, "")

    # If the active group no longer matches the open dropdown, keys are not trapped in a stale menu.
    assert_true(open_choice(k, gs, "C"))
    k.group = "Second"
    assert_true(panel_key(k, gs, KeyEvent.from_key(Key.Right())))
    assert_false(menu_open(k))
    assert_equal(k.get(d2), 5.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
