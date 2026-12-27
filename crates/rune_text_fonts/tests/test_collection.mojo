# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/collection/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from std.memory import bitcast
import std.math
from rune_text_fonts.collection import *
from rune_text_types.tt_locale import language_parse

comptime ASSETS = "upstream/src/crates/rune-text-fonts/assets/"


def read_file(path: String) raises -> List[UInt8]:
    with open(path, "r") as f:
        return f.read_bytes()


def attrs(w: Float32, st: FontStyle, wt: Float32) -> Attributes:
    return Attributes(FontWidth.from_ratio(w), st, FontWeight.new(wt))


def mk(idx: UInt32, w: Float32, st: FontStyle, wt: Float32, var axes: List[AxisInfo]) -> FaceInfo:
    return FaceInfo(1, idx, SourceId(idx), FontWidth.from_ratio(w), st, FontWeight.new(wt), axes^, -1, False, False, False)


def one(id: FamilyId) -> List[FamilyId]:
    var l = List[FamilyId]()
    l.append(id)
    return l^


def test_css_matching_and_synthesis_cover_static_and_variable_faces() raises:
    var col = FontCollection()
    _ = col.register_fonts(read_file(ASSETS + "Inter-Regular.ttf"), None)
    _ = col.register_fonts(read_file(ASSETS + "Inter-Medium.ttf"), None)
    _ = col.register_fonts(read_file(ASSETS + "Inter-SemiBold.ttf"), None)
    var id = col.family_id("Inter").value()
    var m450 = col.first_matching_face(one(id), attrs(1.0, FontStyle.Normal(), 450.0)).value().copy()
    assert_equal(m450.face.weight, 500.0)
    assert_false(m450.synthesis.embolden())
    var m900 = col.first_matching_face(one(id), attrs(1.0, FontStyle.Italic(), 900.0)).value().copy()
    assert_equal(m900.face.weight, 600.0)
    assert_true(m900.synthesis.embolden())
    assert_equal(m900.synthesis.skew().value(), 14.0)

    var var_col = FontCollection()
    _ = var_col.register_fonts(read_file("upstream/src/www/public/fonts/geist.ttf"), None)
    var gid = var_col.family_id("Geist").value()
    var matched = var_col.first_matching_face(one(gid), attrs(1.0, FontStyle.Normal(), 750.0)).value().copy()
    assert_true(matched.face.is_variable())
    assert_true(matched.face.has_weight_axis())
    assert_false(matched.synthesis.embolden())
    var found = False
    for v in matched.synthesis.variation_settings():
        if v.tag == ByteTag(0x77, 0x67, 0x68, 0x74) and v.value == 750.0:
            found = True
    assert_true(found)


def test_matching_faces_appends_default_face_fallback_when_winning_bucket_differs() raises:
    var col = FontCollection()
    _ = col.register_fonts(read_file(ASSETS + "Inter-Regular.ttf"), None)
    _ = col.register_fonts(read_file(ASSETS + "Inter-SemiBold.ttf"), None)
    var id = col.family_id("Inter").value()
    var matched = col.matching_faces(id, attrs(1.0, FontStyle.Normal(), 600.0))
    assert_equal(len(matched), 2)
    assert_equal(matched[0].weight, 600.0)
    assert_equal(matched[1].weight, 400.0)


def test_variable_weight_and_width_range_containment_beats_imprecise_static_faces() raises:
    var static_400 = mk(0, 1.0, FontStyle.Normal(), 400.0, List[AxisInfo]())
    var wa = List[AxisInfo]()
    wa.append(AxisInfo(TAG_WGHT, 100.0, 400.0, 900.0))
    var var_weight = mk(1, 1.0, FontStyle.Normal(), 400.0, wa^)
    var faces = List[FaceInfo]()
    faces.append(static_400.copy())
    faces.append(var_weight^)
    var picked = match_face(faces, attrs(1.0, FontStyle.Normal(), 550.0), True)
    assert_equal(picked.value(), 1)
    var da = List[AxisInfo]()
    da.append(AxisInfo(TAG_WDTH, 75.0, 100.0, 125.0))
    var var_width = mk(2, 1.0, FontStyle.Normal(), 400.0, da^)
    var wf = List[FaceInfo]()
    wf.append(static_400^)
    wf.append(var_width^)
    var picked_w = match_face(wf, attrs(0.85, FontStyle.Normal(), 400.0), True)
    assert_equal(picked_w.value(), 1)


