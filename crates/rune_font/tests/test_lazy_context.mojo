# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/lazy_context_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Deviations: the Rust lazy context (cmap lookups on demand) is not ported; the context is decoded eagerly (accepted deviation,
# ROADMAP step 41). The Rust asserts on decode counters (char_decodes, mapped_codepoints, is_pre_decoded, pre/post_gids,
# lazy-vs-eager equality, OuterContext handle size) are dropped: they describe the lazy internals. The slot assertions
# (gid, cluster, x_advance, x_offset) are kept, through the public shaper API (set_pre_context / set_post_context).
# The Arabic and USE joining cases (joining_shapers_read_chars_without_mapping_glyphs) need the complex shapers: step 42.
"""Context lookups through the public shaper: backtrack and lookahead across run boundaries, MAX_CONTEXT_CODEPOINTS (5),
skip-marks with outer marks, nested chain and reverse chain, RTL mirroring with context."""
from std.testing import assert_equal, TestSuite
from rune_font.be import Tag
from rune_font.gpos import Direction
from rune_font.sfnt import FontRef
from rune_font.shape_buffer import ShapeOptions, UnicodeBuffer, GlyphBuffer, Shaper, ShaperData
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


def t(s: StringLiteral) -> Tag:
    return Tag.new(s)


def ptag(mut o: List[UInt8], tg: Tag):
    pu32(o, Int(tg.to_u32()))


def build_sfnt(var tags: List[Tag], var blobs: List[List[UInt8]]) -> List[UInt8]:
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


def base_tables(num_glyphs: Int, cmap_cps: List[Int], cmap_gids: List[Int]) -> Tables:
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
    for _ in range(num_glyphs):
        pu16(hmtx, 500)
        pu16(hmtx, 0)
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


def one(var s: List[UInt8]) -> List[List[UInt8]]:
    var v = List[List[UInt8]]()
    v.append(s^)
    return v^


def lk(ltype: Int, flag: Int, subs: List[List[UInt8]]) -> List[UInt8]:
    """Lookup table with `subs` subtables (Rust `build_lookup_flagged`)."""
    var o = List[UInt8]()
    pu16(o, ltype)
    pu16(o, flag)
    pu16(o, len(subs))
    var off = 6 + len(subs) * 2
    for s in subs:
        pu16(o, off)
        off += len(s)
    for s in subs:
        app(o, s)
    return o^


def single2(from_g: List[Int], to_g: List[Int]) -> List[UInt8]:
    var c = cov1(from_g)
    var o = List[UInt8]()
    pu16(o, 2)
    pu16(o, 6 + len(to_g) * 2)
    pu16(o, len(to_g))
    for g in to_g:
        pu16(o, g)
    app(o, c)
    return o^


def single_pos_x_adv(gid: Int, dx: Int) -> List[UInt8]:
    var o = List[UInt8]()
    pu16(o, 1)
    pu16(o, 8)
    pu16(o, 0x0004)
    pu16(o, dx)
    app(o, cov1([gid]))
    return o^


def chain3(back: List[List[Int]], inp: List[List[Int]], look: List[List[Int]], seq: Int, lookup: Int) -> List[UInt8]:
    """ChainContextSubst/PosFormat3 with one record (Rust `chain_ctx_fmt3`)."""
    var covs = List[List[UInt8]]()
    for g in back:
        covs.append(cov1(g))
    for g in inp:
        covs.append(cov1(g))
    for g in look:
        covs.append(cov1(g))
    var off = 10 + 2 * (len(back) + len(inp) + len(look)) + 4
    var out = List[UInt8]()
    pu16(out, 3)
    pu16(out, len(back))
    for i in range(len(back)):
        pu16(out, off)
        off += len(covs[i])
    pu16(out, len(inp))
    for i in range(len(back), len(back) + len(inp)):
        pu16(out, off)
        off += len(covs[i])
    pu16(out, len(look))
    for i in range(len(back) + len(inp), len(covs)):
        pu16(out, off)
        off += len(covs[i])
    pu16(out, 1)
    pu16(out, seq)
    pu16(out, lookup)
    for c in covs:
        app(out, c)
    return out^


