# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el.rs, crates/rune-el/src/el/layout.rs, examples/hello/src/main.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Builder tests: the `hello` view chains, press handlers, setters, intrinsic width. Golden equality with Rust is in
`el_golden.mojo` (152 chains diffed against `scratchpad/el`)."""
from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_core.color import Color
from rune_core.tok import TextStyle, theme, accent, type_TITLE, type_BODY
from rune_layout.geom import Opt
from rune_layout.length import Len, GridTrack
from rune_layout.types import FlexDirection, FlexWrap, Position, Display, AlignItemsKeyword, AlignContentKeyword
from rune_motion.spring import Spring
from rune_motion.tokens import SNAPPY
from rune_el.el_el import ElShadow, ElAlign, ElChecked, El, col, row, el, text, spacer, rule, intrinsic_width_with
from rune_el.el_place import ElGridTrack, ElJustifySelf


struct State:
    var on: Bool
    var presses: Int

    def __init__(out self):
        self.on = False
        self.presses = 0


def toggle(mut s: State):
    s.on = not s.on


def bump(mut s: State):
    s.presses += 1


def hello_view(on: Bool) -> El[State]:
    var t = theme(True)
    var label = text[State]("Lights on" if on else "Lights off").font(type_TITLE()).color(t.text)
    var knob = (
        el[State]().key("knob").size(18.0, 18.0).radius(9.0).fill(t.knob).absolute(Float32(18.0) if on else Float32(2.0), 2.0)
    )
    var sw = (
        el[State]()
        .key("switch")
        .role("switch")
        .size(38.0, 22.0)
        .radius(11.0)
        .fill(accent(0, True) if on else t.control_off)
        .on_press(toggle)
        .child(knob^)
    )
    return col[State]().w_full().h_full().center().gap(16.0).fill(t.bg).child(label^).child(sw^)


def test_base_styles() raises:
    var e = el[State]()
    assert_true(e.nodes[0].style.position() == Position.Relative)
    assert_equal(e.nodes[0].style.flex_shrink(), 0.0)
    assert_true(e.nodes[0].style.flex_direction() == FlexDirection.Row)
    assert_true(col[State]().nodes[0].style.flex_direction() == FlexDirection.Column)
    assert_true(row[State]().nodes[0].style.flex_direction() == FlexDirection.Row)
    assert_equal(e.role_name(), "group")
    assert_false(Bool(e.key_ref()))
    assert_false(e.nodes[0].has_press())


def test_text_builder() raises:
    var t = theme(True)
    var e = text[State]("hi")
    assert_equal(e.role_name(), "text")
    assert_true(e.nodes[0].has_text)
    assert_equal(e.nodes[0].t_style.size, 13.0)
    assert_equal(e.nodes[0].t_color, Color.WHITE())
    assert_false(e.nodes[0].t_inked)
    e.set_font(type_TITLE())
    e.set_color(t.text)
    assert_equal(e.nodes[0].t_style.weight, 600.0)
    assert_equal(e.nodes[0].t_color, t.text)
    assert_true(e.nodes[0].t_inked)
    var plain = el[State]().font(type_TITLE()).color(t.text)
    assert_false(plain.nodes[0].has_text)
    assert_false(plain.nodes[0].t_inked)


def test_hello_view_structure() raises:
    var v = hello_view(False)
    assert_equal(v.len(), 4)
    assert_equal(v.child_count(), 2)
    assert_true(v.nodes[0].style.size().width.is_percent())
    assert_equal(v.nodes[0].style.gap().width.value, 16.0)
    var label = v.child_index(0, 0)
    var sw = v.child_index(0, 1)
    assert_equal(v.nodes[label].t_content, "Lights off")
    assert_equal(v.nodes[sw].key.value(), "switch")
    assert_equal(v.nodes[sw].role, "switch")
    assert_true(v.nodes[sw].has_press())
    assert_equal(v.child_count(sw), 1)
    var knob = v.child_index(sw, 0)
    assert_equal(v.nodes[knob].key.value(), "knob")
    assert_true(v.nodes[knob].style.position() == Position.Absolute)
    assert_equal(v.nodes[knob].style.inset().left.value, 2.0)
    assert_equal(v.nodes[knob].radius, 9.0)
    var on = hello_view(True)
    assert_equal(on.nodes[on.child_index(on.child_index(0, 1), 0)].style.inset().left.value, 18.0)


def test_press_handlers_dispatch_and_promote_role() raises:
    var a = el[State]().on_press(toggle)
    var b = el[State]().role("switch").on_press(bump)
    var c = el[State]().role("group").on_press(bump)
    assert_equal(a.role_name(), "button")
    assert_equal(b.role_name(), "switch")
    assert_equal(c.role_name(), "button")
    assert_false(c.nodes[0].explicit_group)
    var s = State()
    a.nodes[0].press.value().dispatch(s)
    assert_true(s.on)
    b.nodes[0].press.value().dispatch(s)
    c.nodes[0].press.value().dispatch(s)
    assert_equal(s.presses, 2)
    var parent = row[State]().child(a^).child(b^)
    parent.nodes[Int(parent.nodes[0].children[0])].press.value().dispatch(s)
    assert_false(s.on)
    parent.nodes[Int(parent.nodes[0].children[1])].press.value().dispatch(s)
    assert_equal(s.presses, 3)


def test_child_arena_nesting() raises:
    var inner = row[State]().child(el[State]().w(1.0)).child(el[State]().w(2.0))
    var tree = col[State]().child(inner^).child(el[State]().w(3.0))
    assert_equal(tree.len(), 5)
    assert_equal(tree.child_index(0, 0), 1)
    assert_equal(tree.child_index(0, 1), 4)
    assert_equal(tree.child_index(1, 0), 2)
    assert_equal(tree.child_index(1, 1), 3)
    assert_equal(tree.nodes[3].style.size().width.value, 2.0)
    assert_equal(tree.nodes[4].style.size().width.value, 3.0)


def test_size_setters() raises:
    var e = el[State]().w(100.0).h(33.5)
    assert_equal(e.nodes[0].style.size().width.value, 100.0)
    assert_equal(e.nodes[0].style.size().height.value, 33.5)
    var f = el[State]().w_frac(0.4).h_fit()
    assert_true(f.nodes[0].style.size().width.is_percent())
    assert_true(f.nodes[0].style.size().height.is_fit_content())
    var m = el[State]().aspect_ratio(2.0)
    assert_equal(m.nodes[0].style.aspect_ratio().v, 2.0)
    m.set_aspect_ratio(-1.0)
    assert_false(m.nodes[0].style.aspect_ratio().is_some())
    assert_true(el[State]().hidden(True).nodes[0].style.is_hidden())


def test_spacing_and_alignment() raises:
    var e = row[State]().gap(16.0).px(12.0).py(5.0).center()
    assert_equal(e.nodes[0].style.gap().width.value, 16.0)
    assert_equal(e.nodes[0].style.gap().height.value, 16.0)
    assert_equal(e.nodes[0].style.padding().left.value, 12.0)
    assert_equal(e.nodes[0].style.padding().top.value, 5.0)
    assert_true(e.nodes[0].style.align_items().keyword == AlignItemsKeyword.Center)
    assert_true(e.nodes[0].style.justify_content().keyword == AlignContentKeyword.Center)
    var g = row[State]().gaps(3.0, 9.0)
    assert_equal(g.nodes[0].style.gap().width.value, 9.0)
    assert_equal(g.nodes[0].style.gap().height.value, 3.0)
    var s = el[State]().self_center()
    assert_true(s.nodes[0].style.align_self().s)
    s.set_self_auto()
    assert_false(s.nodes[0].style.align_self().s)
    assert_true(row[State]().flex_wrap().nodes[0].style.flex_wrap() == FlexWrap.Wrap)


def test_flex_basis_and_shrink_sanitize() raises:
    var e = el[State]().flex_basis(-4.0)
    assert_equal(e.nodes[0].style.flex_basis().value, 0.0)
    var f = el[State]().shrink()
    assert_equal(f.nodes[0].style.flex_shrink(), 1.0)
    assert_true(f.nodes[0].style.min_size().width.is_length())
    var g = el[State]().min_w(5.0).shrink_by(2.0)
    assert_equal(g.nodes[0].style.min_size().width.value, 5.0)


def test_absolute_and_pin() raises:
    var a = el[State]().absolute(2.0, 3.0)
    assert_true(a.nodes[0].style.position() == Position.Absolute)
    assert_equal(a.nodes[0].style.inset().top.value, 3.0)
    assert_true(a.nodes[0].style.inset().right.is_auto())
    var p = el[State]().pin(Opt.of(1.0), Opt.none(), Opt.of(4.0), Opt.none())
    assert_equal(p.nodes[0].style.inset().right.value, 4.0)
    assert_true(p.nodes[0].style.inset().top.is_auto())
    var f = el[State]().top_frac(0.25)
    assert_true(f.nodes[0].style.inset().top.is_percent())
    assert_true(f.nodes[0].style.position() == Position.Absolute)


def test_paint_setters() raises:
    var c = Color.srgb(0x336699)
    var e = el[State]().fill(c).radius(9.0).opacity(0.5)
    assert_equal(e.nodes[0].fill, c)
    assert_equal(e.nodes[0].radii()[2], 9.0)
    assert_equal(e.nodes[0].opacity, 0.5)
    var k = el[State]().corners(SIMD[DType.float32, 4](1.0, 2.0, 3.0, 4.0))
    assert_true(k.nodes[0].radius != k.nodes[0].radius)
    assert_equal(k.nodes[0].radii()[3], 4.0)
    k.set_radius(2.0)
    assert_equal(k.nodes[0].radii()[1], 2.0)


def test_border_and_sides() raises:
    var c = Color.srgb(0x336699)
    var b = el[State]().border(1.5, c)
    assert_equal(b.nodes[0].border_width, 1.5)
    var s = el[State]().border_sides(SIMD[DType.float32, 4](0.0, 0.0, 0.5, -1.0), c)
    assert_true(s.nodes[0].has_border_sides)
    assert_equal(s.nodes[0].border_width, 0.5)
    assert_equal(s.nodes[0].border_sides[3], 0.0)
    var u = el[State]().border_sides(SIMD[DType.float32, 4](2.0), c)
    assert_false(u.nodes[0].has_border_sides)
    var r = s^.border(1.0, c)
    assert_false(r.nodes[0].has_border_sides)
    var rl = rule[State](0.5, c)
    assert_true(rl.nodes[0].border_layout)
    assert_equal(rl.nodes[0].border_width, 0.5)


def test_key_and_role() raises:
    var e = el[State]().key("a").key("b").role("zzz")
    assert_equal(e.key_ref().value(), "b")
    assert_equal(e.role_name(), "zzz")
    var g = el[State]().role("group")
    assert_true(g.nodes[0].explicit_group)
    g.set_role("tab")
    assert_false(g.nodes[0].explicit_group)


def test_grid_setters() raises:
    var e = el[State]().equal_columns(3).equal_rows(2)
    assert_true(e.nodes[0].style.display() == Display.Grid)
    assert_true(e.nodes[0].style.grid.has_cols)
    assert_true(e.nodes[0].style.grid.has_rows)
    var tracks = List[ElGridTrack]()
    tracks.append(ElGridTrack.fixed(40.0))
    tracks.append(ElGridTrack.fr(1.0))
    tracks.append(ElGridTrack.minmax(ElGridTrack.fixed(10.0), ElGridTrack.fr(2.0)))
    var g = el[State]().grid_columns(tracks)
    assert_true(g.nodes[0].style.display() == Display.Grid)
    assert_equal(g.nodes[0].style.grid.cols.explicit_len(), 3)
    var t = ElGridTrack.fixed(40.0).to_taffy()
    assert_true(t.min_raw().is_length())
    var m = ElGridTrack.minmax(ElGridTrack.fixed(10.0), ElGridTrack.fr(2.0))
    assert_equal(m.min, 10.0)
    assert_equal(m.share, 2.0)
    assert_equal(el[State]().justify_self(ElJustifySelf.End).justify_self(ElJustifySelf.Auto).nodes[0].style.has_justify_self, False)


def measure(s: String, st: TextStyle) -> Float32:
    return Float32(len(s.as_bytes())) * st.size * 0.5


def test_intrinsic_width() raises:
    assert_equal(intrinsic_width_with(text[State]("hello"), measure), 32.5)
    var r = row[State]().gap(4.0).child(text[State]("ab")).child(el[State]().w(10.0)).child(
        text[State]("c").font(type_TITLE())
    )
    assert_equal(intrinsic_width_with(r, measure), 13.0 + 4.0 + 10.0 + 4.0 + 6.5)
    var hidden = row[State]().child(el[State]().w(9.0).hidden(True)).child(el[State]().w(4.0))
    assert_equal(intrinsic_width_with(hidden, measure), 4.0)
    var clamped = row[State]().max_w(5.0).child(text[State]("hello world"))
    assert_equal(intrinsic_width_with(clamped, measure), 5.0)


def test_hello_a11y_focus_motion() raises:
    # The exact hello switch: "Lights, switch, on", focusable, SNAPPY spring.
    var sw = (
        el[State]().key("switch").role("switch").label("Lights").checked(True).focusable(True).size(38.0, 22.0)
        .motion(SNAPPY()).on_press(toggle)
    )
    ref n = sw.nodes[0]
    assert_equal(n.label.value(), "Lights")
    assert_true(n.checked.value() == ElChecked.True_)
    assert_true(n.focus_enabled)
    assert_false(n.focus_opt_out)
    assert_true(n.motion.value() == SNAPPY())
    assert_false(n.instant_motion)
    assert_equal(n.role, "switch")
    assert_true(n.has_press())


def test_checked_focusable_motion_rules() raises:
    assert_true(el[State]().checked_mixed().checked(False).nodes[0].checked.value() == ElChecked.False_)
    assert_true(el[State]().checked(True).checked_mixed().nodes[0].checked.value() == ElChecked.Mixed)
    var off = el[State]().focusable(True).focusable(False)
    assert_false(off.nodes[0].focus_enabled)
    assert_true(off.nodes[0].focus_opt_out)
    assert_true(el[State]().motion(Spring.NONE()).nodes[0].instant_motion)
    assert_false(el[State]().motion(Spring.NONE()).motion(Spring.smooth()).nodes[0].instant_motion)
    assert_false(el[State]().token_motion(Spring.NONE()).nodes[0].instant_motion)
    assert_equal(el[State]().label("a").label("b").label_ref().value(), "b")


def test_interaction_paint() raises:
    var c = Color.srgb(0x336699)
    var e = el[State]().hover(c).press(Color.WHITE()).hover_fill(c).press_border(c).press_color(c)
    assert_true(e.nodes[0].hover == c)
    assert_true(e.nodes[0].press_color_overlay == Color.WHITE())
    assert_true(Bool(e.nodes[0].hover_fill) and Bool(e.nodes[0].press_border) and Bool(e.nodes[0].press_color))
    assert_false(Bool(e.nodes[0].press_fill))
    assert_equal(el[State]().hover_radius(-3.0).nodes[0].hover_radius.value(), 0.0)
    assert_equal(el[State]().hover_brightness(-2.0).nodes[0].hover_brightness.value(), 0.0)
    assert_false(Bool(el[State]().hover_brightness(1.1).hover_brightness(Float32(0.0) / Float32(0.0)).nodes[0].hover_brightness))
    assert_equal(el[State]().press_brightness(0.92).nodes[0].press_brightness.value(), 0.92)


def test_shadows() raises:
    var c = Color.srgb(0x336699)
    var e = el[State]().shadow(2.0, 8.0, c).box_shadow(ElShadow(1.0, 2.0, 3.0, -4.0, c, True)).shadow_outside()
    assert_equal(len(e.nodes[0].shadows), 2)
    assert_equal(e.nodes[0].shadows[0].x, 0.0)
    assert_equal(e.nodes[0].shadows[0].y, 2.0)
    assert_equal(e.nodes[0].shadows[0].blur, 8.0)
    assert_false(e.nodes[0].shadows[0].inset)
    assert_equal(e.nodes[0].shadows[1].spread, -4.0)
    assert_true(e.nodes[0].shadows[1].inset)
    assert_true(e.nodes[0].shadow_outside)


def test_text_wrap_align() raises:
    var t = text[State]("x").wrap().align(ElAlign.Center)
    assert_true(t.nodes[0].t_wrap)
    assert_true(t.nodes[0].t_align == ElAlign.Center)
    assert_false(t.nodes[0].t_wrap and t.copy().nowrap().nodes[0].t_wrap)
    # ignored on non-text elements
    var b = el[State]().wrap().align(ElAlign.End)
    assert_false(b.nodes[0].t_wrap)
    assert_true(b.nodes[0].t_align == ElAlign.Start)


def test_hello_view_complete() raises:
    var v = col[State]().child(el[State]().label("x"))
    assert_equal(v.len(), 2)
    assert_equal(v.nodes[1].label.value(), "x")
    var on = el[State]().checked(True).focusable(True).motion(SNAPPY()).child(el[State]().key("knob"))
    assert_equal(on.len(), 2)
    assert_true(on.nodes[0].motion.value() == SNAPPY())
    assert_false(Bool(on.nodes[1].motion))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
