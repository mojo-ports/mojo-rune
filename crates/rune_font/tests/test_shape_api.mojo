# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/parity_tests.rs (+ features.rs and lang.rs unit semantics)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Public shaper API tests: BCP-47 mapping, pre/post context, ranged features, fractions, cluster levels, buffer reuse."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_font.be import Tag
from rune_font.gpos import Direction
from rune_font.lang import Language, LangTags
from rune_font.sfnt import FontRef
from rune_font.otl import FeatureSetting, default_features
from rune_font.shape_buffer import ShaperData, ShaperInstance, Shaper, ShapeOptions, UnicodeBuffer, GlyphBuffer, Variation
from rune_font.shape_cluster import BufferClusterLevel
from rune_font.shaper import build_outer_context
from rune_font.shape_ranged import Feature, RangedPlan, USIZE_MAX, is_tag_enabled_at, globals_match


def pu16(mut o: List[UInt8], v: Int):
    o.append(UInt8((v >> 8) & 0xFF))
    o.append(UInt8(v & 0xFF))


def pu32(mut o: List[UInt8], v: Int):
    pu16(o, (v >> 16) & 0xFFFF)
    pu16(o, v & 0xFFFF)


def app(mut o: List[UInt8], x: List[UInt8]):
    for b in x:
        o.append(b)


def tag_s(s: String) -> Tag:
    var v: UInt32 = 0
    for b in s.as_bytes():
        v = (v << 8) | UInt32(b)
    return Tag(v)


def ptag(mut o: List[UInt8], t: Tag):
    pu32(o, Int(t.to_u32()))


def t(s: StringLiteral) -> Tag:
    return Tag.new(s)


def build_sfnt(var tags: List[Tag], var blobs: List[List[UInt8]]) -> List[UInt8]:
    # sort by tag value
    for i in range(1, len(tags)):
        var j = i
        while j > 0 and tags[j].to_u32() < tags[j - 1].to_u32():
            var tt = tags[j]
            tags[j] = tags[j - 1]
            tags[j - 1] = tt
            var bb = blobs[j].copy()
            blobs[j] = blobs[j - 1].copy()
            blobs[j - 1] = bb^
            j -= 1
    var out = List[UInt8]()
    pu32(out, 0x00010000)
    pu16(out, len(tags))
    for _ in range(3):
        pu16(out, 0)
    var off = 12 + len(tags) * 16
    for i in range(len(tags)):
        ptag(out, tags[i])
        pu32(out, 0)
        pu32(out, off)
        pu32(out, len(blobs[i]))
        off += (len(blobs[i]) + 3) & ~3
    for i in range(len(tags)):
        app(out, blobs[i])
        while len(out) % 4 != 0:
            out.append(0)
    return out^


struct Tables(Copyable):
    var tags: List[Tag]
    var blobs: List[List[UInt8]]

    def __init__(out self):
        self.tags = List[Tag]()
        self.blobs = List[List[UInt8]]()

    def push(mut self, tag: Tag, var blob: List[UInt8]):
        self.tags.append(tag)
        self.blobs.append(blob^)

    def build(self) -> List[UInt8]:
        return build_sfnt(self.tags.copy(), self.blobs.copy())