def chain1(first: Int, back: List[Int], look: List[Int], seq: Int, lookup: Int) -> List[UInt8]:
    """ChainContextSubstFormat1 with one chain rule and no input glyphs (Rust `chain_ctx_fmt1_single`)."""
    var cov = cov1([first])
    var out = List[UInt8]()
    pu16(out, 1)
    pu16(out, 8)
    pu16(out, 1)
    pu16(out, 8 + len(cov))
    app(out, cov)
    pu16(out, 1)
    pu16(out, 4)
    pu16(out, len(back))
    for g in back:
        pu16(out, g)
    pu16(out, 1)
    pu16(out, len(look))
    for g in look:
        pu16(out, g)
    pu16(out, 1)
    pu16(out, seq)
    pu16(out, lookup)
    return out^


def reverse_chain1(input: List[Int], back: List[List[Int]], look: List[List[Int]], subst: List[Int]) -> List[UInt8]:
    var covs = List[List[UInt8]]()
    covs.append(cov1(input))
    for g in back:
        covs.append(cov1(g))
    for g in look:
        covs.append(cov1(g))
    var off = 10 + 2 * (len(back) + len(look) + len(subst))
    var out = List[UInt8]()
    pu16(out, 1)
    pu16(out, off)
    off += len(covs[0])
    pu16(out, len(back))
    for i in range(1, 1 + len(back)):
        pu16(out, off)
        off += len(covs[i])
    pu16(out, len(look))
    for i in range(1 + len(back), len(covs)):
        pu16(out, off)
        off += len(covs[i])
    pu16(out, len(subst))
    for g in subst:
        pu16(out, g)
    for c in covs:
        app(out, c)
    return out^


def gdef_class1(start: Int, classes: List[Int]) -> List[UInt8]:
    var out = List[UInt8]()
    for v in [1, 0, 12, 0, 0, 0, 1, start, len(classes)]:
        pu16(out, v)
    for c in classes:
        pu16(out, c)
    return out^


def layout(script: Tag, dflt: List[Int], ftag: Tag, flookups: List[Int], lookups: List[List[UInt8]]) -> List[UInt8]:
    """One feature (`ftag`) on the default LangSys, plus the lookup list."""
    var ftags = List[Tag]()
    ftags.append(ftag)
    var fl = List[List[Int]]()
    fl.append(flookups.copy())
    var empty_tags = List[Tag]()
    var empty_feats = List[List[Int]]()
    return build_layout_langs(script, dflt.copy(), empty_tags, empty_feats, ftags, fl, lookups.copy())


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


def font_simple() -> List[UInt8]:
    """Non-contextual: SingleSubst a -> 10 (lookup 0 under calt)."""
    var ls = one(single2([4], [10]))
    var gsub = layout(t("DFLT"), [0], t("calt"), [0], [lk(1, 0, ls)])
    var tb = base_tables(12, [ord("x"), ord("y"), ord("z"), ord("a")], [1, 2, 3, 4])
    tb.push(t("GSUB"), gsub^)
    return tb.build()


def font_chain() -> List[UInt8]:
    """GSUB y -> 5 when back x and look z (chain format 3); GPOS 5 gets +25 when back x and look z (chain format 3)."""
    var gsub_l = List[List[UInt8]]()
    gsub_l.append(lk(1, 0, one(single2([2], [5]))))
    var b1 = List[List[Int]]()
    b1.append([1])
    var i1 = List[List[Int]]()
    i1.append([2])
    var l1 = List[List[Int]]()
    l1.append([3])
    gsub_l.append(lk(6, 0, one(chain3(b1, i1, l1, 0, 0))))
    var gsub = layout(t("DFLT"), [0], t("calt"), [1], gsub_l)

    var gpos_l = List[List[UInt8]]()
    gpos_l.append(lk(1, 0, one(single_pos_x_adv(5, 25))))
    var b2 = List[List[Int]]()
    b2.append([1])
    var i2 = List[List[Int]]()
    i2.append([5])
    var l2 = List[List[Int]]()
    l2.append([3])
    gpos_l.append(lk(8, 0, one(chain3(b2, i2, l2, 0, 0))))
    var gpos = layout(t("DFLT"), [0], t("kern"), [1], gpos_l)

    var tb = base_tables(8, [ord("x"), ord("y"), ord("z"), ord("a"), ord("w")], [1, 2, 3, 4, 6])
    tb.push(t("GSUB"), gsub^)
    tb.push(t("GPOS"), gpos^)
    return tb.build()