def test_non_finite_attributes() raises:
    var nan = Float32(std.math.nan[DType.float32]())
    var inf = Float32(std.math.inf[DType.float32]())
    var bad_face = mk(0, nan, FontStyle.Oblique(Optional[Float32](nan)), inf, List[AxisInfo]())
    assert_equal(bad_face.width, 1.0)
    assert_equal(bad_face.weight, 400.0)
    assert_true(bad_face.style() == FontStyle.Oblique(Optional[Float32](14.0)))
    var clamped = mk(1, 999.0, FontStyle.Oblique(Optional[Float32](-200.0)), -50.0, List[AxisInfo]())
    assert_equal(clamped.width, 100.0)
    assert_equal(clamped.weight, 1.0)
    assert_true(clamped.style() == FontStyle.Oblique(Optional[Float32](-127.0)))
    var neg_w = mk(2, -2.0, FontStyle.Oblique(Optional[Float32](-inf)), 2000.0, List[AxisInfo]())
    assert_equal(neg_w.width, 1.0)
    assert_equal(neg_w.weight, 1000.0)
    assert_true(neg_w.style() == FontStyle.Oblique(Optional[Float32](14.0)))

    var nz = sanitize_attributes(attrs(0.0, FontStyle.Oblique(Optional[Float32](-0.0)), 0.0))
    assert_equal(nz.width.ratio(), 1.0)
    assert_equal(nz.weight.value(), 1.0)
    match nz.style:
        case FontStyle.Oblique(a):
            assert_equal(Int(bitcast[DType.uint32](a.value())), 0)
        case _:
            assert_true(False)

    var axes = List[AxisInfo]()
    axes.append(AxisInfo(TAG_WDTH, nan, 100.0, 150.0))
    axes.append(AxisInfo(TAG_WGHT, 900.0, nan, 100.0))
    axes.append(AxisInfo(TAG_SLNT, -20.0, 0.0, 20.0))
    var var_face = mk(3, 1.0, FontStyle.Normal(), 400.0, axes^)
    var static_600 = mk(4, 1.0, FontStyle.Normal(), 600.0, List[AxisInfo]())
    var faces = List[FaceInfo]()
    faces.append(var_face.copy())
    faces.append(static_600^)
    faces.append(clamped.copy())
    var bad_attrs = List[Attributes]()
    bad_attrs.append(attrs(nan, FontStyle.Oblique(Optional[Float32](nan)), nan))
    bad_attrs.append(attrs(inf, FontStyle.Oblique(Optional[Float32](inf)), -inf))
    bad_attrs.append(attrs(-1.0, FontStyle.Oblique(Optional[Float32](120.0)), 5000.0))
    for a in bad_attrs:
        assert_equal(match_face(faces, a, True).value(), 0)
        assert_true(len(matching_face_indices(faces, a, True)) >= 1)
        for v in compute_synthesis(var_face, a).variation_settings():
            assert_true(abs(v.value) < inf)
    var two = List[FaceInfo]()
    two.append(bad_face^)
    two.append(var_face^)
    assert_equal(match_face(two, bad_attrs[0], True).value(), 0)

    var col = FontCollection()
    _ = col.register_fonts(read_file(ASSETS + "Inter-Regular.ttf"), None)
    _ = col.register_fonts(read_file(ASSETS + "Inter-SemiBold.ttf"), None)
    var fid = col.family_id("Inter").value()
    var buckets = List[Bucket4]()
    var faces_out = List[FaceRef]()
    var fams = one(fid)
    for k in range(3):
        var a = bad_attrs[1] if k == 1 else bad_attrs[0]
        _ = col.populate_cluster_buckets(fams, 1, a, False, Script.from_str("Latn"), None, buckets, faces_out)
    assert_equal(len(buckets), 1)
    assert_equal(len(faces_out), 1)
    assert_true(attrs_eq(buckets[0].attrs, Attributes(FontWidth.NORMAL(), FontStyle.Oblique(None), FontWeight.NORMAL())))

    var ucol = FontCollection()
    var data = read_file(ASSETS + "Inter-Regular.ttf")
    var sw: List[Float32] = [999.0, nan, 1.0]
    var ss: List[Float32] = [-200.0, nan, 14.1]
    var sx: List[Float32] = [9999.0, nan, 400.0]
    for k in range(3):
        var w = FontWidth.from_ratio(sw[k])
        var st = FontStyle.Oblique(Optional[Float32](ss[k]))
        var wt = FontWeight.new(sx[k])
        var ov = FontInfoOverride(None, Optional[FontWidth](w), Optional[FontStyle](st), Optional[FontWeight](wt))
        var g = ucol.register_fonts(data.copy(), Optional[FontInfoOverride](ov^))
        var ufid = g[0].family
        assert_true(ucol.unregister_font(ufid, w, st, wt))
        assert_equal(len(ucol.families[Int(ufid.raw)].faces), 0)


