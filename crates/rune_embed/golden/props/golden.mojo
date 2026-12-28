# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-embed/src/props.rs (golden driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Golden driver: same fixtures, sections and output format as rust/src/main.rs (which compiles the
# upstream props.rs, types.rs and events.rs unchanged via #[path]). Floats are printed as IEEE bits.
# Run: pixi run mojo run --Werror --fp-mode contract=off -I crates crates/rune_embed/golden/props/golden.mojo
#      > crates/rune_embed/golden/props/mojo_out.txt; diff crates/rune_embed/golden/props/rust_out.txt mojo_out.txt
from std.collections import Optional
from std.math import inf, nan
from std.memory import bitcast
from rune_embed.types import (
    ClipKind,
    ClipMode,
    ColorSpec,
    CursorKind,
    InputModeKind,
    ItemsAlign,
    Justify,
    Limits,
    PatchError,
    PatchErrorKind,
    RoleKind,
    ScrollMode,
    TextAlign,
)
from rune_embed.props import (
    NodeProps,
    Pair2,
    PropChange,
    PropsPatch,
    Quad4,
    apply_props_patch,
    sanitize_props,
    validate_props,
    validate_props_patch,
)
from rune_core.color import Color


def _hex8(x: Float32) -> String:
    var u = bitcast[DType.uint32](x)
    var digits = "0123456789abcdef".as_bytes()
    var out = List[UInt8]()
    for i in range(8):
        var shift = UInt32((7 - i) * 4)
        out.append(digits[Int((u >> shift) & UInt32(15))])
    return String(unsafe_from_utf8=Span(out))


def _fo(v: Optional[Float32]) -> String:
    if v:
        return _hex8(v.value())
    return "-"


def _fb(v: Bool) -> String:
    if v:
        return "1"
    return "0"


def _ob(v: Optional[Bool]) -> String:
    if v:
        return _fb(v.value())
    return "-"


def _so(v: Optional[String]) -> String:
    if v:
        return "s" + v.value()
    return "-"


def _ou(v: Optional[Int]) -> String:
    if v:
        return String(v.value())
    return "-"


def _ou64(v: Optional[UInt64]) -> String:
    if v:
        return String(v.value())
    return "-"


def _ocol(v: Optional[ColorSpec]) -> String:
    if not v:
        return "-"
    var c = v.value()
    if c.is_hex:
        return "H" + c.hex
    return "C" + _hex8(c.r) + ":" + _hex8(c.g) + ":" + _hex8(c.b) + ":" + _hex8(c.a)


def _ocl(v: Optional[ClipMode]) -> String:
    if not v:
        return "-"
    var c = v.value()
    if c.kind == ClipKind.Rounded:
        return "R" + _hex8(c.value)
    if c.kind == ClipKind.Soft:
        return "S" + _hex8(c.value)
    if c.kind == ClipKind.X:
        return "X"
    return "Y"


def _opair(v: Optional[Pair2]) -> String:
    if v:
        var p = v.value()
        return _hex8(p.x) + ":" + _hex8(p.y)
    return "-"


def _oquad(v: Optional[Quad4]) -> String:
    if v:
        var p = v.value()
        return _hex8(p.a) + ":" + _hex8(p.b) + ":" + _hex8(p.c) + ":" + _hex8(p.d)
    return "-"


def _oia(v: Optional[ItemsAlign]) -> String:
    if v:
        return v.value().name()
    return "-"


def _ojt(v: Optional[Justify]) -> String:
    if v:
        return v.value().name()
    return "-"


def _ota(v: Optional[TextAlign]) -> String:
    if v:
        return v.value().name()
    return "-"


def _ocu(v: Optional[CursorKind]) -> String:
    if v:
        return v.value().name()
    return "-"


def _osc(v: Optional[ScrollMode]) -> String:
    if v:
        return v.value().name()
    return "-"


def _oim(v: Optional[InputModeKind]) -> String:
    if v:
        return v.value().name()
    return "-"