def font_nested() -> List[UInt8]:
    """Chain format 3 applies lookup 1 (chain format 1) on its record; reverse chain replaces r -> 8."""
    var ls = List[List[UInt8]]()
    ls.append(lk(1, 0, one(single2([2], [5]))))
    ls.append(lk(6, 0, one(chain1(2, [1], [3], 0, 0))))
    var b = List[List[Int]]()
    b.append([1])
    var i = List[List[Int]]()
    i.append([2])
    var l = List[List[Int]]()
    l.append([3])
    ls.append(lk(6, 0, one(chain3(b, i, l, 0, 1))))
    var rb = List[List[Int]]()
    rb.append([1])
    var rl = List[List[Int]]()
    rl.append([3])
    ls.append(lk(8, 0, one(reverse_chain1([7], rb, rl, [8]))))
    var gsub = layout(t("DFLT"), [0], t("calt"), [2, 3], ls)
    var tb = base_tables(10, [ord("x"), ord("y"), ord("z"), ord("a"), ord("w"), ord("r")], [1, 2, 3, 4, 6, 7])
    tb.push(t("GSUB"), gsub^)
    return tb.build()


def font_marks() -> List[UInt8]:
    """Acute accent (gid 9, GDEF class 3). Chain format 3 with IGNORE_MARKS (0x0008)."""
    var ls = List[List[UInt8]]()
    ls.append(lk(1, 0, one(single2([2], [5]))))
    var b = List[List[Int]]()
    b.append([1])
    var i = List[List[Int]]()
    i.append([2])
    var l = List[List[Int]]()
    l.append([3])
    ls.append(lk(6, 0x0008, one(chain3(b, i, l, 0, 0))))
    var gsub = layout(t("DFLT"), [0], t("calt"), [1], ls)
    var tb = base_tables(10, [ord("x"), ord("y"), ord("z"), 0x0301], [1, 2, 3, 9])
    tb.push(t("GDEF"), gdef_class1(9, [3]))
    tb.push(t("GSUB"), gsub^)
    return tb.build()


def font_rtl() -> List[UInt8]:
    """Parentheses mirror in RTL; '[' has no mapped ']' so the look-ahead falls back to gid 4."""
    var ls = List[List[UInt8]]()
    ls.append(lk(1, 0, one(single2([3], [6]))))
    var b = List[List[Int]]()
    b.append([2])
    var i = List[List[Int]]()
    i.append([3])
    var l = List[List[Int]]()
    l.append([4])
    ls.append(lk(6, 0, one(chain3(b, i, l, 0, 0))))
    var gsub = layout(t("DFLT"), [0], t("calt"), [1], ls)
    var tb = base_tables(8, [ord("("), ord(")"), 0x0628, ord("[")], [1, 2, 3, 4])
    tb.push(t("GSUB"), gsub^)
    return tb.build()


def font_trunc(nback: Int) -> List[UInt8]:
    """Backtrack of `nback` glyphs g,f,e,d,c,(b) before y; with nback 5 it reaches c, the 5th nearest context char."""
    var b = List[List[Int]]()
    for g in [7, 6, 5, 4, 3, 2]:
        if len(b) < nback:
            b.append([g])
    var i = List[List[Int]]()
    i.append([8])
    var empty = List[List[Int]]()
    var ls = List[List[UInt8]]()
    ls.append(lk(6, 0, one(chain3(b, i, empty, 0, 1))))
    ls.append(lk(1, 0, one(single2([8], [11]))))
    var gsub = layout(t("DFLT"), [0], t("calt"), [0], ls)
    var tb = base_tables(12, [ord("a"), ord("b"), ord("c"), ord("d"), ord("e"), ord("f"), ord("g"), ord("y")], [1, 2, 3, 4, 5, 6, 7, 8])
    tb.push(t("GSUB"), gsub^)
    return tb.build()


def add_text(mut b: UnicodeBuffer, s: String):
    var off = 0
    for c in s.codepoints():
        b.add(UInt32(c.to_u32()), UInt32(off))
        off += c.utf8_byte_length()


def shape_case(bytes: List[UInt8], script: Tag, dir: Direction, text: String, pre: String, post: String) raises -> GlyphBuffer:
    var font = FontRef(bytes.copy())
    var data = ShaperData(font)
    var shaper = Shaper(font^, data^)
    var b = UnicodeBuffer()
    b.set_direction(dir)
    b.set_script(script)
    add_text(b, text)
    b.set_pre_context(pre)
    b.set_post_context(post)
    var plan = shaper.make_plan(b, List[Feature]())
    return shaper.shape_with_plan(b^, plan, ShapeOptions(List[Feature]()))


