# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/collection/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The `collection/tests.rs` tests not in `test_collection.mojo`. Not ported, with reasons:
`font_blob_zero_copy_handles_static_owned_and_arc_slices` (`size_of`, `strong_count`, `ptr::eq` of
static, owned and `Arc` blobs: Mojo blobs are owned `List[UInt8]`);
`cow_private_vs_live_shared_collection_and_generics` (the live shared collection is `Arc` + lock:
value semantics have only the private-copy half, tested below);
`mmap_loader_handles_small_and_large_files` and `mmap_enforces_size_cap_and_rejects_mutable_temp_
paths_from_os_mmap` (memory-mapped font files; no mmap in Mojo);
`fontconfig_ffi_*` (Linux fontconfig FFI, not compiled on macOS);
`for_each_matching_face_matches_matching_faces_across_60_plus_queries` and
`shared_collection_face_walk_releases_lock_before_callback_and_sees_live_mutations` (the callback
walk and the lock; Mojo has `matching_faces` only, and it is compared with Rust over many queries by
`golden_collection.mojo`). Run from the repository root."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_text_fonts.collection import *
from rune_text_types.tt_locale import language_parse
from rune_text_types.engine_types import ByteTag

comptime ASSETS = "upstream/src/crates/rune-text-fonts/assets/"


def read_file(path: String) raises -> List[UInt8]:
    with open(path, "r") as f:
        return f.read_bytes()


def be16(mut v: List[UInt8], x: Int):
    v.append(UInt8((x >> 8) & 0xFF))
    v.append(UInt8(x & 0xFF))


def be32(mut v: List[UInt8], x: Int):
    be16(v, (x >> 16) & 0xFFFF)
    be16(v, x & 0xFFFF)


def build_slant_sfnt(family: String, fs_selection: Int, has_post: Bool, post_angle: Float32, has_slnt: Bool, smin: Float32, sdef: Float32, smax: Float32) -> List[UInt8]:
    var os2 = List[UInt8]()
    for _ in range(78):
        os2.append(0)
    os2[4] = UInt8((400 >> 8) & 0xFF)
    os2[5] = UInt8(400 & 0xFF)
    os2[7] = 5
    os2[62] = UInt8((fs_selection >> 8) & 0xFF)
    os2[63] = UInt8(fs_selection & 0xFF)

    var string_buf = List[UInt8]()
    var rec_buf = List[UInt8]()
    var ids: List[Int] = [1, 2, 4, 256]
    var texts: List[String] = [family, "Regular", family, "Slant"]
    for k in range(4):
        var offset = len(string_buf)
        for c in texts[k].codepoints():
            be16(string_buf, Int(c))
        var ln = len(string_buf) - offset
        for v in [3, 1, 0x0409, ids[k], ln, offset]:
            be16(rec_buf, v)
    var name = List[UInt8]()
    for v in [0, 4, 6 + len(rec_buf)]:
        be16(name, v)
    name += rec_buf.copy()
    name += string_buf.copy()

    var cmap = List[UInt8]()
    for v in [0, 1, 3, 10]:
        be16(cmap, v)
    be32(cmap, 12)
    for v in [12, 0]:
        be16(cmap, v)
    for v in [28, 0, 1, 0x20, 0x7E, 1]:
        be32(cmap, v)

    var tags = List[String]()
    var datas = List[List[UInt8]]()
    tags.append("OS/2")
    datas.append(os2^)
    tags.append("cmap")
    datas.append(cmap^)
    tags.append("name")
    datas.append(name^)
    if has_post:
        var post = List[UInt8]()
        for _ in range(32):
            post.append(0)
        post[0] = 0
        post[1] = 3
        var fixed = Int(round(post_angle * 65536.0))
        if fixed < 0:
            fixed += 1 << 32
        post[4] = UInt8((fixed >> 24) & 0xFF)
        post[5] = UInt8((fixed >> 16) & 0xFF)
        post[6] = UInt8((fixed >> 8) & 0xFF)
        post[7] = UInt8(fixed & 0xFF)
        tags.append("post")
        datas.append(post^)
    if has_slnt:
        var fvar = List[UInt8]()
        for v in [1, 0, 16, 2, 1, 20, 0, 8]:
            be16(fvar, v)
        for b in "slnt".as_bytes():
            fvar.append(b)
        var vals: List[Float32] = [smin, sdef, smax]
        for val in vals:
            var fx = Int(round(val * 65536.0))
            if fx < 0:
                fx += 1 << 32
            be32(fvar, fx)
        for v in [0, 256]:
            be16(fvar, v)
        tags.append("fvar")
        datas.append(fvar^)
    for i in range(1, len(tags)):
        var j = i
        while j > 0 and tags[j] < tags[j - 1]:
            var tt = tags[j]
            tags[j] = tags[j - 1]
            tags[j - 1] = tt
            var td = datas[j].copy()
            datas[j] = datas[j - 1].copy()
            datas[j - 1] = td^
            j -= 1
    var sfnt = List[UInt8]()
    sfnt.append(0)
    sfnt.append(1)
    sfnt.append(0)
    sfnt.append(0)
    for v in [len(tags), 0, 0, 0]:
        be16(sfnt, v)
    var offset = 12 + len(tags) * 16
    for i in range(len(tags)):
        for b in tags[i].as_bytes():
            sfnt.append(b)
        for v in [0, offset, len(datas[i])]:
            be32(sfnt, v)
        offset += (len(datas[i]) + 3) & ~3
    for i in range(len(tags)):
        sfnt += datas[i].copy()
        while len(sfnt) % 4 != 0:
            sfnt.append(0)
    return sfnt^