def base_tables(num_glyphs: Int, cmap_cps: List[Int], cmap_gids: List[Int], advances: List[Int]) -> Tables:
    var head = List[UInt8](length=54, fill=0)
    head[18] = 0x03
    head[19] = 0xE8
    var hhea = List[UInt8](length=36, fill=0)
    hhea[34] = UInt8((num_glyphs >> 8) & 0xFF)
    hhea[35] = UInt8(num_glyphs & 0xFF)
    var maxp = List[UInt8]()
    pu32(maxp, 0x00010000)
    pu16(maxp, num_glyphs)
    var hmtx = List[UInt8]()
    for i in range(num_glyphs):
        pu16(hmtx, advances[i] if i < len(advances) else 500)
        pu16(hmtx, 0)
    # sort cmap entries by codepoint
    var order = List[Int]()
    for i in range(len(cmap_cps)):
        order.append(i)
    for i in range(1, len(order)):
        var j = i
        while j > 0 and cmap_cps[order[j]] < cmap_cps[order[j - 1]]:
            var tmp = order[j]
            order[j] = order[j - 1]
            order[j - 1] = tmp
            j -= 1
    var sub = List[UInt8]()
    pu16(sub, 12)
    pu16(sub, 0)
    pu32(sub, 16 + len(order) * 12)
    pu32(sub, 0)
    pu32(sub, len(order))
    for k in order:
        pu32(sub, cmap_cps[k])
        pu32(sub, cmap_cps[k])
        pu32(sub, cmap_gids[k])
    var cmap = List[UInt8]()
    pu16(cmap, 0)
    pu16(cmap, 1)
    pu16(cmap, 3)
    pu16(cmap, 10)
    pu32(cmap, 12)
    app(cmap, sub)
    var tb = Tables()
    tb.push(t("head"), head^)
    tb.push(t("hhea"), hhea^)
    tb.push(t("maxp"), maxp^)
    tb.push(t("hmtx"), hmtx^)
    tb.push(t("cmap"), cmap^)
    return tb^


def cov1(gids: List[Int]) -> List[UInt8]:
    var o = List[UInt8]()
    pu16(o, 1)
    pu16(o, len(gids))
    for g in gids:
        pu16(o, g)
    return o^


def build_lookup(ltype: Int, subs: List[List[UInt8]]) -> List[UInt8]:
    var o = List[UInt8]()
    pu16(o, ltype)
    pu16(o, 0)
    pu16(o, len(subs))
    var off = 6 + len(subs) * 2
    for s in subs:
        pu16(o, off)
        off += len(s)
    for s in subs:
        app(o, s)
    return o^


def one(var s: List[UInt8]) -> List[List[UInt8]]:
    var v = List[List[UInt8]]()
    v.append(s^)
    return v^


def gsub_single2(from_g: List[Int], to_g: List[Int]) -> List[UInt8]:
    var c = cov1(from_g)
    var o = List[UInt8]()
    pu16(o, 2)
    pu16(o, 6 + len(to_g) * 2)
    pu16(o, len(to_g))
    for g in to_g:
        pu16(o, g)
    app(o, c)
    return o^


def build_layout_langs(
    script: Tag, dflt_feats: List[Int], lang_tags: List[Tag], lang_feats: List[List[Int]],
    feature_tags: List[Tag], feature_lookups: List[List[Int]], lookups: List[List[UInt8]],
) -> List[UInt8]:
    var st = List[UInt8]()
    var dflt_off = 4 + len(lang_tags) * 6
    pu16(st, dflt_off)
    pu16(st, len(lang_tags))
    var ls_off = dflt_off + 6 + len(dflt_feats) * 2
    for i in range(len(lang_tags)):
        ptag(st, lang_tags[i])
        pu16(st, ls_off)
        ls_off += 6 + len(lang_feats[i]) * 2
    var all_feats = List[List[Int]]()
    all_feats.append(dflt_feats.copy())
    for lf in lang_feats:
        all_feats.append(lf.copy())
    for f in all_feats:
        pu16(st, 0)
        pu16(st, 0xFFFF)
        pu16(st, len(f))
        for fi in f:
            pu16(st, fi)
    var sl = List[UInt8]()
    pu16(sl, 1)
    ptag(sl, script)
    pu16(sl, 8)
    app(sl, st)
    var fl = List[UInt8]()
    pu16(fl, len(feature_tags))
    var f_off = 2 + len(feature_tags) * 6
    for i in range(len(feature_tags)):
        ptag(fl, feature_tags[i])
        pu16(fl, f_off)
        f_off += 4 + len(feature_lookups[i]) * 2
    for i in range(len(feature_tags)):
        pu16(fl, 0)
        pu16(fl, len(feature_lookups[i]))
        for li in feature_lookups[i]:
            pu16(fl, li)
    var ll = List[UInt8]()
    pu16(ll, len(lookups))
    var l_off = 2 + len(lookups) * 2
    for l in lookups:
        pu16(ll, l_off)
        l_off += len(l)
    for l in lookups:
        app(ll, l)
    var out = List[UInt8]()
    pu16(out, 1)
    pu16(out, 0)
    pu16(out, 10)
    pu16(out, 10 + len(sl))
    pu16(out, 10 + len(sl) + len(fl))
    app(out, sl)
    app(out, fl)
    app(out, ll)
    return out^


