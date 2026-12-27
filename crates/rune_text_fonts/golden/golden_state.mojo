# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden printer for `FontState`: face chosen per cluster through the real pipeline (state,
families, aliases, collection, on-demand matching) over bundled and macOS system fonts."""
from std.memory import bitcast
from rune_text_fonts.collection import *
from rune_text_fonts.fallback import is_emoji, routes
from rune_unicode.grapheme import grapheme_indices
from rune_text_types.tt_locale import language_parse
from rune_text_types.tt_css import FontFamilyName
from rune_core.tok import Family, TextStyle
from rune_text_fonts.fonts_state import FontState
from rune_text_fonts.fonts_globals import FontGlobals
from rune_text_fonts.fonts_blob import normalize_static_font
from rune_text_fonts.fonts_on_demand import LazyFont, OnDemandState
from rune_text_fonts.fonts_lazy_pua import FamilyRange, Range
from rune_text_types.tt_span import Span
from rune_text_fonts.fonts_loaded_files import ShapedRuns
from rune_text_fonts.fonts_util import decode_at
from rune_text_fonts.golden.golden_collection import hex8, hexs, synth_str, read_file, blob_len, chr_first


def fnv(b: List[UInt8]) -> UInt64:
    var h = UInt64(0xCBF29CE484222325)
    for x in b:
        h ^= UInt64(x)
        h = h * UInt64(0x100000001B3)
    return h


def hex16(v: UInt64) -> String:
    var digits = "0123456789abcdef"
    var s = String()
    for k in range(16):
        s += String(digits[byte=Int((v >> UInt64((15 - k) * 4)) & 15)])
    return s


def mk_od() -> OnDemandState:
    var s = OnDemandState()
    _ = s.register(LazyFont.for_family("Noto Fake", "u1"))
    _ = s.register(LazyFont.for_family("Inter", "u2"))
    _ = s.register(LazyFont.for_ranges("u3", [(UInt32(0x4E00), UInt32(0x9FFF))]))
    _ = s.register(LazyFont.for_ranges("u4", [(UInt32(0x1F300), UInt32(0x1FAFF)), (UInt32(0x2190), UInt32(0x21FF))]))
    _ = s.register(LazyFont.for_family("IBM Plex Mono", "u5").with_weight(700.0))
    _ = s.register(LazyFont.for_family("Apple Symbols", "u6").with_italic(True))
    return s^


def opt_str(o: Optional[String]) -> String:
    if o:
        return 'Some("' + o.value() + '")'
    return "None"


def main() raises:
    var root = "upstream/src/crates/rune-text-fonts/"
    var a = root + "assets/"
    var s = "upstream/src/site/public/fonts/"
    var g = FontGlobals(a)
    var names = List[String]()
    var datas = List[List[UInt8]]()
    names.append("inter")
    datas.append(read_file(a + "Inter-Regular.ttf"))
    names.append("geist")
    datas.append(read_file(s + "geist.woff2"))
    names.append("geistmono")
    datas.append(read_file(s + "geist-mono.woff2"))
    names.append("empty")
    datas.append(List[UInt8]())
    names.append("junk")
    datas.append([UInt8(1), 2, 3, 4, 5])
    names.append("badwoff2")
    var bad: List[UInt8] = [UInt8(0x77), 0x4F, 0x46, 0x32]
    for _ in range(60):
        bad.append(0)
    datas.append(bad^)
    for i in range(len(names)):
        var b = normalize_static_font(datas[i], g.ids)
        if b:
            print("norm", names[i], "some", "len" + String(b.value().len()), "h" + hex16(fnv(b.value().data)))
        else:
            print("norm", names[i], "none")

    var st = FontState()
    st.isolated = True
    st.system_fonts = Optional[Bool](False)
    var reg = g.inter.register_bundled_fonts(st.fonts, g.declared, g.ids)
    print("bundled", len(reg))
    var slot_sans = String("")
    var slot_mono = String("")
    var extra: List[String] = [
        a + "IBMPlexMono-Regular.ttf",
        "/System/Library/Fonts/Apple Symbols.ttf",
        "/System/Library/Fonts/Apple Braille.ttf",
        "/System/Library/Fonts/SFNS.ttf",
        "/System/Library/Fonts/ヒラギノ角ゴシック W3.ttc",
        s + "geist.woff2",
    ]
    for f in extra:
        var nm = st.add_font_bytes_inner((slot_sans, slot_mono), read_file(f), g)
        print("add " + ",".join(nm))
    var sans_list = String("Inter, Hiragino Sans, Apple Symbols")
    var mono_list = String("IBM Plex Mono")
    print("set", "true" if st.set_families(slot_sans, slot_mono, sans_list, mono_list) else "false")
    print("set", "true" if st.set_families(slot_sans, slot_mono, sans_list, mono_list) else "false")
    for i in range(st.fonts.family_count()):
        var id = FamilyId(UInt32(i))
        print("fam", i, st.fonts.family_name(id).value(), "n=" + String(len(st.fonts.families[i].faces)))
    var own = List[String]()
    for i in st.fallbacks.own_families:
        own.append(String(Int(i.raw)))
    print("own [" + ", ".join(own) + "]")
    var cjk = List[String]()
    for i in st.fallbacks.cjk_families:
        cjk.append(String(Int(i.raw)))
    print("cjk [" + ", ".join(cjk) + "]")
    print("epoch", st.invalidation_epoch)

    var attrs_t = List[Attributes]()
    attrs_t.append(Attributes(FontWidth.NORMAL(), FontStyle.Normal(), FontWeight.NORMAL()))
    attrs_t.append(Attributes(FontWidth.NORMAL(), FontStyle.Normal(), FontWeight.new(300.0)))
    attrs_t.append(Attributes(FontWidth.NORMAL(), FontStyle.Normal(), FontWeight.new(500.0)))
    attrs_t.append(Attributes(FontWidth.NORMAL(), FontStyle.Normal(), FontWeight.new(650.0)))
    attrs_t.append(Attributes(FontWidth.NORMAL(), FontStyle.Normal(), FontWeight.BOLD()))
    attrs_t.append(Attributes(FontWidth.NORMAL(), FontStyle.Italic(), FontWeight.NORMAL()))
    var wts: List[Float32] = [400.0, 300.0, 500.0, 650.0, 700.0, 400.0]
    var scripts: List[Script] = [Script.from_str("Latn"), Script.from_str("Hani"), Script.from_str("Zyyy"), Script.from_str("Arab")]
    var ja = language_parse("ja").value()
    var zh = language_parse("zh-Hans").value()
    var langs: List[Optional[Language]] = [None, Optional[Language](ja), Optional[Language](zh)]
    var fams = List[Family]()
    fams.append(Family.Named("Noto Fake, Inter"))
    fams.append(Family.Sans())
    fams.append(Family.Mono())
    fams.append(Family.Named("Apple Symbols, Inter"))
    fams.append(Family.SystemMono())
    fams.append(Family.Named("Nope, Geist"))
    var sans = List[FontFamilyName]()
    sans.append(FontFamilyName.named("Inter"))
    sans.append(FontFamilyName.named("Hiragino Sans"))
    sans.append(FontFamilyName.named("Apple Symbols"))
    var mono = List[FontFamilyName]()
    mono.append(FontFamilyName.named("IBM Plex Mono"))
    var pool: List[Int] = [
        0x61, 0x62, 0x5A, 0x31, 0x20, 0xE9, 0x301, 0x4E2D, 0x6587, 0x3042, 0xAC00, 0x5D0, 0x627, 0x2318, 0x21E7, 0x2192, 0x2265,
        0x2764, 0xFE0F, 0x1F525, 0x211D, 0x1D465, 0x2200, 0x2603, 0x2800, 0x28FF, 0x2014, 0x20AC, 0x1F600, 0x3105, 0x00A0, 0x202F, 0xE000,
    ]
    var ccache = ClusterFaceCache()
    var state = UInt64(0x1234567887654321)
    for n in range(10000):
        state = state * 6364136223846793005 + 1442695040888963407
        var ln = 1 + Int(UInt32(state >> 33) % 12)
        var text = String()
        for _ in range(ln):
            state = state * 6364136223846793005 + 1442695040888963407
            text += chr(pool[Int(UInt32(state >> 33)) % len(pool)])
        state = state * 6364136223846793005 + 1442695040888963407
        var r0 = Int(UInt32(state >> 33))
        var lang = langs[r0 % 3]
        _ = st.set_language(lang)
        var fi = (r0 >> 2) % 6
        var ai = (r0 >> 5) % 6
        var fam = fams[fi].copy()
        var w = wts[ai]
        var italic = ai == 5
        var pf = st.primary_font((slot_sans, slot_mono), fam, w, italic, g)
        var rf = st.resolved_family((slot_sans, slot_mono), fam)
        var pfs = String("none")
        var stack = List[FamilyId]()
        if pf:
            pfs = String(Int(pf.value().family.raw)) + ":" + String(Int(pf.value().face.index)) + ":" + synth_str(pf.value().synthesis)
            stack.append(pf.value().family)
        print(String(n), "pf", pfs, "rf", opt_str(rf))
        var rts = routes(text)
        var unc = List[Range]()
        for gr in grapheme_indices(text):
            state = state * 6364136223846793005 + 1442695040888963407
            var r = Int(UInt32(state >> 33))
            var attrs = attrs_t[r % 6]
            var script = scripts[(r >> 3) % 4]
            var explicit = (r >> 5) % 2
            if explicit > len(stack):
                explicit = len(stack)
            var emoji = is_emoji(gr.text)
            var cp = Int(chr_first(gr.text))
            var ch = st.fonts.first_cluster_hit_cached(ccache, stack, explicit, attrs, emoji, script, lang, UInt32(cp))
            var hit = String("none")
            var cnt = ch.count
            if ch.face_index >= 0:
                ref face = st.fonts.families[Int(ch.family.raw)].faces[ch.face_index]
                var gid = st.fonts.glyph_for(face, UInt32(cp))
                hit = (
                    String(Int(ch.family.raw)) + ":" + String(Int(face.index)) + ":" + String(blob_len(st.fonts, face))
                    + " gid" + String(Int(gid.value())) + " "
                    + synth_str(compute_synthesis(face, attrs))
                )
            if hit == "none" or cp > 0x2000:
                unc.append(Range(gr.start, gr.start + len(gr.text.as_bytes())))
            print(String(n) + "." + String(gr.start), "cp" + hexs(cp), "e" + String(1 if emoji else 0), hit, "c" + String(cnt))
        st.local_on_demand = Optional[OnDemandState](mk_od())
        var layout = ShapedRuns()
        layout.uncovered = unc^
        var style = TextStyle(14.0, w)
        style.family = fam.copy()
        var nospans = List[Span]()
        var nofam = List[FamilyRange]()
        st.request_on_demand_fonts(g, layout, text, style, nospans, sans, mono, nofam, nofam, rts)
        var urls = st.local_on_demand.value().drain_queued_fetches()
        print(String(n), "od " + ",".join(urls))
    var ep = st.invalidation_epoch
    var eff = st.take_effects()
    print("epoch", ep, "pending", "true" if eff.is_empty() else "false")