def _orl(v: Optional[RoleKind]) -> String:
    if v:
        return v.value().name()
    return "-"


def _kv(name: String, value: String) -> String:
    return name + "=" + value


def dump(p: NodeProps) -> String:
    """Same field order and format as main.rs dump()."""
    var parts = List[String]()
    parts.append(_kv("w", _fo(p.w)))
    parts.append(_kv("h", _fo(p.h)))
    parts.append(_kv("wfull", _fb(p.w_full)))
    parts.append(_kv("hfull", _fb(p.h_full)))
    parts.append(_kv("wfit", _fb(p.w_fit)))
    parts.append(_kv("hfit", _fb(p.h_fit)))
    parts.append(_kv("wfrac", _fo(p.w_frac)))
    parts.append(_kv("hfrac", _fo(p.h_frac)))
    parts.append(_kv("minw", _fo(p.min_w)))
    parts.append(_kv("maxw", _fo(p.max_w)))
    parts.append(_kv("minh", _fo(p.min_h)))
    parts.append(_kv("maxh", _fo(p.max_h)))
    parts.append(_kv("grow", _fo(p.grow)))
    parts.append(_kv("shrink", _fo(p.shrink)))
    parts.append(_kv("aspect", _fo(p.aspect_ratio)))
    parts.append(_kv("pad", _fo(p.pad)))
    parts.append(_kv("px", _fo(p.px)))
    parts.append(_kv("py", _fo(p.py)))
    parts.append(_kv("pt", _fo(p.pt)))
    parts.append(_kv("pr", _fo(p.pr)))
    parts.append(_kv("pb", _fo(p.pb)))
    parts.append(_kv("pl", _fo(p.pl)))
    parts.append(_kv("mt", _fo(p.mt)))
    parts.append(_kv("mr", _fo(p.mr)))
    parts.append(_kv("mb", _fo(p.mb)))
    parts.append(_kv("ml", _fo(p.ml)))
    parts.append(_kv("gap", _fo(p.gap)))
    parts.append(_kv("flexwrap", _fb(p.flex_wrap)))
    parts.append(_kv("alignitems", _oia(p.align_items)))
    parts.append(_kv("justify", _ojt(p.justify)))
    parts.append(_kv("absolute", _opair(p.absolute)))
    parts.append(_kv("fill", _ocol(p.fill)))
    parts.append(_kv("radius", _fo(p.radius)))
    parts.append(_kv("corners", _oquad(p.corners)))
    parts.append(_kv("bw", _fo(p.border_width)))
    parts.append(_kv("bcolor", _ocol(p.border_color)))
    parts.append(_kv("opacity", _fo(p.opacity)))
    parts.append(_kv("clip", _ocl(p.clip)))
    parts.append(_kv("cursor", _ocu(p.cursor)))
    parts.append(_kv("scroll", _osc(p.scroll)))
    parts.append(_kv("text", _so(p.text)))
    parts.append(_kv("fsize", _fo(p.font_size)))
    parts.append(_kv("fweight", _fo(p.font_weight)))
    parts.append(_kv("lh", _fo(p.line_height)))
    parts.append(_kv("tracking", _fo(p.tracking)))
    parts.append(_kv("mono", _fb(p.mono)))
    parts.append(_kv("italic", _fb(p.italic)))
    parts.append(_kv("color", _ocol(p.color)))
    parts.append(_kv("talign", _ota(p.text_align)))
    parts.append(_kv("wrap", _fb(p.wrap_text)))
    parts.append(_kv("truncate", _fb(p.truncate)))
    parts.append(_kv("maxlines", _ou(p.max_lines)))
    parts.append(_kv("selectable", _fb(p.selectable)))
    parts.append(_kv("value", _so(p.value)))
    parts.append(_kv("ackseq", _ou64(p.ack_seq)))
    parts.append(_kv("placeholder", _so(p.placeholder)))
    parts.append(_kv("phcolor", _ocol(p.placeholder_color)))
    parts.append(_kv("caret", _ocol(p.caret_color)))
    parts.append(_kv("selcolor", _ocol(p.selection_color)))
    parts.append(_kv("single", _fb(p.single_line)))
    parts.append(_kv("secure", _fb(p.secure)))
    parts.append(_kv("readonly", _fb(p.read_only)))
    parts.append(_kv("maxlen", _ou(p.max_len)))
    parts.append(_kv("inputmode", _oim(p.input_mode)))
    parts.append(_kv("onpress", _fb(p.on_press)))
    parts.append(_kv("ondouble", _fb(p.on_double_press)))
    parts.append(_kv("oninput", _fb(p.on_input)))
    parts.append(_kv("onsubmit", _fb(p.on_submit)))
    parts.append(_kv("onfocus", _fb(p.on_focus)))
    parts.append(_kv("onhover", _fb(p.on_hover)))
    parts.append(_kv("wantrect", _fb(p.want_rect)))
    parts.append(_kv("focusable", _ob(p.focusable)))
    parts.append(_kv("disabled", _fb(p.disabled)))
    parts.append(_kv("label", _so(p.label)))
    parts.append(_kv("role", _orl(p.role)))
    parts.append(_kv("testid", _so(p.test_id)))
    var out = String("")
    for i in range(len(parts)):
        if i > 0:
            out += " "
        out += parts[i]
    return out