def shape_buf(
    bytes: List[UInt8], script: Tag, dir: Direction, lang: Optional[String], feats: List[Feature],
    var buf: UnicodeBuffer,
) raises -> GlyphBuffer:
    var font = FontRef(bytes.copy())
    var data = ShaperData(font)
    var shaper = Shaper(font^, data^)
    buf.set_direction(dir)
    buf.set_script(script)
    if lang:
        buf.set_language(lang_of(lang.value()))
    var plan = shaper.make_plan(buf, feats)
    return shaper.shape_with_plan(buf^, plan, ShapeOptions(feats.copy()))


def tags_of(s: String) raises -> List[Tag]:
    return lang_of(s).to_opentype_tags().as_list()


def assert_tags(s: String, expect: List[Tag]) raises:
    var got = tags_of(s)
    assert_equal(len(got), len(expect))
    for i in range(len(got)):
        assert_equal(got[i].to_u32(), expect[i].to_u32())


def tl(spec: String) -> List[Tag]:
    """Tags separated by `|` (tags may end in spaces)."""
    var out = List[Tag]()
    for part in spec.split("|"):
        out.append(tag_s(String(part)))
    return out^


def cp(s: StringLiteral) -> UInt32:
    return UInt32(ord(s))


def lang_of(s: String) -> Language:
    var l = Language.parse(s)
    return l.take()


def test_bcp47_language_mapping() raises:
    assert_tags("ja", tl("JAN "))
    assert_tags("ko", tl("KOR "))
    assert_tags("zh-CN", tl("ZHS "))
    assert_tags("zh_Hans", tl("ZHS "))
    assert_tags("zh-TW", tl("ZHT "))
    assert_tags("zh-Hant", tl("ZHT "))
    assert_tags("zh-HK", tl("ZHH |ZHT "))
    assert_tags("zh-MO", tl("ZHH |ZHT "))
    assert_tags("zh-Hans-HK", tl("ZHS "))
    assert_tags("sr", tl("SRB "))
    assert_tags("tr", tl("TRK "))
    assert_tags("ro", tl("ROM "))
    assert_tags("ro-MD", tl("MOL |ROM "))
    assert_tags("bg", tl("BGR "))
    assert_tags("el-polyton", tl("PGR |ELL "))
    assert_tags("ar-MA", tl("MOR |ARA "))
    assert_true(LangTags() == LangTags())
    assert_tags("x-hbotabcd", tl("ABCD"))
    assert_tags("fa-x-hbotabc-zxc", tl("ABC "))
    assert_tags("my-x-hbot-4d4f4e54-zxc", tl("MONT"))
    assert_tags("x-hbot-44464c54", tl("dflt"))
    assert_tags("x-hbot-64666c74", tl("DFLT"))
    assert_equal(len(tags_of("asdf-x-hbot-zxc")), 0)
    assert_false(Bool(Language.parse("")))
    assert_false(Bool(Language.parse("en--US")))
    assert_false(Bool(Language.parse("en!")))
    var v = Variation(Tag(0), 0.0)
    assert_equal(v.value, 0.0)