def one(id: FamilyId) -> List[FamilyId]:
    var l = List[FamilyId]()
    l.append(id)
    return l^


def test_post_italic_angle_and_slnt_axis_follow_opentype_sign_convention() raises:
    # 1. OS/2 OBLIQUE (0x0200) + post.italicAngle = -12.0 deg (OpenType CCW) -> CSS +12.0 deg clockwise.
    var oblique = build_slant_sfnt("ObliqueTwelve", 0x0200, True, -12.0, False, 0.0, 0.0, 0.0)
    var scanned = scan_blob(oblique, 1, SourceId(20), None, 0)
    assert_equal(len(scanned), 1)
    match scanned[0].face.style():
        case FontStyle.Oblique(a):
            assert_true(a and a.value() == 12.0)
        case _:
            raise Error("expected Oblique(Some(12.0))")

    # post.italicAngle = 0.0 must normalize to +0.0 (never -0.0).
    var zero = build_slant_sfnt("ObliqueZero", 0x0200, True, 0.0, False, 0.0, 0.0, 0.0)
    var scanned_zero = scan_blob(zero, 2, SourceId(21), None, 0)
    assert_equal(len(scanned_zero), 1)
    match scanned_zero[0].face.style():
        case FontStyle.Oblique(a):
            assert_true(a and a.value().to_bits() == Float32(0.0).to_bits())
        case _:
            raise Error("expected Oblique(Some(0.0))")

    # 2. Variable `slnt` axis [-10.0, 0.0] emits negative OpenType `slnt` for Italic / positive Oblique.
    var col = FontCollection()
    _ = col.register_fonts(build_slant_sfnt("VarSlant", 0x0040, False, 0.0, True, -10.0, 0.0, 0.0), None)
    var fid = col.family_id("VarSlant").value()
    var slnt = ByteTag(UInt8(0x73), UInt8(0x6C), UInt8(0x6E), UInt8(0x74))

    var m_ital = col.first_matching_face(one(fid), Attributes(FontWidth.NORMAL(), FontStyle.Italic(), FontWeight.NORMAL())).value().copy()
    var v1 = m_ital.synthesis.variation_settings()
    assert_equal(len(v1), 1)
    assert_true(v1[0].tag == slnt)
    assert_equal(v1[0].value, -14.0)
    assert_false(Bool(m_ital.synthesis.skew()))

    var m_obl = col.first_matching_face(one(fid), Attributes(FontWidth.NORMAL(), FontStyle.Oblique(Optional[Float32](8.0)), FontWeight.NORMAL())).value().copy()
    var v2 = m_obl.synthesis.variation_settings()
    assert_equal(len(v2), 1)
    assert_equal(v2[0].value, -8.0)
    assert_false(Bool(m_obl.synthesis.skew()))

    var m_zero = col.first_matching_face(one(fid), Attributes(FontWidth.NORMAL(), FontStyle.Oblique(Optional[Float32](0.0)), FontWeight.NORMAL())).value().copy()
    var v3 = m_zero.synthesis.variation_settings()
    assert_equal(len(v3), 1)
    assert_true(v3[0].tag == slnt)
    assert_equal(v3[0].value.to_bits(), Float32(0.0).to_bits())

    var m_back = col.first_matching_face(one(fid), Attributes(FontWidth.NORMAL(), FontStyle.Oblique(Optional[Float32](-6.0)), FontWeight.NORMAL())).value().copy()
    var v4 = m_back.synthesis.variation_settings()
    assert_equal(len(v4), 1)
    assert_equal(v4[0].value, 6.0)