def show(e: PatchError) -> String:
    """Same as main.rs show(): non-finite colour errors print without their values."""
    if e.kind == PatchErrorKind.InvalidColor and e.text == "non-finite srgba":
        return "InvalidColor non-finite"
    return e.display()


def res_unit(r: Optional[PatchError]) -> String:
    if r:
        return "err " + show(r.value())
    return "ok"


def fixtures() -> List[NodeProps]:
    var out = List[NodeProps]()

    # P0: default.
    out.append(NodeProps())

    # P1: non-finite and negative numbers, sanitize edge cases.
    var p1 = NodeProps()
    p1.w = Optional[Float32](-0.0)
    p1.h = Optional[Float32](nan[DType.float32]())
    p1.min_w = Optional[Float32](inf[DType.float32]())
    p1.max_w = Optional[Float32](-inf[DType.float32]())
    p1.pad = Optional[Float32](3.5)
    p1.px = Optional[Float32](-2.25)
    p1.grow = Optional[Float32](-1.0)
    p1.radius = Optional[Float32](-4.0)
    p1.font_size = Optional[Float32](-inf[DType.float32]())
    p1.font_weight = Optional[Float32](0.0)
    p1.line_height = Optional[Float32](-0.0)
    p1.tracking = Optional[Float32](1.5)
    p1.opacity = Optional[Float32](1.7)
    p1.corners = Optional[Quad4](Quad4(1.0, nan[DType.float32](), 2.0, 3.0))
    p1.absolute = Optional[Pair2](Pair2(-0.0, 4.0))
    p1.clip = Optional[ClipMode](ClipMode.rounded(-2.0))
    p1.text = Optional[String]("hi")
    p1.fill = Optional[ColorSpec](ColorSpec.from_hex("#abc"))
    p1.border_color = Optional[ColorSpec](ColorSpec.from_srgba(0.5, 1.5, -1.0, 0.25))
    out.append(p1^)

    # P2: enums, flags, strings, colours and clip variants.
    var p2 = NodeProps()
    p2.opacity = Optional[Float32](-0.5)
    p2.clip = Optional[ClipMode](ClipMode.soft(nan[DType.float32]()))
    p2.corners = Optional[Quad4](Quad4(0.5, 0.25, -0.0, 1.0))
    p2.absolute = Optional[Pair2](Pair2(nan[DType.float32](), 1.0))
    p2.aspect_ratio = Optional[Float32](2.0)
    p2.gap = Optional[Float32](8.0)
    p2.flex_wrap = True
    p2.align_items = Optional[ItemsAlign](ItemsAlign.Baseline)
    p2.justify = Optional[Justify](Justify.Evenly)
    p2.cursor = Optional[CursorKind](CursorKind.Pointer)
    p2.scroll = Optional[ScrollMode](ScrollMode.VerticalStickBottom)
    p2.text_align = Optional[TextAlign](TextAlign.Center)
    p2.input_mode = Optional[InputModeKind](InputModeKind.Email)
    p2.max_lines = Optional[Int](3)
    p2.max_len = Optional[Int](64)
    p2.ack_seq = Optional[UInt64](7)
    p2.focusable = Optional[Bool](False)
    p2.role = Optional[RoleKind](RoleKind.Button)
    p2.text = Optional[String]("hi")
    p2.value = Optional[String]("v")
    p2.label = Optional[String]("L")
    p2.test_id = Optional[String]("t1")
    p2.fill = Optional[ColorSpec](ColorSpec.from_hex("#abc"))
    p2.color = Optional[ColorSpec](ColorSpec.from_hex("#zzzzzz"))
    p2.placeholder = Optional[String]("ph")
    p2.placeholder_color = Optional[ColorSpec](ColorSpec.from_hex("#112233"))
    p2.caret_color = Optional[ColorSpec](ColorSpec.from_srgba(nan[DType.float32](), 0.0, 0.0, 1.0))
    p2.selection_color = Optional[ColorSpec](ColorSpec.from_hex("#11223344"))
    p2.on_press = True
    p2.want_rect = True
    p2.disabled = True
    p2.selectable = True
    p2.single_line = True
    p2.secure = True
    p2.read_only = True
    p2.mono = True
    p2.italic = True
    p2.wrap_text = True
    p2.truncate = True
    out.append(p2^)

    # P3: clip X with a bounded-size string value.
    var p3 = NodeProps()
    p3.clip = Optional[ClipMode](ClipMode.x())
    p3.opacity = Optional[Float32](0.75)
    p3.text = Optional[String]("hello world")
    out.append(p3^)

    # P4: clip Y, infinite radius, border colour and placeholder.
    var p4 = NodeProps()
    p4.clip = Optional[ClipMode](ClipMode.y())
    p4.radius = Optional[Float32](inf[DType.float32]())
    p4.border_width = Optional[Float32](2.0)
    p4.border_color = Optional[ColorSpec](ColorSpec.from_hex("#abcdef"))
    p4.placeholder = Optional[String]("p")
    out.append(p4^)

    return out^