def slots(g: GlyphBuffer) -> String:
    """`gid,cluster,x_advance,x_offset` per glyph, space separated."""
    var out = String("")
    var infos = g.glyph_infos()
    var poss = g.glyph_positions()
    for i in range(len(infos)):
        if i > 0:
            out += " "
        out += String(infos[i].glyph_id) + "," + String(infos[i].cluster) + ","
        out += String(poss[i].x_advance) + "," + String(poss[i].x_offset)
    return out^


def gids(g: GlyphBuffer) -> String:
    var out = String("")
    var infos = g.glyph_infos()
    for i in range(len(infos)):
        if i > 0:
            out += " "
        out += String(infos[i].glyph_id)
    return out^


def test_simple_context_free_lookup() raises:
    var f = font_simple()
    var g = shape_case(f, t("latn"), Direction.Ltr, "a", "", "")
    assert_equal(slots(g), "10,0,500,0")


def test_skip_neighbor_lookup_inside_and_across_run() raises:
    var f = font_chain()
    # Satisfied completely inside the run.
    assert_equal(slots(shape_case(f, t("latn"), Direction.Ltr, "xyz", "ax", "zw")), "1,0,500,0 5,1,525,0 3,2,500,0")
    # Mismatched inside the run.
    assert_equal(slots(shape_case(f, t("latn"), Direction.Ltr, "ayz", "ax", "zw")), "4,0,500,0 2,1,500,0 3,2,500,0")
    # Only backtrack leaves the run.
    assert_equal(slots(shape_case(f, t("latn"), Direction.Ltr, "yz", "ax", "zw")), "5,0,525,0 3,1,500,0")
    # Only lookahead leaves the run.
    assert_equal(slots(shape_case(f, t("latn"), Direction.Ltr, "xy", "ax", "zw")), "1,0,500,0 5,1,525,0")
    # Both sides leave the run.
    assert_equal(slots(shape_case(f, t("latn"), Direction.Ltr, "y", "ax", "zw")), "5,0,525,0")
    # Empty pre fails backtrack.
    assert_equal(slots(shape_case(f, t("latn"), Direction.Ltr, "y", "", "zw")), "2,0,500,0")


def test_nested_chain_format1_and_reverse_chain() raises:
    var f = font_nested()
    assert_equal(slots(shape_case(f, t("latn"), Direction.Ltr, "y", "ax", "zw")), "5,0,500,0")
    assert_equal(slots(shape_case(f, t("latn"), Direction.Ltr, "xyz", "ax", "zw")), "1,0,500,0 5,1,500,0 3,2,500,0")
    assert_equal(slots(shape_case(f, t("latn"), Direction.Ltr, "r", "ax", "zw")), "8,0,500,0")
    assert_equal(slots(shape_case(f, t("latn"), Direction.Ltr, "xrz", "ax", "zw")), "1,0,500,0 8,1,500,0 3,2,500,0")
    assert_equal(slots(shape_case(f, t("latn"), Direction.Ltr, "r", "ax", "ww")), "7,0,500,0")


def test_mark_filtering_across_boundaries() raises:
    var f = font_marks()
    # Skipping marks reaches pre and post across outer marks.
    var crossed = shape_case(f, t("latn"), Direction.Ltr, "\u0301y\u0301", "x\u0301", "\u0301z")
    assert_equal(gids(crossed), "9 5 9")
    # Skipping marks inside the run avoids the neighbours.
    var inside = shape_case(f, t("latn"), Direction.Ltr, "x\u0301y\u0301z", "x", "z")
    assert_equal(gids(inside), "1 9 5 9 3")


def test_rtl_mirroring_with_context() raises:
    var f = font_rtl()
    var rtl = shape_case(f, t("arab"), Direction.Rtl, "\u0628", "(", "[")
    assert_equal(gids(rtl), "6")
    var ltr = shape_case(f, t("latn"), Direction.Ltr, "\u0628", "(", "[")
    assert_equal(gids(ltr), "3")


def test_max_context_codepoints_is_five() raises:
    # Pre "abcdefg": only the nearest five (g,f,e,d,c) are visible, so a five-glyph backtrack matches ...
    var f5 = font_trunc(5)
    assert_equal(slots(shape_case(f5, t("latn"), Direction.Ltr, "y", "abcdefg", "")), "11,0,500,0")
    # ... and a six-glyph backtrack (needs b as well) does not.
    var f6 = font_trunc(6)
    assert_equal(slots(shape_case(f6, t("latn"), Direction.Ltr, "y", "abcdefg", "")), "8,0,500,0")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