def test_populate_cluster_buckets_inserts_script_fallbacks_after_explicit_prefix() raises:
    var col = FontCollection()
    var data = read_file(ASSETS + "Inter-Regular.ttf")
    var ids = List[FamilyId]()
    for name in ["MockInter", "MockSym", "MockCjk"]:
        var ov = FontInfoOverride(Optional[String](String(name)), None, None, None)
        ids.append(col.register_fonts(data.copy(), Optional[FontInfoOverride](ov^))[0].family)
    var inter = ids[0]
    var sym = ids[1]
    var cjk = ids[2]
    var hani = Script.from_str("Hani")
    assert_true(col.set_fallbacks(FallbackKey(hani, None), one(cjk)))
    var buckets = List[Bucket4]()
    var faces_out = List[FaceRef]()
    var a = Attributes.default()

    def same(got: List[FamilyId], want: List[FamilyId]) raises:
        assert_equal(len(got), len(want))
        for i in range(len(got)):
            assert_equal(got[i].raw, want[i].raw)

    var f1: List[FamilyId] = [inter, sym]
    same(col.populate_cluster_buckets(f1, 1, a, False, hani, None, buckets, faces_out), [inter, cjk, sym])
    same(col.populate_cluster_buckets(f1, 2, a, False, hani, None, buckets, faces_out), [inter, sym, cjk])
    var f2: List[FamilyId] = [sym, inter, sym]
    same(col.populate_cluster_buckets(f2, 2, a, False, hani, None, buckets, faces_out), [sym, inter, cjk])
    same(col.populate_cluster_buckets(f1, 99, a, False, hani, None, buckets, faces_out), [inter, sym, cjk])


# ---- synthetic sfnt scanner tests

def be16(mut v: List[UInt8], x: Int):
    v.append(UInt8((x >> 8) & 0xFF))
    v.append(UInt8(x & 0xFF))


def be32(mut v: List[UInt8], x: Int):
    be16(v, (x >> 16) & 0xFFFF)
    be16(v, x & 0xFFFF)


def utf16_be(text: String) -> List[UInt8]:
    var out = List[UInt8]()
    for c in text.codepoints():
        be16(out, Int(c.to_u32()))  # BMP only in these tests
    return out^


def tag_bytes(s: String) -> List[UInt8]:
    return List[UInt8](s.as_bytes())


@fieldwise_init
struct NameRec(Copyable):
    var id: Int
    var lang: Int
    var text: String


