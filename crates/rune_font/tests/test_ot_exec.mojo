# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/{gsub,gpos,context,layout,value}.rs (tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from std.memory import bitcast
from rune_font.be import *
from rune_font.otl import *
from rune_font.gsub import *
from rune_font.gpos import *
from rune_font.context import *
from rune_font.value import resolve_attachments
from rune_font.mvar import Mvar, HASC
from rune_font.post_names import *
from rune_font.ot_cases import OtCase, ot_cases


def unhex(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    var b = s.as_bytes()
    var i = 0
    while i + 1 < len(b):
        out.append(UInt8(_nib(b[i]) * 16 + _nib(b[i + 1])))
        i += 2
    return out^


def _nib(c: UInt8) -> Int:
    if c >= 48 and c <= 57:
        return Int(c) - 48
    return Int(c) - 87


def csv_ints(s: String) raises -> List[Int]:
    var out = List[Int]()
    if s == "-" or s.byte_length() == 0:
        return out^
    for p in s.split(","):
        out.append(Int(p))
    return out^


def hex8(f: Float32) -> String:
    var v = UInt64(bitcast[DType.uint32](f))
    var digits = "0123456789abcdef"
    var s = String("")
    for i in range(8):
        s += digits[byte=Int((v >> UInt64(28 - 4 * i)) & 0xF)]
    return s


def run_case(c: OtCase) raises -> String:
    var glyphs = List[GlyphInfo]()
    var gids = csv_ints(c.gids)
    for i in range(len(gids)):
        var g = GlyphInfo(UInt16(gids[i]), UInt32(i))
        g.allow_rtlm = True
        glyphs.append(g)
    var gdef = Optional[Gdef]()
    if c.gdef != "-":
        gdef = Optional[Gdef](Gdef(unhex(c.gdef)))
    var ivs = Optional[ItemVariationStore]()
    var out = String("")
    var budget = c.budget
    var gerr = String("")
    if c.gsub != "-":
        var gsub = Gsub(unhex(c.gsub))
        var env = SubEnv(glyphs^, c.maxlen, budget)
        for li in csv_ints(c.gl):
            if len(env.glyphs) == 0 or env.budget == 0:
                break
            try:
                _ = gsub.apply_lookup(UInt16(li), UInt32(c.alt), False, 0, 0, gdef, env)
            except:
                gerr = "E"
                break
        glyphs = env.glyphs.copy()
        budget = env.budget
    out += "G" + gerr
    for k in range(len(glyphs)):
        var g = glyphs[k]
        out += " " + String(g.gid) + "." + String(g.cluster) + "." + String(g.lig_id) + "." + String(g.lig_comp) + "." + String(g.lig_num_comps)
    if c.gpos != "-":
        var gpos = Gpos(unhex(c.gpos))
        for k in range(len(glyphs)):
            glyphs[k].x_advance = Float32(((Int(glyphs[k].gid) % 7) + 5) * 100)
        var entries = List[LookupEntry]()
        for li in csv_ints(c.pl):
            entries.append(LookupEntry(UInt16(li), 1, False, 0, 0, 0))
        var b2 = 65536
        if c.budget != 65536:
            b2 = budget
        var dir = Direction.Rtl if c.rtl else Direction.Ltr
        gpos.run_lookups(entries, dir, gdef, OuterContext(), ivs, List[Int16](), glyphs, b2)
        resolve_attachments(glyphs, c.rtl)
        out += "\nP"
        for k in range(len(glyphs)):
            var g = glyphs[k]
            out += " " + String(g.gid) + ":" + hex8(g.x_advance) + "," + hex8(g.y_advance) + "," + hex8(g.x_offset) + "," + hex8(g.y_offset)
    return out


def test_synthetic_gsub_gpos_cases_match_upstream() raises:
    var cases = ot_cases()
    assert_true(len(cases) >= 50)
    for i in range(len(cases)):
        var got = run_case(cases[i])
        if got != cases[i].expected:
            print("MISMATCH", cases[i].name)
            print("  want:", cases[i].expected)
            print("  got: ", got)
        assert_equal(got, cases[i].expected)


def tb(s: String) -> List[UInt8]:
    var o = List[UInt8]()
    for b in s.as_bytes():
        o.append(b)
    return o^


def b32(v: Int) -> List[UInt8]:
    return b16((v >> 16) & 0xFFFF) + b16(v & 0xFFFF)


def b16(v: Int) -> List[UInt8]:
    var o = List[UInt8]()
    o.append(UInt8((v >> 8) & 0xFF))
    o.append(UInt8(v & 0xFF))
    return o^


def test_feature_variations_collect_lookups() raises:
    # GSUB 1.1 with three FeatureVariations records (see upstream layout.rs `collect_lookups`);
    # expected index/lookup lists produced by the Rust crate.
    var gsub = unhex(
        "00010001000e0024003e00000058000144464c540008000400000000ffff00020000000100026c696761000e63616c74001400000001000000000001000100030008000e0014000100000000000100000000000100000000000100000000000300000020000000480000002e0000005a000000000000006e000100000006000100002000400000020000000a0000001200010000c000e000000100010000400000010000000100000000000c00000001000200010000000100010000000c000000020002000000010000000100000000000c0000000200010002"
    )
    var lt = LayoutTable(gsub^, GSUB)
    var feats: List[FeatureSetting] = [FeatureSetting(Tag.new("liga"), 1), FeatureSetting(Tag.new("calt"), 1)]
    var sets = List[List[Int16]]()
    sets.append(List[Int16]())
    sets.append([0])
    sets.append([9830])
    sets.append([16384])
    sets.append([8192, 0])
    sets.append([-11468, 8192])
    sets.append([-11468, -8192])
    sets.append([3276])
    sets.append([-16384, 16384])
    var want_idx: List[Int] = [2, 2, 0, 0, 0, 1, 2, 2, 1]
    var want: List[String] = ["1:1 2:1", "1:1 2:1", "1:1 2:1", "1:1 2:1", "1:1 2:1", "0:1 2:1", "1:1 2:1", "1:1 2:1", "0:1 2:1"]
    for i in range(len(sets)):
        var out = List[LookupEntry]()
        _ = lt.collect_lookups(DFLT, List[Tag](), False, feats, False, None, sets[i], out)
        var s = String("")
        for k in range(len(out)):
            if k > 0:
                s += " "
            s += String(out[k].index) + ":" + String(out[k].value)
        assert_equal(s, want[i])
        var m = lt.matching_feature_variations_index(sets[i])
        assert_true(Bool(m))
        assert_equal(Int(m.value()), want_idx[i])


def build_lang_layout() -> List[UInt8]:
    # ScriptList: dev2 (default LangSys -> feature 0) and DFLT (default LangSys -> feature 1).
    var o = List[UInt8]()
    # header v1.0: scripts@10 features@? lookups@?
    var script_list = List[UInt8]()
    script_list += b16(2)
    script_list += tb("DFLT")
    script_list += b16(2 + 12)
    script_list += tb("dev2")
    script_list += b16(2 + 12 + 12)
    # DFLT script table: defaultLangSys@4 count 0, LangSys: lookupOrder 0, req 0xFFFF, count 1, feature 1
    script_list += b16(4) + b16(0) + b16(0) + b16(0xFFFF) + b16(1) + b16(1)
    # dev2 script table: feature 0
    script_list += b16(4) + b16(0) + b16(0) + b16(0xFFFF) + b16(1) + b16(0)
    var feature_list = List[UInt8]()
    feature_list += b16(2)
    feature_list += tb("liga")
    feature_list += b16(14)
    feature_list += tb("calt")
    feature_list += b16(20)
    feature_list += b16(0) + b16(1) + b16(0)
    feature_list += b16(0) + b16(1) + b16(1)
    var lookup_list = List[UInt8]()
    lookup_list += b16(2) + b16(6) + b16(12)
    lookup_list += b16(1) + b16(0) + b16(0)
    lookup_list += b16(1) + b16(0) + b16(0)
    o += b16(1) + b16(0)
    o += b16(10) + b16(10 + len(script_list)) + b16(10 + len(script_list) + len(feature_list))
    o += script_list.copy()
    o += feature_list.copy()
    o += lookup_list.copy()
    return o^


def test_script_selection_prefers_exact_then_legacy_then_dflt() raises:
    var lt = LayoutTable(build_lang_layout(), GSUB)
    var feats: List[FeatureSetting] = [FeatureSetting(Tag.new("liga"), 1), FeatureSetting(Tag.new("calt"), 1)]
    var out = List[LookupEntry]()
    var none = List[Tag]()
    _ = lt.collect_lookups(Tag.new("dev3"), none, False, feats, False, None, List[Int16](), out)
    assert_equal(len(out), 1)
    assert_equal(Int(out[0].index), 0)  # dev3 -> legacy dev2 -> liga lookup 0
    _ = lt.collect_lookups(Tag.new("latn"), none, False, feats, False, None, List[Int16](), out)
    assert_equal(len(out), 1)
    assert_equal(Int(out[0].index), 1)  # unknown script falls back to DFLT -> calt lookup 1
    _ = lt.collect_lookups(Tag.new("dev2"), none, False, feats, False, None, List[Int16](), out)
    assert_equal(Int(out[0].index), 0)


def test_feature_value_defaults_and_dedup() raises:
    var empty = List[FeatureSetting]()
    assert_equal(Int(resolve_feature_value(Tag.new("liga"), False, False, empty)), 1)
    assert_equal(Int(resolve_feature_value(Tag.new("smcp"), False, False, empty)), 0)
    assert_equal(Int(resolve_feature_value(Tag.new("smcp"), True, False, empty)), 1)
    assert_equal(Int(resolve_feature_value(Tag.new("rtla"), False, True, empty)), 1)
    assert_equal(Int(resolve_feature_value(Tag.new("rtla"), False, False, empty)), 0)
    assert_equal(Int(resolve_feature_value(Tag.new("ltrm"), False, False, empty)), 1)
    var fs: List[FeatureSetting] = [FeatureSetting(Tag.new("liga"), 0), FeatureSetting(Tag.new("liga"), 3)]
    assert_equal(Int(resolve_feature_value(Tag.new("liga"), False, False, fs)), 3)
    var v = List[LookupEntry]()
    v.append(LookupEntry(5, 1, True, 0, 0, 0))
    v.append(LookupEntry(2, 1, True, 0, 0, 0))
    v.append(LookupEntry(5, 1, False, 0, 0, 0))
    v.append(LookupEntry(2, 2, True, 0, 4, 0))
    dedup_lookups(v)
    assert_equal(len(v), 3)
    assert_equal(Int(v[0].index), 2)
    assert_equal(Int(v[0].value), 1)
    assert_equal(Int(v[1].index), 2)
    assert_equal(Int(v[1].value), 2)
    assert_equal(Int(v[2].index), 5)
    assert_false(v[2].only_rtlm)


def single_sub(gid: Int, delta: Int) -> List[UInt8]:
    var o = List[UInt8]()
    o += b16(1) + b16(6) + b16(delta & 0xFFFF)
    o += b16(1) + b16(1) + b16(gid)
    return o^


def lookup_of(ltype: Int, sub: List[UInt8]) -> List[UInt8]:
    var o = List[UInt8]()
    o += b16(ltype) + b16(0) + b16(1) + b16(8)
    o += sub.copy()
    return o^


def layout_of(lookups: List[List[UInt8]]) -> List[UInt8]:
    var ll = List[UInt8]()
    ll += b16(len(lookups))
    var off = 2 + 2 * len(lookups)
    for l in lookups:
        ll += b16(off)
        off += len(l)
    for l in lookups:
        ll += l.copy()
    var o = List[UInt8]()
    o += b16(1) + b16(0) + b16(10) + b16(12) + b16(14)
    o += b16(0)
    o += b16(0)
    o += ll.copy()
    return o^


def test_outer_context_backtrack_and_lookahead() raises:
    # ChainContextSubst fmt 3: backtrack [9], input [1], lookahead [8] -> single(+10) on the input.
    var chain = List[UInt8]()
    chain += b16(3) + b16(1) + b16(0)  # patched below
    chain = List[UInt8]()
    var cov9 = b16(1) + b16(1) + b16(9)
    var cov1 = b16(1) + b16(1) + b16(1)
    var cov8 = b16(1) + b16(1) + b16(8)
    var hdr = 2 + 2 + 2 + 2 + 2 + 2 + 2 + 2 + 4
    chain += b16(3) + b16(1) + b16(hdr)
    chain += b16(1) + b16(hdr + len(cov9))
    chain += b16(1) + b16(hdr + len(cov9) + len(cov1))
    chain += b16(1) + b16(0) + b16(1)
    chain += cov9.copy() + cov1.copy() + cov8.copy()
    var lookups = List[List[UInt8]]()
    lookups.append(lookup_of(6, chain))
    lookups.append(lookup_of(1, single_sub(1, 10)))
    var gsub = Gsub(layout_of(lookups))
    var gl = List[GlyphInfo]()
    gl.append(GlyphInfo(1, 0))
    var env = SubEnv(gl.copy(), 4096)
    # Without outer context the rule cannot match.
    _ = gsub.apply_lookup(0, 1, False, 0, 0, None, env)
    assert_equal(Int(env.glyphs[0].gid), 1)
    # With pre=[..., 9] and post=[8, ...] it does.
    var pre: List[UInt16] = [3, 9]
    var post: List[UInt16] = [8, 4]
    var env2 = SubEnv(gl.copy(), 4096)
    env2.outer = OuterContext(pre^, post^)
    _ = gsub.apply_lookup(0, 1, False, 0, 0, None, env2)
    assert_equal(Int(env2.glyphs[0].gid), 11)
    # A non-matching neighbour blocks it.
    var pre3: List[UInt16] = [9, 3]
    var post3: List[UInt16] = [8]
    var env3 = SubEnv(gl.copy(), 4096)
    env3.outer = OuterContext(pre3^, post3^)
    _ = gsub.apply_lookup(0, 1, False, 0, 0, None, env3)
    assert_equal(Int(env3.glyphs[0].gid), 1)


def test_default_glyph_names_and_post_lookup() raises:
    assert_equal(len(default_glyph_names()), 258)
    assert_equal(default_glyph_name(0).value(), ".notdef")
    assert_equal(default_glyph_name(2).value(), "nonmarkingreturn")
    assert_equal(default_glyph_name(36).value(), "A")
    assert_equal(default_glyph_name(257).value(), "dcroat")
    assert_false(Bool(default_glyph_name(258)))
    assert_false(Bool(default_glyph_name(-1)))
    var v1 = List[UInt8](length=32, fill=0)
    v1[1] = 1
    for i in range(258):
        var n = default_glyph_name(i).value()
        var r = post_glyph_id_by_name(v1, n)
        assert_true(Bool(r))
        assert_equal(Int(r.value()), i)
    assert_false(Bool(post_glyph_id_by_name(v1, "nope")))
    assert_false(Bool(post_glyph_id_by_name(v1, "")))
    assert_false(Bool(post_glyph_id_by_name(v1, "caf\u00e9")))


def make_post_v2(indices: List[Int], extra: List[String], tail: List[UInt8]) -> List[UInt8]:
    var d = List[UInt8](length=32, fill=0)
    d[1] = 2
    d += b16(len(indices))
    for i in indices:
        d += b16(i)
    for n in extra:
        d.append(UInt8(n.byte_length()))
        for b in n.as_bytes():
            d.append(b)
    d += tail.copy()
    return d^


def test_post_v2_duplicate_extras_and_lowest_gid() raises:
    var empty = List[UInt8]()
    var single = make_post_v2([0, 258], ["solo"], empty)
    assert_equal(Int(post_glyph_id_by_name(single, "solo").value()), 1)
    assert_false(Bool(post_glyph_id_by_name(single, "nope")))
    var dup_std = make_post_v2([260, 36, 258, 259], ["A", "other", "A"], empty)
    assert_equal(Int(post_glyph_id_by_name(dup_std, "A").value()), 0)
    var std_first = make_post_v2([36, 260, 258], ["A", "other", "A"], empty)
    assert_equal(Int(post_glyph_id_by_name(std_first, "A").value()), 0)
    var first_wins = make_post_v2([1, 258, 36, 260], ["A", "other", "A"], empty)
    assert_equal(Int(post_glyph_id_by_name(first_wins, "A").value()), 1)
    var tail: List[UInt8] = [8, 100, 117, 112]
    var trunc = make_post_v2([999, 260, 259, 258], ["dup", "dup"], tail)
    assert_equal(Int(post_glyph_id_by_name(trunc, "dup").value()), 2)
    var only_bad = make_post_v2([999, 260], ["dup", "dup"], tail)
    assert_false(Bool(post_glyph_id_by_name(only_bad, "dup")))


def test_mvar_delta_lookup() raises:
    # MVAR v1.0 with one 'hasc' record -> (outer 0, inner 0); one-axis IVS with delta +20 at peak.
    var d = List[UInt8]()
    d += b16(1) + b16(0) + b16(0) + b16(8) + b16(1) + b16(12 + 8)
    d += tb("hasc")
    d += b16(0) + b16(0)
    # ItemVariationStore at 20: format 1, regionList@12, dataCount 1, dataOff@22
    var ivs = List[UInt8]()
    ivs += b16(1) + b32(12) + b16(1) + b32(22)
    ivs += b16(1) + b16(1)
    ivs += b16(0) + b16(16384) + b16(16384)
    ivs += b16(1) + b16(1) + b16(1) + b16(0) + b16(20)
    d += ivs.copy()
    var m = Mvar(d^)
    var coords: List[Int16] = [16384]
    var dv = m.delta(HASC, coords)
    assert_true(Bool(dv))
    assert_equal(dv.value(), Float32(20.0))
    var half: List[Int16] = [8192]
    assert_equal(m.delta(HASC, half).value(), Float32(10.0))
    assert_false(Bool(m.delta(Tag.new("hdsc"), coords)))
    var bad = List[UInt8](length=4, fill=0)
    var raised = False
    try:
        _ = Mvar(bad^)
    except:
        raised = True
    assert_true(raised)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