def test_language_normalisation_and_truncation() raises:
    assert_equal(lang_of("ZH_Hant_HK").as_str(), "zh-hant-hk")
    assert_false(Bool(Language.parse("en-")))  # short trailing separator is an error
    # over-long input is cut at the last separator that fits in 48 bytes
    var long_tag = String("en-") + String("a") * 40 + String("-bbbbbbbb")
    var cut = lang_of(long_tag).as_str()
    assert_equal(cut, String("en-") + String("a") * 40)


def test_locl_language_resolution() raises:
    # `zh-HK` tries `ZHH ` then falls back to `ZHT ` when only `ZHT ` is defined in GSUB.
    var l_zhs = build_lookup(1, one(gsub_single2([1], [2])))
    var l_zht = build_lookup(1, one(gsub_single2([1], [3])))
    var lookups = List[List[UInt8]]()
    lookups.append(l_zhs^)
    lookups.append(l_zht^)
    var lfeats = List[List[Int]]()
    lfeats.append([0])
    lfeats.append([1])
    var ftags = tl("locl|locl")
    var flook = List[List[Int]]()
    flook.append([0])
    flook.append([1])
    var gsub = build_layout_langs(t("hani"), List[Int](), tl("ZHS |ZHT "), lfeats, ftags, flook, lookups)
    var tb = base_tables(8, [0x4E00], [1], [1000, 1000, 1000, 1000, 1000, 1000, 1000, 1000])
    tb.push(t("GSUB"), gsub^)
    var sfnt = tb.build()
    var b1 = UnicodeBuffer()
    b1.add(UInt32(0x4E00), 0)
    var g_cn = shape_buf(sfnt, t("hani"), Direction.Ltr, Optional[String]("zh-CN"), List[Feature](), b1^)
    var b2 = UnicodeBuffer()
    b2.add(UInt32(0x4E00), 0)
    var g_hk = shape_buf(sfnt, t("hani"), Direction.Ltr, Optional[String]("zh-HK"), List[Feature](), b2^)
    assert_equal(g_cn.glyph_infos()[0].glyph_id, 2)
    assert_equal(g_hk.glyph_infos()[0].glyph_id, 3)


def chain_fmt3_one(back: List[UInt8], inp: List[UInt8], look: List[UInt8]) -> List[UInt8]:
    var s = List[UInt8]()
    var o1 = 20
    var o2 = o1 + len(back)
    var o3 = o2 + len(inp)
    for v in [3, 1, o1, 1, o2, 1, o3, 1, 0, 0]:
        pu16(s, v)
    app(s, back)
    app(s, inp)
    app(s, look)
    return s^


