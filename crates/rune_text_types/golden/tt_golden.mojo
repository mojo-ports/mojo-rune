# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types (golden driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same text as the scratch Rust crate `texttypes`, so the outputs can be diffed.

Run: pixi run mojo run --Werror --fp-mode contract=off -I text_types -I core -I unicode -I motion text_types/tt_golden.mojo"""
from std.memory import bitcast
from rune_core.color import Color
from rune_text_types.engine_types import ByteTag, Feature
from rune_text_types.tt_locale import *
from rune_text_types.tt_direction import *
from rune_text_types.tt_span import *
from rune_text_types.tt_spec import *
from rune_text_types.tt_hints import common_start, common_end


struct Rng:
    var state: UInt32

    def __init__(out self, seed: UInt32):
        self.state = seed

    def next(mut self) -> Int:
        self.state = self.state * 1664525 + 1013904223
        return Int(self.state >> 8)

    def below(mut self, n: Int) -> Int:
        return self.next() % n


def FLOATS() -> List[UInt32]:
    return [0x00000000, 0x80000000, 0x3F800000, 0xBFC00000, 0x41400000, 0x41840000, 0x44160000, 0x7FC00000, 0x7F800000, 0xFF800000, 0x7F7FFFFF, 0x3A83126F, 0x40000000, 0xC0A00000]


def fb(bits: UInt32) -> Float32:
    return bitcast[DType.float32](bits)


def fl(mut r: Rng, floats: List[UInt32]) -> Float32:
    return fb(floats[r.below(14)])


def color(mut r: Rng) -> Color:
    var v: List[Float32] = [0.0, 1.0, 0.25, 0.5]
    var cr = v[r.below(4)]
    var cg = v[r.below(4)]
    var cb = v[r.below(4)]
    var ca = v[r.below(4)]
    return Color(cr, cg, cb, ca)


def hex8(v: UInt32) -> String:
    var digits = "0123456789abcdef"
    var out = String()
    for i in range(8):
        var shift = UInt32((7 - i) * 4)
        var nib = Int((v >> shift) & 0xF)
        out += String(digits[byte=nib : nib + 1])
    return out


def f(v: Float32) -> String:
    return hex8(bitcast[DType.uint32](v))


def of(v: Optional[Float32]) -> String:
    if v:
        return f(v.value())
    return "-"


def c(v: Color) -> String:
    return f(v.r) + "." + f(v.g) + "." + f(v.b) + "." + f(v.a)


def oc(v: Optional[Color]) -> String:
    if v:
        return c(v.value())
    return "-"


def oi[T: Writable & Copyable](v: Optional[T]) -> String:
    if v:
        return String(v.value())
    return "-"


def os(v: Optional[String]) -> String:
    if v:
        return v.value()
    return "-"


def b(v: Bool) -> String:
    return "1" if v else "0"


def rngs(v: List[Tuple[Int, Int]]) -> String:
    var out = String()
    for i in range(len(v)):
        if i > 0:
            out += ","
        out += String(v[i][0]) + "-" + String(v[i][1])
    return out


def tag_str(t: ByteTag) -> String:
    var out = String()
    for i in range(4):
        out += chr(Int(t[i]))
    return out


def show_span(tag: String, s: Span):
    print(tag, s.start, s.end, "w=" + of(s.weight), "m=" + b(s.mono), "sz=" + of(s.size), "c=" + oc(s.color), "bg=" + oc(s.bg), "pad=" + f(s.bg_pad), "ul=" + oc(s.underline), "it=" + b(s.italic))


def mode_n(m: LineHeightMode) -> Int:
    match m:
        case LineHeightMode.Relative:
            return 0
        case LineHeightMode.Absolute:
            return 1
        case LineHeightMode.FontMetrics:
            return 2
        case LineHeightMode.TopAligned:
            return 3


def line_n(m: DecorationLine) -> Int:
    match m:
        case DecorationLine.Underline:
            return 0
        case DecorationLine.Strikethrough:
            return 1
        case DecorationLine.Overline:
            return 2


def dstyle_n(m: DecorationStyle) -> Int:
    match m:
        case DecorationStyle.Solid:
            return 0
        case DecorationStyle.Double:
            return 1
        case DecorationStyle.Dotted:
            return 2
        case DecorationStyle.Dashed:
            return 3
        case DecorationStyle.Wavy:
            return 4


def show_style(tag: String, s: SpanStyle):
    var fam = String("-")
    var sf = s.span_family()
    if sf:
        match sf.value():
            case SpanFamily.Sans():
                fam = "sans"
            case SpanFamily.Mono():
                fam = "mono"
            case SpanFamily.SystemMono():
                fam = "sysmono"
            case SpanFamily.Named(n):
                fam = "named:" + n
    var feats = String()
    var fl_ = s.span_features()
    for i in range(len(fl_)):
        if i > 0:
            feats += ","
        feats += tag_str(fl_[i].tag) + "=" + String(fl_[i].value)
    var exp = String("-")
    var e = s.span_expand_line_height()
    if e:
        exp = b(e.value())
    var mode = String("-")
    var m = s.span_line_height_mode()
    if m:
        mode = String(mode_n(m.value()))
    var lang = String("-")
    var l = s.span_lang()
    if l:
        lang = l.value().as_str()
    print(tag, s.start(), s.end(), "fam=" + fam, "feats=" + feats, "base=" + of(s.span_baseline_offset()), "exp=" + exp, "mode=" + mode, "ls=" + of(s.span_letter_spacing()), "lang=" + lang, "eff=" + b(s.has_effect()))


def dname(d: Optional[Direction]) -> String:
    if not d:
        return "-"
    if d.value() == Direction.Ltr:
        return "ltr"
    if d.value() == Direction.Rtl:
        return "rtl"
    return "auto"


def ring_s(r: Optional[Tuple[Color, Float32]]) -> String:
    if r:
        return c(r.value()[0]) + ":" + f(r.value()[1])
    return "-"


def main():
    var floats = FLOATS()
    # --- languages
    var tags: List[String] = ["en", "EN", "en-us", "en_US", "zh-hant-tw", "zh-Hans", "zh-CN", "zh-Hant", "zh-HK", "zh", "ja", "ko-KR", "ar", "ar-IR", "ar-EG", "fa", "ur-PK", "ku-IQ", "ps-AF", "ps-PK", "pa-PK", "ti-ET", "ti-ER", "he", "yi", "bo", "dz", "hi", "mr", "sa", "bn", "as", "gez", "am", "und", "", "e", "english", "abc", "ab-cde", "ab-cdef", "en-x-private", "en-US-posix", "en-1234", "en-123", "de-DE-1996", "sr-Latn-RS", "sr-latn", "a1", "en-", "-en", "en--US", "en-US-", "de-CH-1901-x-a", "en-Latn-US-extra", "ES-419", "pt-br", "zh-Hant-HK", "kok", "mai", "tig", "ota", "la", "sd", "ug", "ks", "bho", "brx", "doi", "hne", "bne", "sat", "mni", "byn", "sid", "wal", "bh", "en-abcdefghi"]
    var r = Rng(7)
    var alpha: List[String] = ["a", "b", "e", "n", "z", "h", "T", "U", "S", "1", "9", "-", "_", "x"]
    for _ in range(300):
        var n = 1 + r.below(10)
        var s = String()
        for _ in range(n):
            s += alpha[r.below(len(alpha))]
        tags.append(s)
    var scripts: List[String] = ["Arab", "Beng", "Deva", "Ethi", "Hani", "Hebr", "Tibt", "Latn"]
    for ti in range(len(tags)):
        var t = tags[ti]
        var res = Language.parse(t)
        if res.ok:
            var l = res.value
            print("lang", ti, t, "ok", l.as_str(), "l=" + l.language(), "s=" + os(l.script()), "r=" + os(l.region()))
            for si in range(len(scripts)):
                var k = FallbackKey(Script.from_str(scripts[si]), l)
                print("fk", ti, scripts[si], "loc=" + os(k.locale_str()), "def=" + b(k.is_default()), "tr=" + b(k.is_tracked()))
        else:
            print("lang", ti, t, "err", res.err.message())
    for si in range(len(scripts)):
        var k = FallbackKey(Script.from_str(scripts[si]), None)
        print("fknone", scripts[si], "loc=" + os(k.locale_str()), "def=" + b(k.is_default()), "tr=" + b(k.is_tracked()))
    var lt = List[Language]()
    lt.append(language_parse("en").value())
    lt.append(language_parse("en-US").value())
    lt.append(language_parse("de").value())
    lt.append(Language.UND())
    for i in range(4):
        for j in range(4):
            print("cmp", lt[i].as_str(), lt[j].as_str(), b(lt[i] < lt[j]))
    print("generic", GenericFamily.Math.index(), GenericFamily.COUNT())
    print("attrs", f(FontWeight.default().value()), f(FontWidth.default().ratio()), f(FontWidth.from_ratio(0.75).percentage()))
    print("scriptcmp", b(Script.from_str("Arab") < Script.from_str("Beng")))

    # --- direction
    var texts = List[String]()
    texts.append("hello")
    texts.append("")
    texts.append("123")
    texts.append("שלום עולם")
    texts.append("abc" + chr(0x5D0))
    texts.append(chr(0x2067) + chr(0x5D0) + chr(0x2069) + " abc")
    texts.append(chr(0x2066) + "abc" + chr(0x2069) + chr(0x5D0))
    texts.append("a\nb")
    texts.append("\n" + chr(0x5D0))
    texts.append(chr(0x2067) + "x\ny" + chr(0x2069) + chr(0x5D0))
    texts.append("مرحبا")
    texts.append("a\r\nb\n\rc" + chr(0x2029) + "d" + chr(0x85) + "e")
    texts.append("\r\n")
    texts.append(chr(0x2067) + chr(0x5D0))
    texts.append("12 " + chr(0x5D0))
    texts.append(chr(0x2068) + "ab" + chr(0x2069))
    texts.append("x" + chr(0x2069) + chr(0x5D0))
    for ti in range(len(texts)):
        var t = texts[ti]
        print("dir", ti, dname(Direction.of(t)), dname(first_strong_char(t, True)), rngs(paragraph_ranges(t)))

    # --- spans
    r = Rng(42)
    for cn in range(500):
        var n = r.below(7)
        var spans = List[Span]()
        var cs = List[ColorSpan]()
        for _ in range(n):
            var a = r.below(30)
            var e: Int
            if r.below(8) == 0:
                e = max(a - r.below(3), 0)
            else:
                e = a + r.below(12)
            var s = Span(a, e)
            if r.below(2) == 0:
                s = s^.with_weight(fl(r, floats))
            if r.below(3) == 0:
                s = s^.with_mono()
            if r.below(2) == 0:
                s = s^.with_size(fl(r, floats))
            if r.below(2) == 0:
                s = s^.with_color(color(r))
            if r.below(3) == 0:
                var bc = color(r)
                var bp = fl(r, floats)
                s = s^.with_bg(bc, bp)
            if r.below(3) == 0:
                s = s^.with_underline(color(r))
            if r.below(3) == 0:
                s = s^.with_italic()
            if r.below(10) == 0:
                s = s^.bold()
            cs.append(ColorSpan(UInt32(a), UInt32(e), color(r)))
            spans.append(s^)
        print("case", cn, "n=" + String(n))
        for i in range(len(spans)):
            show_span("in", spans[i])
            print("aff", b(spans[i].affects_shaping()), b(spans[i].affects_layout()))
        var fs = flatten_spans(spans)
        for i in range(len(fs)):
            show_span("flat", fs[i])
        var cf = flatten_color_spans(cs)
        for i in range(len(cf)):
            print("cflat", cf[i].start, cf[i].end, c(cf[i].color))
        print("toSpan")
        if len(cs) > 0:
            show_span("ts", cs[0].to_span())

    # --- span styles
    var fams: List[String] = ["", "sans", "mono", "sysmono", "Inter", "  ", "Fira Code", chr(0xA0)]
    var tagsf: List[ByteTag] = [ByteTag(108, 105, 103, 97), ByteTag(107, 101, 114, 110), ByteTag(99, 97, 108, 116), ByteTag(116, 114, 97, 107)]
    var langs: List[String] = ["", "en", "zh-Hant", "bad!!", " de ", "en-US-x", "ar"]
    r = Rng(99)
    for cn in range(500):
        var n = r.below(6)
        var styles = List[SpanStyle]()
        for _ in range(n):
            var a = r.below(30)
            var e: Int
            if r.below(8) == 0:
                e = a
            else:
                e = a + r.below(12)
            var s = SpanStyle(a, e)
            var k = r.below(8)
            if k == 0:
                pass
            elif k == 1:
                s = s^.family(SpanFamily.Sans())
            elif k == 2:
                s = s^.family(SpanFamily.Mono())
            elif k == 3:
                s = s^.family(SpanFamily.SystemMono())
            else:
                s = s^.family(SpanFamily.named(fams[k]))
            for _ in range(r.below(4)):
                var ti = r.below(4)
                var v = r.below(3)
                s = s^.feature(tagsf[ti], UInt16(v))
            if r.below(2) == 0:
                s = s^.baseline_offset(fl(r, floats))
            if r.below(3) == 0:
                s = s^.expand_line_height(r.below(2) == 0)
            if r.below(3) == 0:
                var modes: List[LineHeightMode] = [LineHeightMode.Relative, LineHeightMode.Absolute, LineHeightMode.FontMetrics, LineHeightMode.TopAligned]
                s = s^.line_height_mode(modes[r.below(4)])
            if r.below(3) == 0:
                s = s^.letter_spacing(fl(r, floats))
            if r.below(3) == 0:
                s = s^.lang(langs[r.below(7)])
            styles.append(s^)
        print("scase", cn, "n=" + String(n))
        for i in range(len(styles)):
            ref s = styles[i]
            show_style("sin", s)
            var t = s.for_text_input()
            if t:
                show_style("sfti", t.value())
            else:
                print("sfti -")
            show_style("swr", s.with_range(3, 9))
            var mono = 0
            var sf = s.span_family()
            if sf and sf.value().is_mono():
                mono = 1
            print("skip", b(s.expands_line_height()), mono)
        var fst = flatten_span_styles(styles)
        for i in range(len(fst)):
            show_style("sflat", fst[i])
    for cn in range(100):
        r = Rng(UInt32(1000 + cn))
        var base = List[Feature]()
        for _ in range(r.below(5)):
            var ti = r.below(4)
            var v = r.below(3)
            base.append(Feature(tagsf[ti], UInt16(v)))
        var extra = List[Feature]()
        for _ in range(r.below(5)):
            var ti = r.below(4)
            var v = r.below(3)
            extra.append(Feature(tagsf[ti], UInt16(v)))
        var out = merge_features(base, extra)
        var line = String("merge ") + String(cn)
        for i in range(len(out)):
            line += " " + tag_str(out[i].tag) + "=" + String(out[i].value)
        print(line)
    var lst = List[Feature]()
    for i in range(8):
        push_feature(lst, tagsf[i % 3], UInt16(i))
    var pl = String()
    for i in range(len(lst)):
        if i > 0:
            pl += ","
        pl += tag_str(lst[i].tag) + "=" + String(lst[i].value)
    print("push", pl)

    # --- highlights, decorations, links, pills
    r = Rng(5)
    for cn in range(300):
        var a = r.below(20)
        var e = a + r.below(10)
        var h: TextHighlight
        if r.below(3) == 0:
            h = TextHighlight.caret(a, color(r))
        else:
            h = TextHighlight(a, e, color(r))
        if r.below(2) == 0:
            h = h^.caret_width(fl(r, floats))
        if r.below(2) == 0:
            h = h^.caret_inset(fl(r, floats))
        if r.below(3) == 0:
            h = h^.upstream()
        if r.below(4) == 0:
            h = h^.downstream()
        if r.below(2) == 0:
            h = h^.color(color(r))
        if r.below(2) == 0:
            var rc = color(r)
            var rw = fl(r, floats)
            h = h^.with_ring(rc, rw)
        if r.below(2) == 0:
            h = h^.with_pad(fl(r, floats))
        if r.below(2) == 0:
            h = h^.with_radius(fl(r, floats))
        if r.below(2) == 0:
            h = h^.with_vpad(fl(r, floats))
        if r.below(4) == 0:
            h = h^.with_range(1, 4)
        print("hl", cn, h.start, h.end, h.authored_start, h.authored_end, "bg=" + c(h.bg), "fg=" + oc(h.fg), "ring=" + ring_s(h.ring), "pad=" + f(h.pad), "rad=" + f(h.radius), "vpad=" + f(h.vpad), "cw=" + f(h.caret_width_pt), "ci=" + f(h.caret_inset_pt), "up=" + b(h.caret_upstream), "caret=" + b(h.is_caret()))
    for cn in range(300):
        var a = r.below(20)
        var e = a + r.below(10)
        var d: TextDecoration
        var k = r.below(4)
        if k == 0:
            d = TextDecoration.underline(a, e)
        elif k == 1:
            d = TextDecoration.overline(a, e)
        elif k == 2:
            d = TextDecoration.strikethrough(a, e)
        else:
            d = TextDecoration(a, e, DecorationLine.Underline)
        var k2 = r.below(6)
        if k2 == 0:
            d = d^.solid()
        elif k2 == 1:
            d = d^.double()
        elif k2 == 2:
            d = d^.dotted()
        elif k2 == 3:
            d = d^.dashed()
        elif k2 == 4:
            d = d^.wavy()
        if r.below(2) == 0:
            d = d^.color(color(r))
        if r.below(2) == 0:
            d = d^.thickness(fl(r, floats))
        if r.below(2) == 0:
            d = d^.offset(fl(r, floats))
        if r.below(5) == 0:
            d = d^.line(DecorationLine.Strikethrough)
        if r.below(5) == 0:
            d = d^.with_range(2, 5)
        print("dec", cn, d.start, d.end, line_n(d.decoration_line()), dstyle_n(d.decoration_style()), oc(d.decoration_color()), of(d.decoration_thickness()), of(d.decoration_offset()))
    for cn in range(100):
        var p = LinkPaint()
        if r.below(2) == 0:
            p = p^.with_color(color(r))
        if r.below(2) == 0:
            p = p^.with_bg(color(r))
        if r.below(2) == 0:
            var rc = color(r)
            var rw = fl(r, floats)
            p = p^.with_ring(rc, rw)
        if r.below(2) == 0:
            p = p^.with_underline(color(r))
        print("lp", cn, oc(p.color), oc(p.bg), ring_s(p.ring), oc(p.underline), b(p.is_empty()))
        var l = Link(2, 9, "id")
        if r.below(2) == 0:
            l = l^.with_href("" if r.below(2) == 0 else "http://x")
        if r.below(2) == 0:
            l = l^.with_role("button")
        if r.below(2) == 0:
            l = l^.with_label("lbl")
        if r.below(2) == 0:
            l = l^.with_hover(p)
        if r.below(2) == 0:
            l = l^.with_help("" if r.below(2) == 0 else "tip")
        print("link", cn, l.start, l.end, l.id, os(l.href), l.role, os(l.label), oc(l.hover.color), os(l.help))
    for i in range(400):
        var size = Float32(i) * 0.37 - 5.0
        var m = PillMetrics.new(size)
        print("pill", f(size), f(m.margin), f(m.pad), f(m.icon), f(m.icon_gap), f(m.lead(True)), f(m.lead(False)), f(m.trail()), b(is_hidden_size(size / 10000.0)))
    var sizes: List[Float32] = [0.0, 1.0, 12.5, 16.5, 100.5, 2.5, 0.5]
    for i in range(len(sizes)):
        print("pillr", f(sizes[i]), f(PillMetrics.new(sizes[i] / 0.95).icon))
    var ids: List[UInt64] = [0, 2, 4, UInt64(1) << 62, (UInt64(1) << 62) | 6, (UInt64(1) << 62) | 7, (UInt64(1) << 62) | (UInt64(1) << 59) | 8, UInt64(1) << 59, (UInt64(1) << 62) | 0x1000]
    for i in range(len(ids)):
        print("rp", ids[i], oi(replaced_pill_index(ids[i])))

    # --- spec
    var counts: List[Int] = [0, 1, 2, 5, 70000]
    var gaps: List[UInt32] = [0x00000000, 0x40800000, 0x7FC00000, 0xBF800000, 0x7F800000, 0x41280000]
    for ci in range(len(counts)):
        for gi in range(len(gaps)):
            var t = TextColumns(counts[ci], fb(gaps[gi]))
            var t2 = TextColumns(counts[ci], fb(gaps[gi])).policy(ColumnPolicy.Sequential).orphans(0).widows(3)
            for xi in range(2):
                var x = t if xi == 0 else t2
                var hb = x.hash_bits()
                print("cols", x.count(), f(x.gap()), 0 if x.column_policy() == ColumnPolicy.Balanced else 1, x.orphan_lines(), x.widow_lines(), b(x.is_active()), String(hb[0]) + "," + String(hb[1]) + "," + String(hb[2]) + "," + String(hb[3]) + "," + String(hb[4]))
    var sh = TextColumns.SINGLE().hash_bits()
    print("single", "true" if (sh[0] == 1 and sh[1] == 0 and sh[2] == 0 and sh[3] == 1 and sh[4] == 1) else "false")
    var hps: List[UInt32] = [0x7FC00000, 0xBF800000, 0x00000000, 0x40900000, 0x7F800000]
    for i in range(len(hps)):
        var h = HangingIndent.points(fb(hps[i]))
        if h:
            var hb = h.value().hash_bits()
            print("hang", b(h.value().is_none()), String(hb[0]) + "," + String(hb[1]))
        else:
            print("hang -")
    var hcs: List[Int] = [0, 3, 9223372036854775807]
    for i in range(len(hcs)):
        var h = HangingIndent.chars(hcs[i])
        var hb = h.hash_bits()
        print("hangc", b(h.is_none()), b(h.reads_text()), String(hb[0]) + "," + String(hb[1]))
    var lw = HangingIndent.LeadingWhitespace(2)
    var lwb = lw.hash_bits()
    print("hangw", b(lw.reads_text()), String(lwb[0]) + "," + String(lwb[1]))
    r = Rng(77)
    for cn in range(200):
        var fx = fl(r, floats)
        var wx = fl(r, floats)
        var nw = r.below(2) == 0
        var l = LineLayout(fx, wx, nw)
        var n = l.normalized()
        var hb = l.hash_bits()
        print("ll", cn, f(n.first_line_x), f(n.wrap_x), b(n.nowrap), b(l.is_default()), b(l.has_negative_offset()), String(hb[0]) + "," + String(hb[1]) + "," + b(hb[2]))
        var v = List[LineLayout]()
        for _ in range(r.below(5)):
            if r.below(2) == 0:
                v.append(LineLayout.default())
            else:
                v.append(LineLayout(fl(r, floats), 0.0, False))
        print("trim", len(v), len(trim_line_layouts(v)))
    var mt = MiddleTruncate.new().with_tail_graphemes(3).with_ellipsis("..")
    print("mt", oi(mt.tail_graphemes), mt.ellipsis_str(), b(mt.is_default()), b(MiddleTruncate.tail(2).even().is_default()))
    var o = MiddleTruncateOptions.new().path().with_min_graphemes(4).with_min_head_graphemes(2).min_head_width(5.5)
    print("mto", o.separators_str(), b(o.has_extended_options()), b(o.is_default()), f(o.min_head_width_points()), b(o.has_head_guard()), b(MiddleTruncateOptions.tail(3).is_default()))
    print("mtw", f(MiddleTruncateOptions.new().min_head_width(fb(0x7FC00000)).min_head_width_points()), f(MiddleTruncateOptions.new().min_head_width(fb(0x7F800000)).min_head_width_points()))
    var paths: List[String] = ["/usr/local/bin/tool", "a/b/c/d/e", "//x//y//", "home\\user\\docs\\f.txt", "plain", "é/ü/ö/ä/x", "/a/", "abc/", "a/b"]
    for pi in range(len(paths)):
        var p = paths[pi]
        var pb = p.as_bytes()
        var bounds = List[Int]()
        for i in range(len(pb)):
            if (pb[i] & 0xC0) != 0x80:
                bounds.append(i)
        bounds.append(len(pb))
        var po = MiddleTruncateOptions.new().path().with_min_head_graphemes(2)
        print("path", pi, "last=" + oi(po.last_segment_separator(p, bounds)))
        for h in range(len(bounds) + 1):
            print("snap", pi, h, oi(po.snap_head_separator(p, bounds, h)))
        print("sep", b(po.is_separator_cluster("/")), b(po.is_separator_cluster("a")))
    var fit = MiddleFit(3, 5, True, 1.0)
    print("fit", fit.prefix("abcdefghij"), fit.suffix("abcdefghij"), fit.format("abcdefghij", "…"))
    print("fit", MiddleFit(3, 5, False, 1.0).format("abcdefghij", "…"))
    print("tab", DEFAULT_MONO_TAB_COLUMNS)

    # --- hints
    var pa: List[String] = ["abc", "", "same", "xabc", "héllo", "a"]
    var pbs: List[String] = ["abd", "x", "same", "yabc", "hélp", "aa"]
    for pi in range(len(pa)):
        print("hint", pi, common_start(pa[pi], pbs[pi]), common_end(pa[pi], pbs[pi]))
    var xs = String()
    for _ in range(9000):
        xs += "x"
    var ys = String()
    for _ in range(5000):
        ys += "y"
    var big_a = xs + "A" + ys
    var big_b = xs + "B" + ys
    print("hintbig", common_start(big_a, big_b), common_end(big_a, big_b))