def build_synthetic_sfnt(names: List[NameRec], extra_tag: String) -> List[UInt8]:
    var string_buf = List[UInt8]()
    var rec_buf = List[UInt8]()
    for r in names:
        var offset = len(string_buf)
        string_buf += utf16_be(r.text)
        var ln = len(string_buf) - offset
        be16(rec_buf, 3)
        be16(rec_buf, 1)
        be16(rec_buf, r.lang)
        be16(rec_buf, r.id)
        be16(rec_buf, ln)
        be16(rec_buf, offset)
    var name_table = List[UInt8]()
    be16(name_table, 0)
    be16(name_table, len(names))
    be16(name_table, 6 + len(rec_buf))
    name_table += rec_buf.copy()
    name_table += string_buf.copy()
    var sub = List[UInt8]()
    for x in [4, 32, 0, 4, 2, 1, 0, 0x41, 0xFFFF, 0, 0x41, 0xFFFF, (1 - 0x41) & 0xFFFF, 1, 0, 0]:
        be16(sub, x)
    var cmap = List[UInt8]()
    be16(cmap, 0)
    be16(cmap, 1)
    be16(cmap, 3)
    be16(cmap, 1)
    be32(cmap, 12)
    cmap += sub.copy()
    var os2 = List[UInt8]()
    for _ in range(78):
        os2.append(0)
    os2[4] = 0x01
    os2[5] = 0x90
    os2[6] = 0
    os2[7] = 5
    var tags = List[String]()
    var datas = List[List[UInt8]]()
    tags.append("OS/2")
    datas.append(os2^)
    tags.append("cmap")
    datas.append(cmap^)
    tags.append("name")
    datas.append(name_table^)
    if extra_tag.byte_length() > 0:
        tags.append(extra_tag)
        var z = List[UInt8]()
        for _ in range(16):
            z.append(0)
        datas.append(z^)
    # sort by tag bytes
    for i in range(len(tags)):
        for j in range(i + 1, len(tags)):
            if tags[j] < tags[i]:
                var t = tags[i]
                tags[i] = tags[j]
                tags[j] = t
                var d = datas[i].copy()
                datas[i] = datas[j].copy()
                datas[j] = d^
    var sfnt: List[UInt8] = [0, 1, 0, 0]
    be16(sfnt, len(tags))
    be16(sfnt, 0)
    be16(sfnt, 0)
    be16(sfnt, 0)
    var offset = 12 + len(tags) * 16
    for i in range(len(tags)):
        sfnt += tag_bytes(tags[i])
        be32(sfnt, 0)
        be32(sfnt, offset)
        be32(sfnt, len(datas[i]))
        offset += (len(datas[i]) + 3) & ~3
    for i in range(len(tags)):
        sfnt += datas[i].copy()
        while len(sfnt) % 4 != 0:
            sfnt.append(0)
    return sfnt^


def names(*recs: NameRec) -> List[NameRec]:
    var out = List[NameRec]()
    for r in recs:
        out.append(r.copy())
    return out^


def test_scanner_rejects_empty_name_id_16_without_falling_back_to_name_id_1() raises:
    var valid = build_synthetic_sfnt(names(NameRec(1, 0x0409, "LegacyFam"), NameRec(16, 0x0409, "TypographicFam")), "")
    var scanned = scan_blob(valid, 1, SourceId(0), None, 0)
    assert_equal(len(scanned), 1)
    assert_equal(scanned[0].family_name, "TypographicFam")
    var empty_16 = build_synthetic_sfnt(names(NameRec(1, 0x0409, "FallbackLegacy"), NameRec(16, 0x0409, "")), "")
    assert_equal(len(scan_blob(empty_16, 2, SourceId(1), None, 0)), 0)
    # hvgl-only face is accepted on Apple targets (CoreText rasterizer).
    var hvgl = build_synthetic_sfnt(names(NameRec(1, 0x0409, "HvglFam")), "hvgl")
    var hs = scan_blob(hvgl, 3, SourceId(2), None, 0)
    assert_equal(len(hs), 1)
    assert_equal(hs[0].family_name, "HvglFam")


def test_non_english_empty_name_id_16_after_record_zero_rejects() raises:
    var sfnt = build_synthetic_sfnt(names(NameRec(1, 0x0409, "LegacyName"), NameRec(16, 0x040C, "")), "")
    assert_equal(len(scan_blob(sfnt, 1, SourceId(10), None, 0)), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