def test_pre_post_context_gsub_gpos_and_arabic_joining() raises:
    var l0 = build_lookup(1, one(gsub_single2([2], [5])))
    var c1 = cov1([1])
    var c2 = cov1([2])
    var c3 = cov1([3])
    var l1 = build_lookup(6, one(chain_fmt3_one(c1, c2, c3)))
    var la_isol = build_lookup(1, one(gsub_single2([10], [11])))
    var la_init = build_lookup(1, one(gsub_single2([10], [12])))
    var la_medi = build_lookup(1, one(gsub_single2([10], [13])))
    var la_fina = build_lookup(1, one(gsub_single2([10], [14])))
    var lookups = List[List[UInt8]]()
    lookups.append(l0^)
    lookups.append(l1^)
    lookups.append(la_isol^)
    lookups.append(la_init^)
    lookups.append(la_medi^)
    lookups.append(la_fina^)
    var gsub = build_layout_langs(
        t("DFLT"), [0, 1, 2, 3, 4], List[Tag](), List[List[Int]](),
        tl("calt|isol|init|medi|fina"), [[1], [2], [3], [4], [5]], lookups,
    )
    var c5 = cov1([5])
    var gp0 = List[UInt8]()
    pu16(gp0, 1)
    pu16(gp0, 8)
    pu16(gp0, 0x0004)
    pu16(gp0, 25)
    app(gp0, c5)
    var gp8 = chain_fmt3_one(c1, c5, c3)
    var gp_lookups = List[List[UInt8]]()
    gp_lookups.append(build_lookup(1, one(gp0^)))
    gp_lookups.append(build_lookup(8, one(gp8^)))
    var gpos = build_layout_langs(
        t("DFLT"), [0], List[Tag](), List[List[Int]](), tl("kern"), [[1]], gp_lookups,
    )
    var tb = base_tables(
        16, [ord("x"), ord("y"), ord("z"), 0x0628, 0x064E], [1, 2, 3, 10, 15],
        [500, 500, 500, 500, 500, 500, 500, 500, 500, 500, 500, 500, 500, 500, 500, 500],
    )
    tb.push(t("GSUB"), gsub^)
    tb.push(t("GPOS"), gpos^)
    var sfnt = tb.build()

    var b = UnicodeBuffer()
    b.add(cp("y"), 0)
    b.set_pre_context("ax")
    b.set_post_context("zw")
    var g_ctx = shape_buf(sfnt, t("latn"), Direction.Ltr, None, List[Feature](), b^)
    assert_equal(g_ctx.len(), 1)
    assert_equal(g_ctx.glyph_infos()[0].glyph_id, 5)
    assert_equal(g_ctx.glyph_positions()[0].x_advance, 525)

    var b2 = UnicodeBuffer()
    b2.add(cp("y"), 0)
    b2.set_pre_context_codepoints([UInt32(ord("x")), UInt32(ord("a"))])
    b2.set_post_context_codepoints([UInt32(ord("z"))])
    var g_cp = shape_buf(sfnt, t("latn"), Direction.Ltr, None, List[Feature](), b2^)
    assert_equal(g_cp.glyph_infos()[0].glyph_id, 5)

    var b3 = UnicodeBuffer()
    b3.add(cp("y"), 0)
    var g_no = shape_buf(sfnt, t("latn"), Direction.Ltr, None, List[Feature](), b3^)
    assert_equal(g_no.glyph_infos()[0].glyph_id, 2)
    # (the upstream Arabic joining assertion, medi form 13, needs the complex Arabic shaper: step 42)


def rect_glyph(x0: Int, y0: Int, x1: Int, y1: Int) -> List[UInt8]:
    var g = List[UInt8]()
    pu16(g, 1)
    pu16(g, x0 & 0xFFFF)
    pu16(g, y0 & 0xFFFF)
    pu16(g, x1 & 0xFFFF)
    pu16(g, y1 & 0xFFFF)
    pu16(g, 3)
    pu16(g, 0)
    g.append(1)
    g.append(1)
    g.append(1)
    g.append(1)
    for dx in [x0, x1 - x0, 0, x0 - x1]:
        pu16(g, dx & 0xFFFF)
    for dy in [y0, 0, y1 - y0, 0]:
        pu16(g, dy & 0xFFFF)
    if len(g) % 2 != 0:
        g.append(0)
    return g^


def gids_of(g: GlyphBuffer) -> List[UInt32]:
    var out = List[UInt32]()
    for i in g.glyph_infos():
        out.append(i.glyph_id)
    return out^