def patches() -> List[PropsPatch]:
    var out = List[PropsPatch]()

    # Q0: empty patch.
    out.append(PropsPatch())

    # Q1: broad set / clear / keep mix.
    var q1 = PropsPatch()
    q1.w = PropChange[Float32].set(-0.0)
    q1.h = PropChange[Float32].clear()
    q1.w_full = Optional[Bool](True)
    q1.text = PropChange[String].set("new")
    q1.fill = PropChange[ColorSpec].set(ColorSpec.from_hex("#fff"))
    q1.opacity = PropChange[Float32].set(2.0)
    q1.clip = PropChange[ClipMode].set(ClipMode.soft(-1.0))
    q1.max_lines = PropChange[Int].set(5)
    q1.value = PropChange[String].set("typed")
    q1.ack_seq = PropChange[UInt64].set(9)
    q1.focusable = PropChange[Bool].set(True)
    q1.label = PropChange[String].clear()
    q1.align_items = PropChange[ItemsAlign].set(ItemsAlign.Center)
    q1.absolute = PropChange[Pair2].set(Pair2(1.0, 2.0))
    q1.mono = Optional[Bool](True)
    out.append(q1^)

    # Q2: invalid colour in a patch.
    var q2 = PropsPatch()
    q2.fill = PropChange[ColorSpec].set(ColorSpec.from_hex("#zzz"))
    q2.text = PropChange[String].set("x")
    out.append(q2^)

    # Q3: non-finite values, a flag clear via Some(false), role clear.
    var q3 = PropsPatch()
    q3.w = PropChange[Float32].set(nan[DType.float32]())
    q3.opacity = PropChange[Float32].set(inf[DType.float32]())
    q3.corners = PropChange[Quad4].set(Quad4(1.0, 2.0, nan[DType.float32](), 4.0))
    q3.disabled = Optional[Bool](False)
    q3.on_press = Optional[Bool](True)
    q3.role = PropChange[RoleKind].clear()
    q3.placeholder = PropChange[String].set("ph")
    out.append(q3^)

    # Q4: over-length string value under small limits, and a valid srgba colour.
    var q4 = PropsPatch()
    q4.text = PropChange[String].set("toolong")
    q4.border_color = PropChange[ColorSpec].set(ColorSpec.from_srgba(0.0, 0.5, 1.0, 1.0))
    out.append(q4^)

    return out^