def test_collection_blob_by_id_tracks_registered_and_unregistered_blobs() raises:
    var col = FontCollection()
    var data = read_file(ASSETS + "Inter-Regular.ttf")
    var bid = UInt64(77)
    assert_false(Bool(col.blob_by_id(bid)))
    _ = col.register_blob(bid, data.copy(), None)
    assert_true(Bool(col.blob_by_id(bid)))
    assert_false(col.has_retired_blobs())
    var id = col.family_id("Inter").value()
    assert_true(col.unregister_font(id, FontWidth.NORMAL(), FontStyle.Normal(), FontWeight.NORMAL()))
    # The unregistered blob stays resolvable until an atlas reset/trim.
    assert_true(Bool(col.blob_by_id(bid)))
    assert_true(col.has_retired_blobs())
    col.clear_retired_blobs()
    assert_false(Bool(col.blob_by_id(bid)))
    assert_false(col.has_retired_blobs())

    # `retain_retired_blobs` keeps only the blobs still referenced by live ids; a re-registered
    # blob stops being retired.
    _ = col.register_blob(bid, data.copy(), None)
    assert_true(col.unregister_font(id, FontWidth.NORMAL(), FontStyle.Normal(), FontWeight.NORMAL()))
    col.retain_retired_blobs([bid])
    assert_true(Bool(col.blob_by_id(bid)))
    _ = col.register_blob(bid, data.copy(), None)
    assert_false(col.has_retired_blobs())
    assert_true(col.unregister_font(id, FontWidth.NORMAL(), FontStyle.Normal(), FontWeight.NORMAL()))
    col.retain_retired_blobs(List[UInt64]())
    assert_false(Bool(col.blob_by_id(bid)))


def test_language_parsing_and_cjk_fallback_key_canonicalization() raises:
    assert_equal(language_parse("EN_us").value().as_str(), "en-US")
    assert_equal(language_parse("zh_HANT_tw").value().as_str(), "zh-Hant-TW")
    assert_equal(language_parse("es-419").value().region().value(), "419")
    assert_equal(language_parse("zh-Hans-CN").value().script().value(), "Hans")
    assert_equal(language_parse("zh-Hans-CN").value().region().value(), "CN")
    assert_false(Bool(language_parse("")))
    assert_false(Bool(language_parse("123")))
    assert_false(Bool(language_parse("en-")))
    assert_false(Bool(language_parse("zh-cmn")))

    var hani = Script.from_str("Hani")
    for tag in ["zh", "zh-CN", "zh-Hans", "zh-Hans-CN"]:
        var lang = language_parse(String(tag)).value()
        var key = FallbackKey(hani, Optional[Language](lang))
        assert_true(key.is_default())
        assert_equal(key.locale_str().value(), "zh-CN")
    var tags: List[String] = ["zh-Hant", "zh-TW", "zh-HK", "zh-MO", "zh-SG", "ja", "ja-JP", "ko", "ko-KR"]
    var expected: List[String] = ["zh-TW", "zh-TW", "zh-HK", "zh-MO", "zh-SG", "ja", "ja", "ko", "ko"]
    for k in range(len(tags)):
        var lang = language_parse(tags[k]).value()
        var key = FallbackKey(hani, Optional[Language](lang))
        assert_false(key.is_default())
        assert_equal(key.locale_str().value(), expected[k])


def test_private_collection_copy_stays_isolated_when_mutated() raises:
    var inter = read_file(ASSETS + "Inter-Regular.ttf")
    var medium = read_file(ASSETS + "Inter-Medium.ttf")
    var private = FontCollection()
    var added = private.register_fonts(inter.copy(), None)
    var inter_id = added[0].family
    private.set_generic_families(GenericFamily.SansSerif, one(inter_id))
    var clone = private.copy()
    _ = clone.register_fonts(
        medium.copy(), Optional[FontInfoOverride](FontInfoOverride(Optional[String]("CloneOnly"), None, None, None))
    )
    assert_true(Bool(clone.family_id("CloneOnly")))
    assert_false(Bool(private.family_id("CloneOnly")))
    assert_equal(private.generics[GenericFamily.SansSerif.index()][0].raw, inter_id.raw)
    assert_equal(len(clone.generics[GenericFamily.SansSerif.index()]), 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