def test_ranged_features_fractions_defaults_fallback_and_reuse() raises:
    var defaults = default_features()
    for name in ["abvm", "blwm", "curs", "dist", "rand", "rvrn"]:
        var found = False
        for d in defaults:
            if d == tag_s(String(name)):
                found = True
        assert_true(found)
    var lookups = List[List[UInt8]]()
    lookups.append(build_lookup(1, one(gsub_single2([1], [5]))))
    lookups.append(build_lookup(1, one(gsub_single2([2], [6]))))
    lookups.append(build_lookup(1, one(gsub_single2([3], [7]))))
    lookups.append(build_lookup(1, one(gsub_single2([2], [8]))))
    var gsub = build_layout_langs(
        t("DFLT"), [0, 1, 2, 3], List[Tag](), List[List[Int]](),
        tl("smcp|numr|frac|dnom"), [[0], [1], [2], [3]], lookups,
    )
    var g_base = rect_glyph(0, 0, 400, 500)
    var g_mark = rect_glyph(0, 100, 100, 200)
    var glyf = List[UInt8]()
    var loca = List[UInt8]()
    pu16(loca, 0)
    pu16(loca, len(glyf) // 2)
    app(glyf, g_base)
    pu16(loca, len(glyf) // 2)
    pu16(loca, len(glyf) // 2)
    pu16(loca, len(glyf) // 2)
    app(glyf, g_mark)
    for _ in range(5, 11):
        pu16(loca, len(glyf) // 2)
    var tb = base_tables(
        10, [ord("a"), ord("1"), 0x2044, 0x0301], [1, 2, 3, 4], [0, 500, 500, 300, 250, 500, 500, 300, 500, 500],
    )
    tb.push(t("GSUB"), gsub^)
    tb.push(t("glyf"), glyf^)
    tb.push(t("loca"), loca^)
    var sfnt = tb.build()

    # Ranged `smcp` applies only on clusters 1..3.
    var ranged = List[Feature]()
    ranged.append(Feature.with_range(t("smcp"), 1, 1, 3))
    var b = UnicodeBuffer()
    b.set_cluster_level(BufferClusterLevel.MonotoneCharacters)
    for i in range(4):
        b.add(cp("a"), UInt32(i))
    var g_r = shape_buf(sfnt, t("latn"), Direction.Ltr, None, ranged, b^)
    var r = gids_of(g_r)
    assert_equal(len(r), 4)
    assert_equal(r[0], 1)
    assert_equal(r[1], 5)
    assert_equal(r[2], 5)
    assert_equal(r[3], 1)

    # Auto U+2044 fraction masking.
    var bf = UnicodeBuffer()
    bf.push_str("1\u2044" + "1 1")
    var g_f = gids_of(shape_buf(sfnt, t("latn"), Direction.Ltr, None, List[Feature](), bf^))
    assert_equal(g_f[0], 6)
    assert_equal(g_f[1], 7)
    assert_equal(g_f[2], 8)
    assert_equal(g_f[4], 2)

    # MonotoneCharacters keeps distinct mark cluster; fallback zeroes advance and lifts mark.
    var bm = UnicodeBuffer()
    bm.set_cluster_level(BufferClusterLevel.MonotoneCharacters)
    bm.add(cp("a"), 0)
    bm.add(UInt32(0x0301), 1)
    var g_mc = shape_buf(sfnt, t("latn"), Direction.Ltr, None, List[Feature](), bm^)
    assert_equal(g_mc.glyph_infos()[0].cluster, 0)
    assert_equal(g_mc.glyph_infos()[1].cluster, 1)
    assert_equal(g_mc.glyph_positions()[1].x_advance, 0)
    assert_true(g_mc.glyph_positions()[1].y_offset > 0)

    # MonotoneGraphemes merges the combining mark's cluster into the base.
    var bg = UnicodeBuffer()
    bg.set_cluster_level(BufferClusterLevel.MonotoneGraphemes)
    bg.add(cp("a"), 0)
    bg.add(UInt32(0x0301), 1)
    var g_mg = shape_buf(sfnt, t("latn"), Direction.Ltr, None, List[Feature](), bg^)
    assert_equal(g_mg.glyph_infos()[1].cluster, 0)

    # Warm buffer reuse keeps capacities (the Rust test also compares pointers).
    var font = FontRef(sfnt.copy())
    var data = ShaperData(font)
    var shaper = Shaper(font^, data^, Optional[ShaperInstance](ShaperInstance.from_coords([0])))
    var ubuf = UnicodeBuffer()
    ubuf.reserve(64)
    for _ in range(32):
        ubuf.add(cp("a"), 0)
    ubuf.set_script(t("latn"))
    var gb_warm = shaper.shape(ubuf^, ShapeOptions())
    assert_equal(gb_warm.len(), 32)
    var info_cap = gb_warm.info_capacity()
    var pos_cap = gb_warm.position_capacity()
    var ubuf2 = gb_warm.clear()
    ubuf2.set_script(t("latn"))
    ubuf2.add(cp("a"), 0)
    ubuf2.add(cp("1"), 1)
    var gb_next = shaper.shape(ubuf2^, ShapeOptions())
    assert_equal(gb_next.len(), 2)
    assert_equal(gb_next.info_capacity(), info_cap)
    assert_equal(gb_next.position_capacity(), pos_cap)


def test_ranged_plan_semantics() raises:
    # slots: default value first, then every feature value once; bits start at 3
    var feats = List[Feature]()
    feats.append(Feature.with_range(t("liga"), 0, 2, 5))
    feats.append(Feature.with_range(t("ss01"), 2, 0, 3))
    feats.append(Feature.with_range(t("ss01"), 1, 3, 6))
    feats.append(Feature.on(t("kern")))
    var plan = RangedPlan(feats, False, True)
    assert_true(plan.is_ranged_tag(t("liga")))
    assert_true(plan.is_ranged_tag(t("ss01")))
    assert_false(plan.is_ranged_tag(t("kern")))
    assert_true(plan.has_ranged())
    assert_equal(len(plan.slots), 3)  # liga:1 (default), ss01:2, ss01:1
    assert_equal(plan.slots[0].bit, 1 << 3)
    assert_true(plan.covers_ranged(feats))
    var more = feats.copy()
    more.append(Feature.with_range(t("dlig"), 1, 0, 2))
    assert_false(plan.covers_ranged(more))
    assert_true(is_tag_enabled_at(True, t("liga"), feats, 1))
    assert_false(is_tag_enabled_at(True, t("liga"), feats, 3))
    assert_true(is_tag_enabled_at(False, t("kern"), feats, 100))
    var settings = List[FeatureSetting]()
    settings.append(FeatureSetting(t("kern"), 1))
    assert_true(globals_match(settings, feats))
    assert_equal(Feature.with_range(t("a   "), 1, 0, USIZE_MAX).is_global(), True)


def test_outer_context_order_and_invalid_scalars() raises:
    var cps = List[Int]()
    var gids = List[Int]()
    var k = 0
    for c in "abcdefg12345":
        cps.append(ord(c))
        gids.append(k + 1)
        k += 1
    var tb = base_tables(16, cps, gids, List[Int]())
    var font = FontRef(tb.build())
    var cmap = font.cmap()
    # pre is nearest-first ("gfedcba" retains the nearest 5: g f e d c), logical order c d e f g
    var pre = UnicodeBuffer()
    pre.set_pre_context("abcdefg")
    var post = UnicodeBuffer()
    post.set_post_context("1234567")
    assert_equal(len(pre.pre_context), 5)
    var ctx = build_outer_context(pre.pre_context, post.post_context, cmap, False)
    var want_pre = [3, 4, 5, 6, 7]
    var want_post = [8, 9, 10, 11, 12]
    for i in range(5):
        assert_equal(Int(ctx.pre[i]), want_pre[i])
        assert_equal(Int(ctx.post[i]), want_post[i])
    # invalid scalars and unmapped codepoints map to .notdef
    var bad_pre = List[UInt32]()
    bad_pre.append(0xD800)
    bad_pre.append(UInt32(ord("?")))
    var bad_post = List[UInt32]()
    bad_post.append(0x110000)
    var bad = build_outer_context(bad_pre, bad_post, cmap, True)
    assert_equal(len(bad.pre), 2)
    assert_equal(Int(bad.pre[0]), 0)
    assert_equal(Int(bad.pre[1]), 0)
    assert_equal(Int(bad.post[0]), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