def color_bits(c: Color) -> String:
    return _hex8(c.r) + " " + _hex8(c.g) + " " + _hex8(c.b) + " " + _hex8(c.a)


def bits_color(c: ColorSpec) -> String:
    var got = c.to_color()
    if got:
        return "ok " + color_bits(got.value())
    return "err " + show(c.color_error())


def main():
    var fx = fixtures()
    var small = Limits(max_string_bytes=4)

    # Section A: sanitize_props over each fixture.
    for i in range(len(fx)):
        print("sanitize", i, dump(sanitize_props(fx[i])))

    # Section B: validate_props under default and small limits.
    for i in range(len(fx)):
        print("validate", i, "default", res_unit(validate_props(fx[i], Limits())))
        print("validate", i, "small", res_unit(validate_props(fx[i], small)))

    # Section C: validate_props_patch and apply_props_patch (both apply_value modes).
    var qs = patches()
    for i in range(len(qs)):
        print("patchvalidate", i, "default", res_unit(validate_props_patch(qs[i], Limits())))
        print("patchvalidate", i, "small", res_unit(validate_props_patch(qs[i], small)))
        for mode in range(2):
            var apply_value = mode == 0
            var dst = fx[2].copy()
            var changed = apply_props_patch(dst, qs[i], apply_value)
            print("apply", i, "value=" + _fb(apply_value), "changed=" + _fb(changed), dump(dst))

    # Section D: PropChange::apply_to over Option<f32> slots.
    var slots = List[Optional[Float32]]()
    slots.append(None)
    slots.append(Optional[Float32](1.0))
    var names = List[String]()
    names.append("keep")
    names.append("clear")
    names.append("set1")
    names.append("set2")
    var changes = List[PropChange[Float32]]()
    changes.append(PropChange[Float32].keep())
    changes.append(PropChange[Float32].clear())
    changes.append(PropChange[Float32].set(1.0))
    changes.append(PropChange[Float32].set(2.0))
    for c in range(len(changes)):
        for s in range(len(slots)):
            var slot = slots[s]
            var changed = changes[c].apply_to(slot)
            print("change", names[c], "slot=" + _fo(slots[s]), "changed=" + _fb(changed), "out=" + _fo(slot))
        print("change", names[c], "is_keep=" + _fb(changes[c].is_keep()))

    # Section E: colour specs.
    var colors = List[ColorSpec]()
    colors.append(ColorSpec.from_hex("#abc"))
    colors.append(ColorSpec.from_hex("#11223344"))
    colors.append(ColorSpec.from_hex("#102030"))
    colors.append(ColorSpec.from_hex("#12"))
    colors.append(ColorSpec.from_hex("abc"))
    colors.append(ColorSpec.from_hex("#zzz"))
    colors.append(ColorSpec.from_srgba(0.0, 0.5, 1.0, 0.5))
    colors.append(ColorSpec.from_srgba(2.0, -1.0, 0.5, 1.5))
    colors.append(ColorSpec.from_srgba(nan[DType.float32](), 0.0, 0.0, 0.0))
    for i in range(len(colors)):
        print("color", i, bits_color(colors[i]))
