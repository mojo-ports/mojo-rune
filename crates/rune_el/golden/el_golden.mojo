# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el.rs, crates/rune-el/src/el/layout.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: prints 152 builder chains in the text format of the Rust reference (`scratchpad/el`), floats as hex bits.

Run: `pixi run mojo run --Werror --fp-mode contract=off -I core -I layout -I motion -I libm -I el el/el_golden.mojo`.
"""
from std.math import nan, inf
from std.memory import bitcast

from rune_core.color import Color
from rune_core.tok import TextStyle, theme, accent, type_BODY, type_TITLE
from rune_layout.geom import Opt
from rune_layout.length import Len, LenRect
from rune_layout.types import (
    AlignItems,
    AlignItemsKeyword,
    AlignmentSafety,
    AlignContent,
    AlignContentKeyword,
    Display,
    Position,
    FlexDirection,
    FlexWrap,
    GridAutoFlow,
    Overflow,
)
from rune_motion.spring import Spring
from rune_motion.tokens import SNAPPY
from rune_el.el_el import ElShadow, ElAlign, ElChecked, El, col, row, el, text, spacer, hairline, rule, row_reverse, col_reverse, intrinsic_width_with
from rune_el.el_place import ElAlignContent, ElJustifyItems, ElJustifySelf, ElGridAutoFlow


struct State:
    var on: Bool

    def __init__(out self):
        self.on = False


def press(mut s: State):
    s.on = not s.on


def hex8(v: UInt32) -> String:
    var digits = String("0123456789abcdef")
    var out = String("")
    var shift = 28
    while shift >= 0:
        var d = Int((v >> UInt32(shift)) & 0xF)
        out += String(digits[byte=d])
        shift -= 4
    return out


def fb(v: Float32) -> String:
    return hex8(bitcast[DType.uint32](v))


def cl(c: Color) -> String:
    return fb(c.r) + "," + fb(c.g) + "," + fb(c.b) + "," + fb(c.a)


def ln(l: Len) -> String:
    return String(Int(l.tag)) + ":" + fb(l.value)


def r4(r: LenRect) -> String:
    return ln(r.left) + " " + ln(r.right) + " " + ln(r.top) + " " + ln(r.bottom)


def display_name(d: Display) -> String:
    match d:
        case Display.Flex:
            return "Flex"
        case Display.Block:
            return "Block"
        case Display.Grid:
            return "Grid"
        case Display.FlowRoot:
            return "FlowRoot"
        case Display.None_:
            return "None_"


def position_name(p: Position) -> String:
    match p:
        case Position.Static:
            return "Static"
        case Position.Relative:
            return "Relative"
        case Position.Absolute:
            return "Absolute"
        case Position.Fixed:
            return "Fixed"
        case Position.Sticky:
            return "Sticky"


def dir_name(d: FlexDirection) -> String:
    match d:
        case FlexDirection.Row:
            return "Row"
        case FlexDirection.Column:
            return "Column"
        case FlexDirection.RowReverse:
            return "RowReverse"
        case FlexDirection.ColumnReverse:
            return "ColumnReverse"


def wrap_name(w: FlexWrap) -> String:
    match w:
        case FlexWrap.NoWrap:
            return "NoWrap"
        case FlexWrap.Wrap:
            return "Wrap"
        case FlexWrap.WrapReverse:
            return "WrapReverse"


def overflow_name(o: Overflow) -> String:
    match o:
        case Overflow.Visible:
            return "Visible"
        case Overflow.Clip:
            return "Clip"
        case Overflow.Hidden:
            return "Hidden"
        case Overflow.Scroll:
            return "Scroll"


def gaf_name(g: GridAutoFlow) -> String:
    match g:
        case GridAutoFlow.Row:
            return "Row"
        case GridAutoFlow.Column:
            return "Column"
        case GridAutoFlow.RowDense:
            return "RowDense"
        case GridAutoFlow.ColumnDense:
            return "ColumnDense"


def safety_name(s: AlignmentSafety) -> String:
    match s:
        case AlignmentSafety.Default:
            return "Default"
        case AlignmentSafety.Unsafe:
            return "Unsafe"
        case AlignmentSafety.Safe:
            return "Safe"


def ai_kw_name(k: AlignItemsKeyword) -> String:
    match k:
        case AlignItemsKeyword.Normal:
            return "Normal"
        case AlignItemsKeyword.Start:
            return "Start"
        case AlignItemsKeyword.End:
            return "End"
        case AlignItemsKeyword.FlexStart:
            return "FlexStart"
        case AlignItemsKeyword.FlexEnd:
            return "FlexEnd"
        case AlignItemsKeyword.SelfStart:
            return "SelfStart"
        case AlignItemsKeyword.SelfEnd:
            return "SelfEnd"
        case AlignItemsKeyword.Center:
            return "Center"
        case AlignItemsKeyword.Baseline:
            return "Baseline"
        case AlignItemsKeyword.Stretch:
            return "Stretch"


def ac_kw_name(k: AlignContentKeyword) -> String:
    match k:
        case AlignContentKeyword.Normal:
            return "Normal"
        case AlignContentKeyword.Start:
            return "Start"
        case AlignContentKeyword.End:
            return "End"
        case AlignContentKeyword.FlexStart:
            return "FlexStart"
        case AlignContentKeyword.FlexEnd:
            return "FlexEnd"
        case AlignContentKeyword.Center:
            return "Center"
        case AlignContentKeyword.Stretch:
            return "Stretch"
        case AlignContentKeyword.SpaceBetween:
            return "SpaceBetween"
        case AlignContentKeyword.SpaceEvenly:
            return "SpaceEvenly"
        case AlignContentKeyword.SpaceAround:
            return "SpaceAround"


def ai(a: AlignItems) -> String:
    return ai_kw_name(a.keyword) + "/" + safety_name(a.safety)


def ac(a: AlignContent) -> String:
    return ac_kw_name(a.keyword) + "/" + safety_name(a.safety)


def oc(c: Optional[Color]) -> String:
    return cl(c.value()) if c else String("~")


def of(v: Optional[Float32]) -> String:
    return fb(v.value()) if v else String("~")


def dump[S: AnyType](e: El[S], idx: Int, d: Int, mut out: String):
    ref n = e.nodes[idx]
    ref s = n.style
    var sz = s.size()
    var mn = s.min_size()
    var mx = s.max_size()
    var g = s.gap()
    var key = String("~")
    if n.key:
        key = "[" + n.key.value() + "]"
    out += String("E d=", d, " kids=", len(n.children), " role=", n.role, " eg=", Int(n.explicit_group))
    out += String(" key=", key, " press=", Int(n.has_press()), "\n")
    var asp = String("~")
    if s.aspect_ratio().s:
        asp = fb(s.aspect_ratio().v)
    var aself = String("~")
    if s.align_self().s:
        aself = ai(s.align_self().v)
    var jself = String("~")
    if s.justify_self().s:
        jself = ai(s.justify_self().v)
    out += " S disp=" + display_name(s.display()) + " hid=" + String(Int(s.is_hidden()))
    out += " pos=" + position_name(s.position()) + " dir=" + dir_name(s.flex_direction())
    out += " wrap=" + wrap_name(s.flex_wrap())
    out += " ov=" + overflow_name(s.overflow_x) + "/" + overflow_name(s.overflow_y)
    out += " size=" + ln(sz.width) + " " + ln(sz.height) + " min=" + ln(mn.width) + " " + ln(mn.height)
    out += " max=" + ln(mx.width) + " " + ln(mx.height)
    out += " pad=" + r4(s.padding()) + " mar=" + r4(s.margin()) + " ins=" + r4(s.inset()) + " bor=" + r4(s.border())
    out += " gap=" + ln(g.width) + " " + ln(g.height)
    out += " grow=" + fb(s.flex_grow()) + " shrink=" + fb(s.flex_shrink()) + " basis=" + ln(s.flex_basis())
    out += " asp=" + asp + " ai=" + ai(s.align_items()) + " as=" + aself
    out += " jc=" + ac(s.justify_content()) + " ac=" + ac(s.align_content()) + " ji=" + ai(s.justify_items())
    out += " js=" + jself + " gaf=" + gaf_name(s.grid_auto_flow()) + "\n"
    var rr = n.radii()
    var sides = String("~")
    if n.has_border_sides:
        var w = n.border_sides
        sides = fb(w[0]) + "," + fb(w[1]) + "," + fb(w[2]) + "," + fb(w[3])
    out += " V fill=" + cl(n.fill) + " radius=" + fb(n.radius)
    out += " radii=" + fb(rr[0]) + "," + fb(rr[1]) + "," + fb(rr[2]) + "," + fb(rr[3])
    out += " opacity=" + fb(n.opacity) + " border=" + cl(n.border) + " bw=" + fb(n.border_width)
    out += " sides=" + sides + " bl=" + String(Int(n.border_layout)) + " hl=" + String(Int(n.hairline)) + "\n"
    out += " X label=" + (("[" + n.label.value() + "]") if n.label else String("~"))
    var chk = String("~")
    if n.checked:
        match n.checked.value():
            case ElChecked.False_:
                chk = "False"
            case ElChecked.True_:
                chk = "True"
            case ElChecked.Mixed:
                chk = "Mixed"
    out += " chk=" + chk + " fe=" + String(Int(n.focus_enabled)) + " fo=" + String(Int(n.focus_opt_out))
    out += " fd=" + String(Int(n.focus_disabled))
    out += " motion=" + ((fb(n.motion.value().duration) + "," + fb(n.motion.value().bounce)) if n.motion else String("~"))
    out += " im=" + String(Int(n.instant_motion)) + " hov=" + cl(n.hover) + " prs=" + cl(n.press_color_overlay)
    out += " hf=" + oc(n.hover_fill) + " pf=" + oc(n.press_fill) + " hb=" + oc(n.hover_border) + " pb=" + oc(n.press_border)
    out += " hr=" + of(n.hover_radius) + " hbr=" + of(n.hover_brightness) + " pbr=" + of(n.press_brightness)
    out += " pc=" + oc(n.press_color) + " so=" + String(Int(n.shadow_outside)) + " sh=["
    for i in range(len(n.shadows)):
        ref sd = n.shadows[i]
        if i > 0:
            out += ";"
        out += fb(sd.x) + "," + fb(sd.y) + "," + fb(sd.blur) + "," + fb(sd.spread) + "," + cl(sd.color) + "," + String(Int(sd.inset))
    out += "]\n"
    if n.has_text:
        var fam = String("Sans")
        if n.t_style.family.is_mono():
            fam = "Mono"
        elif n.t_style.family.is_system_mono():
            fam = "SystemMono"
        out += " T [" + n.t_content + "] size=" + fb(n.t_style.size) + " weight=" + fb(n.t_style.weight)
        out += " lh=" + fb(n.t_style.line_height) + " tr=" + fb(n.t_style.tracking)
        out += " it=" + String(Int(n.t_style.italic)) + " fam=" + fam + " color=" + cl(n.t_color)
        var al: String
        match n.t_align:
            case ElAlign.Start:
                al = "Start"
            case ElAlign.Center:
                al = "Center"
            case ElAlign.End:
                al = "End"
        out += " inked=" + String(Int(n.t_inked)) + " wrap=" + String(Int(n.t_wrap)) + " align=" + al + "\n"
    for k in range(len(n.children)):
        dump(e, Int(n.children[k]), d + 1, out)


def emit[S: AnyType](i: Int, name: String, e: El[S]):
    var out = String("# ", i, " ", name, "\n")
    dump(e, 0, 0, out)
    print(out, end="")


def measure(s: String, st: TextStyle) -> Float32:
    return Float32(len(s.as_bytes())) * st.size * 0.5


def emit_iw[S: AnyType](name: String, e: El[S]):
    print("# ", name, "\nIW ", fb(intrinsic_width_with(e, measure)), sep="")


def kids2(var a: El[State], var b: El[State]) -> List[El[State]]:
    var l = List[El[State]]()
    l.append(a^)
    l.append(b^)
    return l^


def hello_switch(on: Bool) -> El[State]:
    var t = theme(True)
    var knob = el[State]().key("knob").size(18.0, 18.0).radius(9.0).fill(t.knob).absolute(Float32(18.0) if on else Float32(2.0), 2.0)
    return (
        el[State]().key("switch").role("switch").label("Lights").checked(on).focusable(True).size(38.0, 22.0).radius(11.0)
        .fill(accent(0, True) if on else t.control_off)
        .motion(SNAPPY())
        .on_press(press)
        .child(knob^)
    )


def hello(on: Bool) -> El[State]:
    var t = theme(True)
    var label = text[State]("Lights on" if on else "Lights off").font(type_TITLE()).color(t.text)
    return col[State]().w_full().h_full().center().gap(16.0).fill(t.bg).child(label^).child(hello_switch(on))


def main():
    var t = theme(True)
    var c1 = Color.srgb(0x336699)
    var c2 = Color.srgba(0x11223344)
    emit(0, "el", el[State]())
    emit(1, "col", col[State]())
    emit(2, "row", row[State]())
    emit(3, "text", text[State]("hi"))
    emit(4, "text_empty", text[State](""))
    emit(5, "text_font", text[State]("Title").font(type_TITLE()))
    emit(6, "text_font_color", text[State]("Lights off").font(type_TITLE()).color(t.text))
    emit(7, "text_mono_lh", text[State]("m").font(type_BODY().mono().lh(18.5)))
    emit(8, "text_color_only", text[State]("c").color(c2))
    emit(9, "text_font_body", text[State]("b").font(type_BODY()))
    emit(10, "font_on_nontext", el[State]().font(type_TITLE()).color(c1))
    emit(11, "size", el[State]().size(18.0, 18.0))
    emit(12, "size_frac", el[State]().size(17.3, 0.1))
    emit(13, "w_h", el[State]().w(100.0).h(33.5))
    emit(14, "w_full_h_full", col[State]().w_full().h_full())
    emit(15, "w_frac_h_frac", el[State]().w_frac(0.4).h_frac(0.25))
    emit(16, "w_fit_h_fit", el[State]().w_fit().h_fit())
    emit(17, "aspect", el[State]().aspect_ratio(1.7777))
    emit(18, "aspect_bad", el[State]().aspect_ratio(0.0).aspect_ratio(nan[DType.float32]()))
    emit(19, "aspect_clear", el[State]().aspect_ratio(2.0).aspect_ratio(-1.0))
    emit(20, "hidden", el[State]().hidden(True))
    emit(21, "hidden_off", el[State]().hidden(True).hidden(False))
    emit(22, "grow", el[State]().grow(1.0))
    emit(23, "padding", el[State]().padding(6.0).px(12.0))
    emit(24, "pad_sides", el[State]().pt(1.0).pb(2.0).pl(3.0).pr(4.0))
    emit(25, "py", el[State]().py(5.5))
    emit(26, "margins", el[State]().ml(1.0).mr(2.0).mt(3.0).mb(4.0))
    emit(27, "mx_my", el[State]().mx(7.0).my(8.0))
    emit(28, "gap", row[State]().gap(16.0))
    emit(29, "gaps", row[State]().gaps(3.0, 9.0))
    emit(30, "center", col[State]().center())
    emit(31, "center_y", row[State]().center_y())
    emit(32, "justify", row[State]().justify_between().justify_end())
    emit(33, "justify2", row[State]().justify_start().justify_center())
    emit(34, "justify3", row[State]().justify_around())
    emit(35, "justify4", row[State]().justify_evenly())
    emit(36, "wrap", row[State]().flex_wrap())
    emit(37, "items", row[State]().items_start().items_end().items_center().items_stretch().items_baseline())
    emit(38, "items_start", row[State]().items_start())
    emit(39, "self_start", el[State]().self_start())
    emit(40, "self_center_auto", el[State]().self_center().self_auto())
    emit(41, "self_end", el[State]().self_end())
    emit(42, "self_stretch", el[State]().self_stretch())
    emit(43, "self_baseline", el[State]().self_baseline())
    emit(44, "flex_basis", el[State]().flex_basis(40.0).flex_basis_frac(0.5))
    emit(45, "flex_basis_bad", el[State]().flex_basis(-4.0))
    emit(46, "flex_basis_nan", el[State]().flex_basis_frac(nan[DType.float32]()))
    emit(47, "min_max_w", el[State]().min_w(10.0).max_w(200.0).min_w_frac(0.1).max_w_frac(0.9))
    emit(48, "min_max_h", el[State]().min_h(10.0).max_h(200.0).min_h_frac(0.1).max_h_frac(0.9))
    emit(49, "max_full", el[State]().max_w_full().max_h_full())
    emit(50, "shrink", el[State]().shrink())
    emit(51, "shrink_by", el[State]().shrink_by(2.5))
    emit(52, "shrink_nan", el[State]().shrink_by(nan[DType.float32]()))
    emit(53, "absolute", el[State]().absolute(2.0, 2.0))
    emit(54, "absolute_frac", el[State]().absolute_frac(0.375, inf[DType.float32]()))
    emit(55, "pin", el[State]().pin(Opt.of(1.0), Opt.none(), Opt.of(3.0), Opt.none()))
    emit(56, "pin_frac", el[State]().pin_frac(Opt.none(), Opt.of(0.5), Opt.none(), Opt.of(nan[DType.float32]())))
    emit(57, "insets_frac", el[State]().left_frac(0.1).top_frac(0.2).right_frac(0.3).bottom_frac(-0.0))
    emit(58, "fill", el[State]().fill(c1))
    emit(59, "radius", el[State]().radius(9.0))
    emit(60, "corners", el[State]().corners(SIMD[DType.float32, 4](1.0, 2.0, 3.0, 4.0)))
    emit(61, "corners_same", el[State]().corners(SIMD[DType.float32, 4](5.0, 5.0, 5.0, 5.0)))
    emit(62, "corners_then_radius", el[State]().corners(SIMD[DType.float32, 4](1.0, 2.0, 3.0, 4.0)).radius(2.0))
    emit(63, "border", el[State]().border(1.5, c1))
    emit(64, "border_sides", el[State]().border_sides(SIMD[DType.float32, 4](0.0, 0.0, 0.5, -1.0), c2))
    emit(65, "border_sides_uniform", el[State]().border_sides(SIMD[DType.float32, 4](2.0, 2.0, 2.0, 2.0), c2))
    emit(66, "border_sides_then_border", el[State]().border_sides(SIMD[DType.float32, 4](1.0, 2.0, 3.0, 4.0), c2).border(1.0, c1))
    emit(67, "border_layout", el[State]().border(1.0, c1).border_layout())
    emit(68, "opacity", el[State]().opacity(0.5))
    emit(69, "key", el[State]().key("knob"))
    emit(70, "key_long", el[State]().key("a-rather-long-key-name-for-testing-0123456789"))
    emit(71, "key_empty", el[State]().key(""))
    emit(72, "key_twice", el[State]().key("a").key("b"))
    emit(73, "role_switch", el[State]().role("switch"))
    emit(74, "role_group", el[State]().role("group"))
    emit(75, "role_button", el[State]().role("button"))
    emit(76, "role_custom", el[State]().role("zzz-custom"))
    emit(77, "on_press", el[State]().on_press(press))
    emit(78, "on_press_fn", el[State]().on_press(press))
    emit(79, "on_press_role_kept", el[State]().role("switch").on_press(press))
    emit(80, "on_press_explicit_group", el[State]().role("group").on_press(press))
    emit(81, "role_after_press", el[State]().on_press(press).role("tab"))
    emit(82, "child", col[State]().child(el[State]()))
    emit(83, "children3", row[State]().child(el[State]().key("a")).child(el[State]().key("b")).child(text[State]("c")))
    emit(84, "children_iter", row[State]().children(kids2(el[State]().w(1.0), el[State]().w(2.0))))
    emit(85, "nested", col[State]().child(row[State]().child(el[State]().w(1.0)).child(el[State]().w(2.0))).child(el[State]().w(3.0)))
    emit(86, "spacer", spacer[State]())
    emit(87, "hairline", hairline[State](c1))
    emit(88, "rule", rule[State](0.5, c1))
    emit(89, "row_reverse", row_reverse[State]())
    emit(90, "col_reverse", col_reverse[State]())
    emit(91, "align_content", el[State]().align_content(ElAlignContent.SpaceBetween))
    emit(92, "justify_items", el[State]().justify_items(ElJustifyItems.Center))
    emit(93, "justify_self", el[State]().justify_self(ElJustifySelf.End))
    emit(94, "justify_self_auto", el[State]().justify_self(ElJustifySelf.End).justify_self(ElJustifySelf.Auto))
    emit(95, "grid_auto_flow", el[State]().grid_auto_flow(ElGridAutoFlow.ColumnDense))
    emit(96, "equal_columns", el[State]().equal_columns(3).equal_rows(2))
    emit(97, "grid_cell", el[State]().equal_columns(3).grid_cell(2))
    emit(98, "grid_place", el[State]().grid_place(1, 2, 0, 3))
    emit(99, "hello_label", text[State]("Lights on").font(type_TITLE()).color(t.text))
    emit(100, "hello_knob", el[State]().key("knob").size(18.0, 18.0).radius(9.0).fill(t.knob).absolute(18.0, 2.0))
    emit(101, "hello_switch", el[State]().key("switch").role("switch").size(38.0, 22.0).radius(11.0).fill(accent(0, True)).on_press(press) .child(el[State]().key("knob").size(18.0, 18.0).radius(9.0).fill(t.knob).absolute(2.0, 2.0)))
    emit(102, "hello_view", col[State]().w_full().h_full().center().gap(16.0).fill(t.bg) .child(text[State]("Lights off").font(type_TITLE()).color(t.text)) .child(el[State]().key("switch").role("switch").size(38.0, 22.0).radius(11.0).fill(t.control_off).on_press(press) .child(el[State]().key("knob").size(18.0, 18.0).radius(9.0).fill(t.knob).absolute(2.0, 2.0))))
    emit(103, "label", el[State]().label("Lights"))
    emit(104, "label_twice", el[State]().label("a").label("b"))
    emit(105, "label_empty", el[State]().label(""))
    emit(106, "checked_true", el[State]().checked(True))
    emit(107, "checked_false", el[State]().checked(False))
    emit(108, "checked_mixed", el[State]().checked(True).checked_mixed())
    emit(109, "checked_after_mixed", el[State]().checked_mixed().checked(False))
    emit(110, "focusable_true", el[State]().focusable(True))
    emit(111, "focusable_false", el[State]().focusable(False))
    emit(112, "focusable_toggle", el[State]().focusable(True).focusable(False))
    emit(113, "focusable_on_press", el[State]().on_press(press).focusable(True))
    emit(114, "motion_snappy", el[State]().motion(SNAPPY()))
    emit(115, "motion_smooth", el[State]().motion(Spring.smooth()))
    emit(116, "motion_none", el[State]().motion(Spring.NONE()))
    emit(117, "motion_none_then_smooth", el[State]().motion(Spring.NONE()).motion(Spring.smooth()))
    emit(118, "token_motion_none", el[State]().token_motion(Spring.NONE()))
    emit(119, "token_motion_after_none", el[State]().motion(Spring.NONE()).token_motion(Spring.snappy()))
    emit(120, "hover", el[State]().hover(c2))
    emit(121, "press", el[State]().press(c1))
    emit(122, "hover_press_same", el[State]().hover(c1).press(c1))
    emit(123, "hover_fill", el[State]().fill(c1).hover_fill(Color.TRANSPARENT()))
    emit(124, "press_fill", el[State]().press_fill(c2))
    emit(125, "hover_border", el[State]().border(1.0, c1).hover_border(c2))
    emit(126, "press_border", el[State]().border(1.0, c1).press_border(c2))
    emit(127, "hover_radius", el[State]().radius(4.0).hover_radius(8.0))
    emit(128, "hover_radius_neg", el[State]().hover_radius(-3.0))
    emit(129, "hover_radius_nan", el[State]().hover_radius(nan[DType.float32]()))
    emit(130, "hover_brightness", el[State]().hover_brightness(1.1))
    emit(131, "hover_brightness_neg", el[State]().hover_brightness(-2.0))
    emit(132, "hover_brightness_nan", el[State]().hover_brightness(1.1).hover_brightness(nan[DType.float32]()))
    emit(133, "press_brightness", el[State]().press_brightness(0.92))
    emit(134, "press_brightness_inf", el[State]().press_brightness(inf[DType.float32]()))
    emit(135, "press_color", el[State]().press_color(c2))
    emit(136, "shadow", el[State]().shadow(2.0, 8.0, c2))
    emit(137, "shadow2", el[State]().shadow(1.0, 2.0, c1).shadow(4.0, 16.0, c2))
    emit(138, "box_shadow", el[State]().box_shadow(ElShadow(1.0, 2.0, 3.0, -4.0, c1, True)))
    emit(139, "shadow_outside", el[State]().shadow(0.0, 4.0, c2).shadow_outside())
    emit(140, "text_wrap", text[State]("a long line").wrap())
    emit(141, "text_wrap_nowrap", text[State]("a long line").wrap().nowrap())
    emit(142, "text_nowrap", text[State]("x").nowrap())
    emit(143, "wrap_nontext", el[State]().wrap())
    emit(144, "align_center", text[State]("x").align(ElAlign.Center))
    emit(145, "align_end", text[State]("x").align(ElAlign.End))
    emit(146, "align_then_start", text[State]("x").align(ElAlign.End).align(ElAlign.Start))
    emit(147, "align_nontext", el[State]().align(ElAlign.End))
    emit(148, "hello_switch_off", hello_switch(False))
    emit(149, "hello_switch_on", hello_switch(True))
    emit(150, "hello_view_off", hello(False))
    emit(151, "hello_view_on", hello(True))
    emit_iw("iw_text", text[State]("hello"))
    emit_iw("iw_row", row[State]().gap(4.0).child(text[State]("ab")).child(el[State]().w(10.0)).child(text[State]("c").font(type_TITLE())))
    emit_iw("iw_col", col[State]().px(3.0).child(text[State]("abcd")).child(el[State]().w(7.0).ml(2.0)))
    emit_iw("iw_clamped", row[State]().max_w(5.0).child(text[State]("hello world")))
    emit_iw("iw_hidden", row[State]().child(el[State]().w(9.0).hidden(True)).child(el[State]().w(4.0)))
    emit_iw("iw_abs", row[State]().child(el[State]().w(9.0).absolute(0.0, 0.0)).child(el[State]().w(4.0)))
