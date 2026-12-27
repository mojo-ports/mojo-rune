# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/collection/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden printer for the font collection: per-grapheme fallback face choice over bundled and
macOS system fonts."""
from std.memory import bitcast
from rune_text_fonts.collection import *
from rune_text_fonts.fallback import is_emoji
from rune_unicode.grapheme import grapheme_indices
from rune_text_types.tt_locale import language_parse
from rune_text_types.engine_types import Variation


def hex8(x: Float32) -> String:
    var u = Int(bitcast[DType.uint32](x))
    var digits = "0123456789abcdef"
    var s = String()
    for k in range(8):
        s += String(digits[byte=(u >> ((7 - k) * 4)) & 15])
    return s


def hexs(v: Int) -> String:
    if v == 0:
        return "0"
    var digits = "0123456789abcdef"
    var s = String()
    var x = v
    while x > 0:
        var t = String(digits[byte=x & 15])
        t += s
        s = t^
        x = x >> 4
    return s


def synth_str(s: Synthesis) -> String:
    var o = "len" + String(Int(s.len)) + " e" + String(1 if s.embolden() else 0) + " k" + String(Int(s._skew))
    for v in s.variation_settings():
        var t = String()
        for i in range(4):
            t += chr(Int(v.tag[i]))
        o += " " + t + "=" + hex8(v.value)
    return o


def read_file(path: String) raises -> List[UInt8]:
    with open(path, "r") as f:
        return f.read_bytes()


def blob_len(c: FontCollection, face: FaceInfo) -> Int:
    var b = c.blob(face.blob_id)
    return len(c.blob_data[b.value()])


def main() raises:
    var a = "upstream/src/crates/rune-text-fonts/assets/"
    var files: List[String] = [
        a + "Inter-Regular.ttf",
        a + "Inter-Medium.ttf",
        a + "Inter-SemiBold.ttf",
        a + "IBMPlexMono-Regular.ttf",
        "/System/Library/Fonts/Apple Symbols.ttf",
        "/System/Library/Fonts/Apple Braille.ttf",
        "/System/Library/Fonts/SFNS.ttf",
        "/System/Library/Fonts/ヒラギノ角ゴシック W3.ttc",
    ]
    var c = FontCollection()
    for f in files:
        var g = c.register_fonts(read_file(f), None)
        var names = List[String]()
        for grp in g:
            names.append(c.family_name(grp.family).value() + ":" + String(len(grp.faces)))
        print("reg " + ",".join(names))

    var inter = c.family_id("Inter").value()
    var plex = c.family_id("IBM Plex Mono").value()
    var sym = c.family_id("Apple Symbols").value()
    var hira = c.family_id("Hiragino Sans").value()
    var sf = c.family_id("System Font").value()
    c.set_generic_families(GenericFamily.SansSerif, [inter, sf])
    c.set_generic_families(GenericFamily.Serif, [hira])
    c.set_generic_families(GenericFamily.Monospace, [plex])
    c.set_generic_families(GenericFamily.Emoji, [sym])
    var ja = language_parse("ja").value()
    var zh = language_parse("zh-Hans").value()
    var hani = Script.from_str("Hani")
    var zyyy = Script.from_str("Zyyy")
    print("setfb", "true" if c.set_fallbacks(FallbackKey(hani, None), [hira]) else "false")
    print("setfb", "true" if c.set_fallbacks(FallbackKey(hani, ja), [hira, sym]) else "false")
    print("appfb", "true" if c.append_fallbacks(FallbackKey(zyyy, None), [sym]) else "false")
    print("setfb", "true" if c.set_fallbacks(FallbackKey(hani, zh), [sym]) else "false")
    for i in range(c.family_count()):
        var id = FamilyId(UInt32(i))
        var d = c.default_font(id)
        var ds = String("None")
        if d:
            ref f = c.families[i].faces[d.value()]
            ds = "Some((" + String(Int(f.index)) + ", " + String(Int(bitcast[DType.uint32](f.weight))) + "))"
        print("fam", i, c.family_name(id).value(), "n=" + String(len(c.families[i].faces)), "def=" + ds)

    var attrs_t = List[Attributes]()
    attrs_t.append(Attributes(FontWidth.NORMAL(), FontStyle.Normal(), FontWeight.NORMAL()))
    attrs_t.append(Attributes(FontWidth.NORMAL(), FontStyle.Normal(), FontWeight.new(300.0)))
    attrs_t.append(Attributes(FontWidth.NORMAL(), FontStyle.Normal(), FontWeight.new(500.0)))
    attrs_t.append(Attributes(FontWidth.NORMAL(), FontStyle.Normal(), FontWeight.new(650.0)))
    attrs_t.append(Attributes(FontWidth.NORMAL(), FontStyle.Normal(), FontWeight.BOLD()))
    attrs_t.append(Attributes(FontWidth.NORMAL(), FontStyle.Italic(), FontWeight.NORMAL()))
    attrs_t.append(Attributes(FontWidth.from_ratio(0.75), FontStyle.Oblique(None), FontWeight.new(900.0)))
    attrs_t.append(Attributes(FontWidth.from_ratio(1.25), FontStyle.Oblique(Optional[Float32](-10.0)), FontWeight.new(100.0)))
    var scripts: List[Script] = [Script.from_str("Latn"), hani, zyyy, Script.from_str("Arab")]
    var langs: List[Optional[Language]] = [None, Optional[Language](ja), Optional[Language](zh)]
    var pool: List[Int] = [
        0x61, 0x62, 0x5A, 0x31, 0x20, 0xE9, 0x301, 0x4E2D, 0x6587, 0x3042, 0xAC00, 0x5D0, 0x627, 0x2318, 0x21E7, 0x2192, 0x2265,
        0x2764, 0xFE0F, 0x1F525, 0x211D, 0x1D465, 0x2200, 0x2603, 0x2800, 0x28FF, 0x2014, 0x20AC,
    ]
    var state = UInt64(0x1234567887654321)
    for n in range(10000):
        state = state * 6364136223846793005 + 1442695040888963407
        var ln = 1 + Int(UInt32(state >> 33) % 12)
        var s = String()
        for _ in range(ln):
            state = state * 6364136223846793005 + 1442695040888963407
            s += chr(pool[Int(UInt32(state >> 33)) % len(pool)])
        var gi = -1
        for g in grapheme_indices(s):
            gi += 1
            state = state * 6364136223846793005 + 1442695040888963407
            var r = Int(UInt32(state >> 33))
            var attrs = attrs_t[r % 8]
            var script = scripts[(r >> 3) % 4]
            var lang = langs[(r >> 5) % 3]
            var fam = List[FamilyId]()
            var sel = (r >> 7) % 3
            if sel == 1:
                fam.append(plex)
            elif sel == 2:
                fam.append(inter)
            var explicit = (r >> 9) % 2
            var emoji = is_emoji(g.text)
            var cp = Int(chr_first(g.text))
            var cands = c.cluster_candidates(fam, explicit, attrs, emoji, script, lang)
            var hit = String("none")
            var cnt = 0
            var stops = 4
            for cand in cands:
                cnt += 1
                ref face = c.families[Int(cand.family.raw)].faces[cand.face_index]
                var gid = c.glyph_for(face, UInt32(cp))
                if gid and gid.value() != 0:
                    hit = (
                        String(Int(cand.family.raw)) + ":" + String(Int(face.index)) + ":" + String(blob_len(c, face))
                        + " gid" + String(Int(gid.value())) + " "
                        + synth_str(compute_synthesis(face, attrs))
                    )
                    stops = cand.group
                    break
            var fm = String("none")
            var m = c.first_matching_face(fam, attrs)
            if m:
                fm = String(Int(m.value().family.raw)) + ":" + String(Int(m.value().face.index)) + ":" + synth_str(m.value().synthesis)
            print(String(n) + "." + String(g.start), "cp" + hexs(cp), "e" + String(1 if emoji else 0), hit, "c" + String(cnt), "s" + String(stops), "fm", fm)
    for ai in range(len(attrs_t)):
        for i in range(c.family_count()):
            var fid = FamilyId(UInt32(i))
            var one = List[FamilyId]()
            one.append(fid)
            var m = c.first_matching_face(one, attrs_t[ai])
            var ms = String("none")
            if m:
                ms = (
                    String(Int(m.value().family.raw)) + ":" + String(Int(m.value().face.index)) + ":"
                    + String(blob_len(c, m.value().face)) + ":" + synth_str(m.value().synthesis)
                )
            var parts = List[String]()
            for f in c.matching_faces(fid, attrs_t[ai]):
                parts.append(String(Int(f.index)) + ":" + String(blob_len(c, f)))
            print("fam-attr", ai, i, ms, "[" + ",".join(parts) + "]")


def chr_first(s: String) -> UInt32:
    var b = s.as_bytes()
    var c = UInt32(b[0])
    if c < 0x80:
        return c
    if c < 0xE0:
        return ((c & 0x1F) << 6) | (UInt32(b[1]) & 0x3F)
    if c < 0xF0:
        return ((c & 0x0F) << 12) | ((UInt32(b[1]) & 0x3F) << 6) | (UInt32(b[2]) & 0x3F)
    return ((c & 0x07) << 18) | ((UInt32(b[1]) & 0x3F) << 12) | ((UInt32(b[2]) & 0x3F) << 6) | (UInt32(b[3]) & 0x3F)
