# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/edit_stub/mod.rs, types.rs, text_edit.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: prints the edit_stub public API for each line of the cases file (argv[1]),
in the same text format as `golden_rust.rs`. Strings are hex (UTF-8), `-` is the empty string,
`~` is None, colours are f32 bit patterns.

Run: `sh crates/rune_el/golden/edit_stub/run.sh`.
"""
from std.memory import bitcast
from std.pathlib import Path
from std.sys import argv

from rune_core.color import Color
from rune_core.keys import KeySide
from rune_text_types.tt_direction import Flow

from rune_el.edit_stub.mod import (
    home_end_is_doc,
    step_dir_chord,
    DirChord,
    DisplayMap,
    EditOutcome,
    HtmlImage,
    HtmlPill,
    IMAGE_FALLBACK_LABEL,
    InputBudget,
    LengthUnit,
    Mark,
    QuoteStyle,
    RichStyle,
    TextEdit,
    TextReplacement,
    TextSubstitutions,
)
from rune_el.edit_stub.types import Caret


def hexs(s: String) -> String:
    var n = len(s.as_bytes())
    if n == 0:
        return String("-")
    var digits = String("0123456789abcdef")
    var out = String("")
    for b in s.as_bytes():
        var v = Int(b)
        out += String(digits[byte=v >> 4]) + String(digits[byte=v & 15])
    return out


def opt_s(s: Optional[String]) -> String:
    if Bool(s):
        return hexs(s.value())
    return String("~")


def bits(v: Float32) -> String:
    var u = UInt32(bitcast[DType.uint32](v))
    var digits = String("0123456789abcdef")
    var out = String("")
    var shift = 28
    while shift >= 0:
        out += String(digits[byte=Int((u >> UInt32(shift)) & 15)])
        shift -= 4
    return out


def color(c: Color) -> String:
    return bits(c.r) + "," + bits(c.g) + "," + bits(c.b) + "," + bits(c.a)


def b(v: Bool) -> String:
    if v:
        return String("1")
    return String("0")


def hexval(c: UInt8) -> Int:
    var v = Int(c)
    if v >= 97:
        return v - 87
    return v - 48


def dec(tok: String) -> String:
    if tok == "-":
        return String("")
    var src = tok.as_bytes()
    var bytes = List[UInt8]()
    var i = 0
    while i + 1 < len(src):
        bytes.append(UInt8(hexval(src[i]) * 16 + hexval(src[i + 1])))
        i += 2
    return String(unsafe_from_utf8=Span(bytes))


def dec_opt(tok: String) -> Optional[String]:
    if tok == "~":
        return Optional[String]()
    return Optional[String](dec(tok))


def masking_name(e: TextEdit) -> String:
    var k = e.masking().kind
    if k == 0:
        return String("plain")
    if k == 1:
        return String("shown")
    if k == 2:
        return String("hidden_single")
    return String("hidden_multi")


def edit_line(args: List[String]) raises -> String:
    var secure = args[2] == "1"
    var revealed = args[3] == "1"
    var line = Int(args[4])
    var anchor = Int(args[5])
    var focus = Int(args[6])
    var action = args[7]
    var arg2 = dec(args[8])
    var e = TextEdit.new(dec(args[1]))
    e.set_secure(secure)
    e.set_revealed(revealed)
    if line >= 0:
        e.set_single_line(line == 1)
    e.set_selection(anchor, focus)
    var outcome = String("-")
    if action == "1":
        e.conceal()
    elif action == "2":
        e.replace_text(arg2)
    elif action == "3":
        e.clear()
    elif action == "4":
        var o = e.paste(arg2)
        outcome = b(o.submit) + "," + opt_s(o.copied) + "," + b(o.blur)
    var r = e.range()
    var cs = e.carets()
    return (
        "masking=" + masking_name(e)
        + " masked=" + b(e.is_masked())
        + " single=" + b(e.is_single_line())
        + " secure=" + b(e.is_secure())
        + " revealed=" + b(e.is_revealed())
        + " hidden_ml=" + b(e.is_hidden_multiline())
        + " range=" + String(r[0]) + "," + String(r[1])
        + " sel=" + hexs(e.selected())
        + " display=" + hexs(e.display())
        + " plain=" + hexs(e.display_plain())
        + " pristine=" + b(e.is_pristine())
        + " any_sel=" + b(e.has_any_selection())
        + " is_plain=" + b(e.is_plain())
        + " direct=" + b(e.is_direct_display())
        + " composing=" + b(e.is_composing())
        + " history=" + b(e.has_history())
        + " rev=" + String(e.content_revision())
        + " carets=" + String(len(cs))
        + " first=" + String(cs[0].anchor) + "," + String(cs[0].focus)
        + " outcome=" + outcome
    )


def budget_line(args: List[String]) raises -> String:
    var max = Int(args[2])
    var text = dec(args[3])
    var budget: InputBudget
    if args[1] == "chars":
        budget = InputBudget.chars(max)
    elif args[1] == "utf16":
        budget = InputBudget.utf16(max)
    else:
        budget = InputBudget.utf16_user(max)
    var unit = String("utf16") if budget.unit.utf16 else String("chars")
    var scope = String("user") if budget.scope.user_input_only else String("all")
    return (
        "max=" + String(budget.max) + " unit=" + unit + " scope=" + scope
        + " measure=" + String(budget.measure(text))
    )


def caret_line(args: List[String]) raises -> String:
    var s = Caret.selection(Int(args[1]), Int(args[2]))
    var c = Caret.caret(Int(args[3]))
    var sr = s.range()
    var cr = c.range()
    return (
        "sel_range=" + String(sr[0]) + "," + String(sr[1])
        + " sel_empty=" + b(s.is_empty())
        + " caret_range=" + String(cr[0]) + "," + String(cr[1])
        + " caret_empty=" + b(c.is_empty())
    )


def dmap_line(args: List[String]) raises -> String:
    var start = Int(args[2])
    var end = Int(args[3])
    var m = DisplayMap.identity(Int(args[1]))
    var pairs = String("")
    for p in m.map_range(start, end):
        if len(pairs.as_bytes()) > 0:
            pairs += "|"
        pairs += String(p[0]) + ":" + String(p[1])
    if len(pairs.as_bytes()) == 0:
        pairs = String("-")
    return (
        "model_len=" + String(m.model_len) + " display_len=" + String(m.display_len)
        + " identity=" + b(m.is_identity()) + " spans=" + String(m.span_count())
        + " m2d=" + String(m.model_to_display(start))
        + " d2m=" + String(m.display_to_model(start))
        + " repl=~ map=" + pairs
    )


def quote_line(args: List[String]) raises -> String:
    var q = QuoteStyle.from_quad(dec(args[1]), dec(args[2]), dec(args[3]), dec(args[4]))
    return (
        "do=" + hexs(q.double_open) + " dc=" + hexs(q.double_close)
        + " so=" + hexs(q.single_open) + " sc=" + hexs(q.single_close)
        + " dq_open=" + hexs(q.double_quote(True)) + " dq_close=" + hexs(q.double_quote(False))
        + " sq_open=" + hexs(q.single_quote(True)) + " sq_close=" + hexs(q.single_quote(False))
    )


def subst_line(args: List[String]) raises -> String:
    var bits = Int(args[1])
    var s = (
        TextSubstitutions.none()
        .with_smart_quotes((bits & 1) != 0)
        .with_smart_dashes((bits & 2) != 0)
        .with_text_replacement((bits & 4) != 0)
        .with_smart_period((bits & 8) != 0)
    )
    return (
        "quotes=" + b(s.smart_quotes) + " dashes=" + b(s.smart_dashes)
        + " repl=" + b(s.text_replacement) + " period=" + b(s.smart_period)
        + " any=" + b(s.any())
    )


def mark_line(args: List[String]) raises -> String:
    var kind = Int(args[1])
    var m = Mark(UInt8(kind), dec(args[2]))
    var same = String("")
    for k in range(8):
        same += b(m.same_kind(Mark(UInt8(k), String(""))))
    return (
        "link=" + opt_s(m.link_url()) + " pill=" + opt_s(m.pill_id())
        + " color=" + opt_s(m.color_hex()) + " same=" + same
    )


def opt_color(c: Optional[Color]) -> String:
    if Bool(c):
        return color(c.value())
    return String("~")


def rich_line() -> String:
    var s = RichStyle.default()
    return (
        "code_fg=" + opt_color(s.code_fg) + " code_bg=" + color(s.code_bg)
        + " code_block_bg=" + color(s.code_block_bg) + " link=" + color(s.link)
        + " quote_bar=" + color(s.quote_bar) + " marker=" + opt_color(s.marker)
    )


def dir_line(args: List[String]) raises -> String:
    var state: DirChord
    if args[1] == "idle":
        state = DirChord.idle()
    elif args[1] == "ctrl":
        state = DirChord.ctrl()
    elif args[1] == "armed_left":
        state = DirChord.armed(KeySide.Left)
    else:
        state = DirChord.armed(KeySide.Right)
    var modifier: UInt8 = 4
    if args[2] == "ShiftLeft":
        modifier = 0
    elif args[2] == "ShiftRight":
        modifier = 1
    elif args[2] == "ControlLeft":
        modifier = 2
    elif args[2] == "ControlRight":
        modifier = 3
    var r = step_dir_chord(state, modifier, args[3] == "1", args[4] == "1", args[5] == "1")
    var st = String("idle")
    if r[0].kind == 1:
        st = String("ctrl")
    elif r[0].kind == 2:
        st = String("armed_left") if r[0].side == KeySide.Left else String("armed_right")
    var fl = String("~")
    if Bool(r[1]):
        fl = String("ltr") if r[1].value() == Flow.Ltr else String("rtl")
    return "state=" + st + " flow=" + fl


def defaults_line(args: List[String]) raises -> String:
    var e = TextEdit.new(dec(args[1]))
    var h = e.history_len()
    return (
        "composing=" + b(e.is_composing()) + " preedit=~"
        + " history=" + b(e.has_history()) + " hist_cap=" + String(e.history_capacity())
        + " hist_len=" + String(h[0]) + "," + String(h[1])
        + " rev=" + String(e.content_revision()) + " model_id=" + String(e.model_id())
        + " any_subst=" + b(e.substitutions().any())
        + " repl=" + String(e.text_replacement_count())
        + " quote=" + b(Bool(e.quote_style()))
        + " line_home_end=" + b(e.line_home_end())
        + " newline=" + b(e.return_inserts_newline())
        + " forced_dir=" + b(Bool(e.forced_dir()))
        + " extra_carets=" + b(e.has_extra_carets())
        + " concealed=" + b(e.has_concealed())
        + " has_repl=" + b(e.has_replacements())
        + " display_transforms=" + b(e.has_display_transforms())
        + " rich=" + b(e.is_rich())
        + " soft_breaks=" + String(e.soft_break_count())
        + " byte_order=" + b(e.is_byte_order())
        + " extra_caret_sel=" + b(e.has_any_selection())
        + " direct=" + b(e.is_direct_display())
    )


def run_line(line: String) raises -> String:
    var args = List[String]()
    for p in line.split(" "):
        args.append(String(p))
    var op = args[0]
    if op == "edit":
        return edit_line(args)
    if op == "budget":
        return budget_line(args)
    if op == "units":
        var t = dec(args[1])
        return "chars=" + String(LengthUnit.chars().measure(t)) + " utf16=" + String(LengthUnit.utf16_units().measure(t))
    if op == "capacity":
        return "cap=" + String(TextEdit.editing_capacity(Int(args[1])))
    if op == "caret":
        return caret_line(args)
    if op == "dmap":
        return dmap_line(args)
    if op == "quote":
        return quote_line(args)
    if op == "quote_default":
        var q = QuoteStyle.english()
        return "do=" + hexs(q.double_open) + " dc=" + hexs(q.double_close) + " so=" + hexs(q.single_open) + " sc=" + hexs(q.single_close)
    if op == "subst":
        return subst_line(args)
    if op == "repl":
        var r = TextReplacement(dec(args[1]), dec(args[2]))
        return "replace=" + hexs(r.replace) + " with=" + hexs(r.with_text)
    if op == "pillnew":
        var p = HtmlPill(dec(args[1]), dec(args[2]))
        return "id=" + hexs(p.id) + " label=" + hexs(p.label)
    if op == "pill":
        var p = HtmlPill.from_alt(dec(args[1]), dec_opt(args[2]))
        return "id=" + hexs(p.id) + " label=" + hexs(p.label)
    if op == "himg":
        var h = HtmlImage.new(dec(args[1]))
        var alt = dec_opt(args[2])
        if Bool(alt):
            h = h.with_alt(alt.value())
        h = h.pill_alt(dec(args[3]))
        return "src=" + hexs(h.src) + " alt=" + opt_s(h.alt_text())
    if op == "mark":
        return mark_line(args)
    if op == "rich":
        return rich_line()
    if op == "dirchord":
        return dir_line(args)
    if op == "defaults":
        return defaults_line(args)
    if op == "fallback":
        return "label=" + hexs(IMAGE_FALLBACK_LABEL)
    raise Error("unknown op " + op)


def main() raises:
    var args = argv()
    var text = Path(String(args[1])).read_text()
    for line in text.split("\n"):
        if len(line.as_bytes()) == 0:
            continue
        print(run_line(String(line)))
