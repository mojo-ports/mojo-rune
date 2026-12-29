# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/regression_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: public-API outputs of the regression_tests.rs cases (non-AAT), compared with the scratch Rust twin in step41/regr_rs."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_font.be import Tag
from rune_font.gpos import Direction, Gpos
from rune_font.lang import Language
from rune_font.sfnt import FontRef
from rune_font.otl import Gdef, GlyphInfo as LayoutGlyph
from rune_font.context import OuterContext
from rune_font.hvar import ItemVariationStore
from rune_font.value import read_anchor, StackEntry
from rune_font.view import View
from rune_font.shape_buffer import ShaperData, ShaperInstance, Shaper, ShapeOptions, UnicodeBuffer, GlyphBuffer
from rune_font.shape_cluster import BufferClusterLevel
from rune_font.shape_ranged import Feature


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




def ints_str(v: List[Int]) -> String:
    var s = String()
    for i in range(len(v)):
        if i > 0:
            s += " "
        s += String(v[i])
    return s


def rect_g(x0: Int, y0: Int, x1: Int, y1: Int) -> List[UInt8]:
    var g = List[UInt8]()
    for v in [1, x0, y0, x1, y1]:
        pu16(g, v)
    pu16(g, 3)
    pu16(g, 0)
    for _ in range(4):
        g.append(1)
    for dx in [x0, x1 - x0, 0, x0 - x1]:
        pu16(g, dx)
    for dy in [y0, 0, y1 - y0, 0]:
        pu16(g, dy)
    return g^


def hvar_table() -> List[UInt8]:
    var h = List[UInt8]()
    pu16(h, 1)
    pu16(h, 0)
    for v in [20, 0, 0, 0]:
        pu32(h, v)
    pu16(h, 1)
    pu32(h, 12)
    pu16(h, 1)
    pu32(h, 22)
    pu16(h, 1)
    pu16(h, 1)
    for v in [0, 16384, 16384]:
        pu16(h, v)
    for v in [6, 1, 1, 0]:
        pu16(h, v)
    for d in [0, -1, 0, 0, 0, -1]:
        pu16(h, d)
    return h^


def gids_of_slots(g: GlyphBuffer) -> List[Int]:
    var out = List[Int]()
    for i in g.glyph_infos():
        out.append(Int(i.glyph_id))
    return out^


def clusters_of(g: GlyphBuffer) -> List[Int]:
    var out = List[Int]()
    for i in g.glyph_infos():
        out.append(Int(i.cluster))
    return out^


def sfnt_fixture() raises -> List[UInt8]:
    # GSUB: type 2 deletion of gid 2 (lookup 0), single substitutions for ccmp/smcp/numr/frac/dnom.
    var c2 = cov1([2])
    var del_sub = List[UInt8]()
    for v in [1, 8, 1, 8 + len(c2)]:
        pu16(del_sub, v)
    app(del_sub, c2)
    pu16(del_sub, 0)
    var lookups = List[List[UInt8]]()
    lookups.append(build_lookup(2, one(del_sub^)))
    lookups.append(build_lookup(1, one(gsub_single2([1], [5]))))
    lookups.append(build_lookup(1, one(gsub_single2([3], [6]))))
    lookups.append(build_lookup(1, one(gsub_single2([4], [7]))))
    lookups.append(build_lookup(1, one(gsub_single2([3], [8]))))
    var gsub = build_layout_langs(
        t("DFLT"), [0, 1, 2, 3, 4], List[Tag](), List[List[Int]](),
        tl("ccmp|smcp|numr|frac|dnom"), [[0], [1], [2], [3], [4]], lookups,
    )
    var glyf = List[UInt8]()
    var loca = List[UInt8]()
    pu16(loca, 0)
    pu16(loca, 0)
    app(glyf, rect_g(0, 0, 400, 500))
    for _ in range(2, 10):
        pu16(loca, len(glyf) // 2)
    app(glyf, rect_g(0, 100, 100, 200))
    pu16(loca, len(glyf) // 2)
    var kern = List[UInt8]()
    for v in [0, 1, 0, 20, 1, 1, 0, 0, 0, 1, 1]:
        pu16(kern, v)
    pu16(kern, -30)
    var cps: List[Int] = [0x61, 0x62, 0x31, 0x2044, 0x0650, 0x05B0]
    var gids: List[Int] = [1, 2, 3, 4, 9, 9]
    var adv = List[Int]()
    for _ in range(10):
        adv.append(500)
    var tb = base_tables(10, cps, gids, adv)
    tb.push(t("GSUB"), gsub^)
    tb.push(t("HVAR"), hvar_table())
    tb.push(t("glyf"), glyf^)
    tb.push(t("loca"), loca^)
    tb.push(t("kern"), kern^)
    return tb.build()


def test_review_regressions_deletion_hvar_fractions_fallback_and_cache() raises:
    var sfnt = sfnt_fixture()
    # Middle deletion merges backward ([0, 2]); leading deletion merges forward ([0, 2]).
    var b1 = UnicodeBuffer()
    b1.set_cluster_level(BufferClusterLevel.MonotoneCharacters)
    b1.add(0x61, 0)
    b1.add(0x62, 1)
    b1.add(0x61, 2)
    var g_del = shape_buf(sfnt, t("latn"), Direction.Ltr, Optional[String](), List[Feature](), b1^)
    assert_equal(ints_str(clusters_of(g_del)), "0 2")
    var b2 = UnicodeBuffer()
    b2.set_cluster_level(BufferClusterLevel.MonotoneCharacters)
    b2.add(0x62, 0)
    b2.add(0x61, 1)
    b2.add(0x61, 2)
    var g_del0 = shape_buf(sfnt, t("latn"), Direction.Ltr, Optional[String](), List[Feature](), b2^)
    assert_equal(ints_str(clusters_of(g_del0)), "0 2")

    # One-sided fraction slash stays unmasked; RTL Arabic swaps numr/dnom in logical order.
    var b3 = UnicodeBuffer()
    b3.push_str("1\u2044a")
    var g_one = shape_buf(sfnt, t("latn"), Direction.Ltr, Optional[String](), List[Feature](), b3^)
    assert_equal(ints_str(gids_of_slots(g_one)), "3 4 1")
    var b4 = UnicodeBuffer()
    b4.add(0x31, 0)
    b4.add(0x2044, 1)
    b4.add(0x31, 2)
    var g_rtl = shape_buf(sfnt, t("arab"), Direction.Rtl, Optional[String](), List[Feature](), b4^)
    var rtl_pairs = List[Int]()
    for i in g_rtl.glyph_infos():
        rtl_pairs.append(Int(i.glyph_id))
        rtl_pairs.append(Int(i.cluster))
    assert_equal(ints_str(rtl_pairs), "6 2 7 1 8 0")

    # Arabic kasra (CCC 32) and Hebrew sheva (CCC 10) go below the base.
    for mk in [0x0650, 0x05B0]:
        var b5 = UnicodeBuffer()
        b5.add(0x61, 0)
        b5.add(UInt32(mk), 1)
        var g = shape_buf(sfnt, t("latn"), Direction.Ltr, Optional[String](), List[Feature](), b5^)
        assert_true(g.glyph_positions()[1].y_offset < 0)

    # Ranged legacy kern disabled on 2..4 leaves pair (2, 3) unkerned.
    var b6 = UnicodeBuffer()
    for i in range(4):
        b6.add(0x61, UInt32(i))
    var kf = List[Feature]()
    kf.append(Feature.with_range(t("kern"), 0, 2, 4))
    var g_k = shape_buf(sfnt, t("latn"), Direction.Ltr, Optional[String](), kf, b6^)
    assert_equal(Int(g_k.glyph_positions()[0].x_advance), 470)
    assert_equal(Int(g_k.glyph_positions()[2].x_advance), 500)

    # HVAR rounding (0.5 -> -0.5 rounds to -1) + cached plan invalidation on per-call global feature override.
    var font = FontRef(sfnt.copy())
    var data = ShaperData(font)
    var coords = List[Int16]()
    coords.append(8192)  # F2Dot14 0.5
    var shaper = Shaper(font^, data^, Optional[ShaperInstance](ShaperInstance.from_coords(coords)))
    var pb = UnicodeBuffer()
    pb.set_direction(Direction.Ltr)
    pb.set_script(t("latn"))
    var cached = shaper.make_plan(pb, List[Feature]())
    var ubuf = UnicodeBuffer()
    ubuf.add(0x61, 0)
    var out = shaper.shape_with_plan(ubuf^, cached, ShapeOptions([Feature.on(t("smcp"))]))
    assert_equal(Int(out.glyph_infos()[0].glyph_id), 5)
    assert_equal(Int(out.glyph_positions()[0].x_advance), 499)


def build_ctx_sub(rule_words: List[Int], miss_len: Int) -> List[UInt8]:
    var sub = List[UInt8]()
    for v in [1, 8, 1, 14]:
        pu16(sub, v)
    app(sub, cov1([1]))
    pu16(sub, 9)  # 8 non-matching rules + 1 matching rule
    for _ in range(8):
        pu16(sub, 20)
    pu16(sub, 20 + miss_len)
    for v in rule_words:
        pu16(sub, v)
    return sub^


def run_gpos_budget(raw: List[UInt8], lookup_idx: UInt16, initial: Int) raises -> Tuple[Int, Float32]:
    var gpos = Gpos(raw.copy())
    var glyphs = List[LayoutGlyph]()
    glyphs.append(LayoutGlyph(1, 0))
    glyphs.append(LayoutGlyph(2, 0))
    var stack = List[StackEntry]()
    var budget = initial
    var prev = List[UInt32]()
    prev.append(0xFFFFFFFF)
    prev.append(0)
    gpos.apply_lookup(
        lookup_idx, UInt32(0), UInt64(0), Direction.Ltr, Optional[Gdef](), OuterContext(),
        Optional[ItemVariationStore](), List[Int16](), prev, glyphs, stack, budget,
    )
    return (budget, glyphs[0].x_offset)


def test_gpos_context_and_chain_context_charge_shared_budget() raises:
    var single = List[UInt8]()
    for v in [1, 8, 1, 42]:
        pu16(single, v)
    app(single, cov1([1]))
    var ctx_sub = build_ctx_sub([2, 1, 99, 0, 0, 2, 1, 2, 0, 0], 10)
    var chain_sub = build_ctx_sub([0, 2, 99, 0, 1, 0, 0, 0, 2, 2, 0, 1, 0, 0], 14)
    var lookups = List[List[UInt8]]()
    lookups.append(build_lookup(1, one(single^)))
    lookups.append(build_lookup(7, one(ctx_sub^)))
    lookups.append(build_lookup(8, one(chain_sub^)))
    var raw = build_layout_langs(
        t("DFLT"), [0], List[Tag](), List[List[Int]](), tl("kern"), [[1, 2]], lookups,
    )
    for lookup_idx in [1, 2]:
        # 1 subtable charge + 4 rule probes exhaust budget=5 before the 9th rule matches.
        var r1 = run_gpos_budget(raw, UInt16(lookup_idx), 5)
        assert_equal(r1[0], 0)
        assert_equal(r1[1], Float32(0.0))
        # 1 subtable + 9 rule probes + 1 sequence record + 1 inner single lookup = 12.
        var r2 = run_gpos_budget(raw, UInt16(lookup_idx), 20)
        assert_equal(r2[0], 8)
        assert_equal(r2[1], Float32(42.0))


def at_two(words: List[Int], trim: Int) -> List[UInt8]:
    var buf = List[UInt8]()
    buf.append(0)
    buf.append(0)
    for w in words:
        pu16(buf, w)
    for _ in range(trim):
        _ = buf.pop()
    return buf^


def anchor_at(buf: List[UInt8], offset: Int) -> Optional[Tuple[Float32, Float32]]:
    return read_anchor(buf, View.whole(buf), UInt16(offset), Optional[ItemVariationStore](), List[Int16]())


def assert_anchor_eq(r: Optional[Tuple[Float32, Float32]], x: Float32, y: Float32) raises:
    assert_true(Bool(r))
    var v = r.value()
    assert_equal(v[0], x)
    assert_equal(v[1], y)


def test_read_anchor_rejects_truncated_format2_and_format3() raises:
    var f1: List[Int] = [1, 10, -20]
    assert_false(Bool(anchor_at(at_two(f1, 0), 0)))
    assert_false(Bool(anchor_at(at_two(f1, 1), 2)))
    assert_anchor_eq(anchor_at(at_two(f1, 0), 2), 10.0, -20.0)
    var f2: List[Int] = [2, 10, -20, 3]
    for trim in [2, 1]:
        assert_false(Bool(anchor_at(at_two(f2, trim), 2)))
    assert_anchor_eq(anchor_at(at_two(f2, 0), 2), 10.0, -20.0)
    var f3: List[Int] = [3, 10, -20, 0, 0]
    for trim in [4, 3, 2, 1]:
        assert_false(Bool(anchor_at(at_two(f3, trim), 2)))
    assert_anchor_eq(anchor_at(at_two(f3, 0), 2), 10.0, -20.0)
    assert_false(Bool(anchor_at(at_two([4, 10, 20, 0, 0], 0), 2)))



def main() raises:
    var sfnt = sfnt_fixture()
    var b1 = UnicodeBuffer()
    b1.set_cluster_level(BufferClusterLevel.MonotoneCharacters)
    b1.add(0x61, 0)
    b1.add(0x62, 1)
    b1.add(0x61, 2)
    var g_del = shape_buf(sfnt, t("latn"), Direction.Ltr, Optional[String](), List[Feature](), b1^)
    print("del_clusters " + ints_str(clusters_of(g_del)))
    var b2 = UnicodeBuffer()
    b2.set_cluster_level(BufferClusterLevel.MonotoneCharacters)
    b2.add(0x62, 0)
    b2.add(0x61, 1)
    b2.add(0x61, 2)
    var g_del0 = shape_buf(sfnt, t("latn"), Direction.Ltr, Optional[String](), List[Feature](), b2^)
    print("del0_clusters " + ints_str(clusters_of(g_del0)))
    var b3 = UnicodeBuffer()
    b3.push_str("1\u2044a")
    var g_one = shape_buf(sfnt, t("latn"), Direction.Ltr, Optional[String](), List[Feature](), b3^)
    print("one_gids " + ints_str(gids_of_slots(g_one)))
    var b4 = UnicodeBuffer()
    b4.add(0x31, 0)
    b4.add(0x2044, 1)
    b4.add(0x31, 2)
    var g_rtl = shape_buf(sfnt, t("arab"), Direction.Rtl, Optional[String](), List[Feature](), b4^)
    var rtl_pairs = List[Int]()
    for i in g_rtl.glyph_infos():
        rtl_pairs.append(Int(i.glyph_id))
        rtl_pairs.append(Int(i.cluster))
    print("rtl_gid_cluster " + ints_str(rtl_pairs))
    var names = ["kasra", "sheva"]
    for k in range(2):
        var mk = 0x0650 if k == 0 else 0x05B0
        var b5 = UnicodeBuffer()
        b5.add(0x61, 0)
        b5.add(UInt32(mk), 1)
        var g = shape_buf(sfnt, t("latn"), Direction.Ltr, Optional[String](), List[Feature](), b5^)
        print(names[k] + "_mark_yoff " + String(Int(g.glyph_positions()[1].y_offset)))
    var b6 = UnicodeBuffer()
    for i in range(4):
        b6.add(0x61, UInt32(i))
    var kf = List[Feature]()
    kf.append(Feature.with_range(t("kern"), 0, 2, 4))
    var g_k = shape_buf(sfnt, t("latn"), Direction.Ltr, Optional[String](), kf, b6^)
    print("kern_adv " + String(Int(g_k.glyph_positions()[0].x_advance)) + " " + String(Int(g_k.glyph_positions()[2].x_advance)))
    var font = FontRef(sfnt.copy())
    var data = ShaperData(font)
    var coords = List[Int16]()
    coords.append(8192)
    var shaper = Shaper(font^, data^, Optional[ShaperInstance](ShaperInstance.from_coords(coords)))
    var pb = UnicodeBuffer()
    pb.set_direction(Direction.Ltr)
    pb.set_script(t("latn"))
    var cached = shaper.make_plan(pb, List[Feature]())
    var ubuf = UnicodeBuffer()
    ubuf.add(0x61, 0)
    var out = shaper.shape_with_plan(ubuf^, cached, ShapeOptions([Feature.on(t("smcp"))]))
    print("cached_gid_adv " + String(Int(out.glyph_infos()[0].glyph_id)) + " " + String(Int(out.glyph_positions()[0].x_advance)))
