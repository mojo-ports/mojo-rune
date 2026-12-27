# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-avif-parse/tests/avif.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_avif_parse.avif_error import ParseLimits
from rune_avif_parse.avif_parse import read_avif, read_avif_with_limits, ColorKind, TransformKind
from rune_avif_parse.avif_props import ALPHA_AUX_URN
from rune_avif_parse.avif_reader import fourcc_display
from rune_avif_parse.avif_testkit import *


def minimal_avif() -> List[UInt8]:
    var f = ftyp("avif", 0, ["mif1", "avif"])
    var iprp = bmff("iprp", cat(bmff("ipco", ispe(16, 16)), ipma_one(1, False, 1)))
    var prefix = cat(hdlr(), pitm_v0(1), iinf_v0([infe_v2(1, "av01")]), iprp)
    var place = iloc_v(0, [[1, 0, 0, 7]])
    var off = len(f) + 12 + len(prefix) + len(place) + 8
    var iloc = iloc_v(0, [[1, 0, off, 7]])
    return cat(f, full("meta", 0, 0, cat(prefix, iloc)), bmff("mdat", b("AV1DATA")))


def test_minimal() raises:
    var d = read_avif(minimal_avif())
    assert_equal(len(d.primary_item), 7)
    assert_equal(String(Int(d.primary_item[0])), String(Int(UInt8(ord("A")))))
    assert_true(d.has_ispe)
    assert_equal(d.ispe.width, 16)
    assert_true(d.file_type.is_still())
    assert_false(d.file_type.is_animated())
    assert_equal(fourcc_display(d.file_type.major_brand), "'avif'")
    assert_false(d.has_alpha_item)
    assert_false(d.has_grid)


def test_truncated_prefixes_fail() raises:
    var full_bytes = minimal_avif()
    for n in range(len(full_bytes)):
        var t = List[UInt8]()
        for i in range(n):
            t.append(full_bytes[i])
        try:
            _ = read_avif(t)
            assert_true(False)
        except e:
            pass


def test_idat_multi_extent_and_zero_length() raises:
    var payload = b("AAAA__BBBB_ALPHA")
    var iinf = iinf_v0([infe_v2(1, "av01"), infe_v2(2, "av01")])
    var iref = iref_v0([iref_entry("auxl", 2, [1])])
    var iloc = iloc_v(1, [[1, 1, 0, 4, 6, 4], [2, 1, 11, 0]])
    var meta = full("meta", 0, 0, cat(hdlr(), pitm_v0(1), iinf, iprp_aux_alpha_for(2), iref, bmff("idat", payload), iloc))
    var d = read_avif(cat(ftyp("avif", 0, ["avif"]), meta))
    assert_equal(len(d.primary_item), 8)
    assert_true(d.has_alpha_item)
    assert_equal(len(d.alpha_item), 5)
    assert_equal(Int(d.alpha_item[0]), ord("A"))


def test_grid_dimg_order() raises:
    var desc: List[UInt8] = [0, 0, 1, 1]
    app(desc, be16(128))
    app(desc, be16(96))
    var iinf = iinf_v0([infe_v2(1, "grid"), infe_v2(2, "av01"), infe_v2(3, "av01"), infe_v2(4, "av01"), infe_v2(5, "av01")])
    var iref = iref_v0([iref_entry("dimg", 1, [5, 2, 4, 3])])
    var prefix = cat(hdlr(), pitm_v0(1), iinf, iref, bmff("idat", desc))
    var f = ftyp("avif", 0, ["avif"])
    var mdat_body = b("TILE-1TILE-3TILE-2TILE-0")
    var place = iloc_v(1, [[1, 1, 0, 8], [2, 0, 0, 6], [3, 0, 0, 6], [4, 0, 0, 6], [5, 0, 0, 6]])
    var base = len(f) + 12 + len(prefix) + len(place) + 8
    var iloc = iloc_v(1, [[1, 1, 0, 8], [2, 0, base, 6], [3, 0, base + 6, 6], [4, 0, base + 12, 6], [5, 0, base + 18, 6]])
    var bytes = cat(f, full("meta", 0, 0, cat(prefix, iloc)), bmff("mdat", mdat_body))
    var d = read_avif(bytes)
    assert_true(d.has_grid)
    assert_equal(d.grid.rows, 2)
    assert_equal(d.grid.columns, 2)
    assert_equal(d.grid.output_width, 128)
    assert_equal(d.grid.output_height, 96)
    assert_equal(len(d.grid.tiles), 4)
    # dimg order [5,2,4,3] -> TILE-0, TILE-1, TILE-2, TILE-3
    var expect = ["TILE-0", "TILE-1", "TILE-2", "TILE-3"]
    for t in range(4):
        var tb = b(expect[t])
        for i in range(6):
            assert_equal(Int(d.grid.tiles[t][i]), Int(tb[i]))


def test_limits_and_errors() raises:
    var bytes = minimal_avif()
    var l = ParseLimits.new()
    l.max_box_depth = 1
    try:
        _ = read_avif_with_limits(bytes, l)
        assert_true(False)
    except e:
        assert_equal(String(e), "MaxDepthExceeded")
    var l2 = ParseLimits.new()
    l2.max_box_count = 2
    try:
        _ = read_avif_with_limits(bytes, l2)
        assert_true(False)
    except e:
        assert_equal(String(e), "MaxBoxCountExceeded")
    var bad = bytes.copy()
    bad[4] = UInt8(ord("x"))
    try:
        _ = read_avif(bad)
        assert_true(False)
    except e:
        assert_equal(String(e), 'InvalidSignature("AVIF file must start with an \'ftyp\' box")')


def test_real_hello_320() raises:
    var path = "upstream/src/www/public/img/hello-320.avif"
    var data: List[UInt8]
    with open(path, "r") as f:
        data = f.read_bytes()
    var d = read_avif(data)
    assert_true(d.file_type.is_still())
    assert_true(d.has_ispe)
    assert_equal(d.ispe.width, 320)
    assert_equal(d.ispe.height, 200)
    assert_true(d.has_alpha_item)
    assert_true(d.has_av1c)
    assert_equal(d.av1c.bit_depth, 8)


def ftyp_avif() -> List[UInt8]:
    return ftyp("avif", 0, ["avif"])


def test_full_synthetic_alpha_premul_color_orientation_exif() raises:
    var primary = "PRIMARY-AV1"
    var alpha = "ALPHA-AV1"
    var depth = "DEPTH-AV1"
    var exif_block = cat(be32(6), b("Exif"), raw(0, 0), raw(0x4D, 0x4D, 0, 0x2A, 0, 0, 0, 8))
    var clap_body = cat(be32(600), be32(1), be32(400), be32(1), be32(-4), be32(1), be32(8), be32(2))
    var pasp_body = cat(be32(4), be32(3))
    var av1c_body = raw(0x81, 0x08, 0xCE, 0x13, 0x0A, 0x02, 0x01, 0x02)
    var colr_nclx = bmff("colr", cat(b("nclx"), be16(9), be16(16), be16(9), raw(0x80)))
    var colr_prof = bmff("colr", cat(b("prof"), b("FAKE-PROF-ICC")))
    var pixi = full("pixi", 0, 0, raw(3, 10, 10, 10))
    var ipco = bmff("ipco", cat(
        ispe(640, 480), pixi, bmff("av1C", av1c_body), colr_nclx, colr_prof,
        bmff("irot", raw(1)), bmff("imir", raw(1)), bmff("clap", clap_body), bmff("pasp", pasp_body),
        auxc(ALPHA_AUX_URN), auxc("urn:mpeg:mpegB:cicp:systems:auxiliary:depth"),
    ))
    var ipma_b = ipma([
        [1, 0, 1, 0, 0, 0, 2, 1, 3, 0, 4, 0, 5, 0, 6, 0, 7, 0, 8, 0, 9],
        [2, 0, 1, 1, 10],
        [3, 1, 11],
    ])
    var iprp = bmff("iprp", cat(ipco, ipma_b))
    var iref = full("iref", 0, 0, cat(iref_entry("auxl", 3, [1]), iref_entry("auxl", 2, [1]), iref_entry("prem", 1, [2]), iref_entry("cdsc", 4, [1])))
    var iinf = iinf_v0([infe_v2(1, "av01"), infe_v2(2, "av01"), infe_v2(3, "av01"), infe_v2(4, "Exif")])
    var mdat_body = cat(b(primary), b(alpha), b(depth), exif_block)
    var off_alpha = 11
    var off_depth = off_alpha + 9
    var off_exif = off_depth + 9
    var f = ftyp("mif1", 0, ["avif", "miaf"])
    var prefix = cat(hdlr(), pitm_v0(1), iinf, iprp, iref)
    var bytes = assemble(f, prefix, [[1, 0, 0, 11], [2, 0, off_alpha, 9], [3, 0, off_depth, 9], [4, 0, off_exif, len(exif_block)]], mdat_body, 8, 0)
    var d = read_avif(bytes)
    assert_equal(fourcc_display(d.file_type.major_brand), "'mif1'")
    assert_true(d.file_type.is_still())
    assert_false(d.file_type.is_animated())
    assert_true(eq_bytes(d.primary_item, primary))
    assert_true(d.has_alpha_item and eq_bytes(d.alpha_item, alpha))
    assert_true(d.premultiplied_alpha)
    assert_true(d.has_ispe and d.ispe.width == 640 and d.ispe.height == 480)
    assert_true(d.has_alpha_ispe and d.alpha_ispe.width == 640)
    assert_true(d.has_pixi and len(d.pixi_bits) == 3 and d.pixi_bits[0] == 10)
    assert_true(d.has_av1c)
    assert_equal(d.av1c.seq_profile, 0)
    assert_equal(d.av1c.seq_level_idx_0, 8)
    assert_equal(d.av1c.seq_tier_0, 1)
    assert_true(d.av1c.high_bitdepth)
    assert_false(d.av1c.twelve_bit)
    assert_equal(d.av1c.bit_depth, 10)
    assert_false(d.av1c.monochrome)
    assert_true(d.av1c.chroma_subsampling_x and d.av1c.chroma_subsampling_y)
    assert_equal(d.av1c.chroma_sample_position, 2)
    assert_true(d.av1c.initial_presentation_delay_present)
    assert_equal(d.av1c.initial_presentation_delay_minus_one, 3)
    assert_equal(len(d.av1c.config_obus), 4)
    assert_true(d.has_nclx())
    var n = d.nclx()
    assert_equal(n.color_primaries, 9)
    assert_equal(n.transfer_characteristics, 16)
    assert_equal(n.matrix_coefficients, 9)
    assert_true(n.full_range)
    var ii = d.icc_profile_index()
    assert_true(ii >= 0 and eq_bytes(d.color_information[ii].icc, "FAKE-PROF-ICC"))
    assert_equal(len(d.color_information), 2)
    assert_true(d.color_information[0].kind == ColorKind.Nclx)
    assert_true(d.color_information[1].kind == ColorKind.UnrestrictedIcc)
    assert_true(d.has_irot and d.irot.angle == 1 and d.irot.degrees_ccw() == 90)
    assert_true(d.has_imir and d.imir.axis == 1 and d.imir.is_horizontal() and not d.imir.is_vertical())
    assert_equal(len(d.transforms), 2)
    assert_true(d.transforms[0].kind == TransformKind.Rotation and d.transforms[0].value == 1)
    assert_true(d.transforms[1].kind == TransformKind.Mirror and d.transforms[1].value == 1)
    assert_true(d.has_clap)
    assert_equal(d.clap.width_n, 600)
    assert_equal(d.clap.height_n, 400)
    assert_equal(d.clap.horiz_off_n, -4)
    assert_equal(d.clap.vert_off_n, 8)
    assert_equal(d.clap.vert_off_d, 2)
    assert_true(d.has_pasp and d.pasp.h_spacing == 4 and d.pasp.v_spacing == 3)
    assert_true(d.has_exif and len(d.exif) == 8 and d.exif[0] == 0x4D)
    assert_false(d.has_grid)

    # rICC variant and 12-bit profile-2 av1C.
    var ipco2 = bmff("ipco", cat(bmff("colr", cat(b("rICC"), b("RESTRICTED-ICC"))), bmff("av1C", raw(0x81, 0x44, 0x60, 0x00))))
    var iprp2 = bmff("iprp", cat(ipco2, ipma([[1, 0, 1, 1, 2]])))
    var prefix2 = cat(pitm_v0(1), iinf_v0([infe_v2(1, "av01")]), iprp2)
    var bytes2 = assemble(ftyp_avif(), prefix2, [[1, 0, 0, 4]], b("DATA"), 8, 0)
    var d2 = read_avif(bytes2)
    assert_equal(len(d2.color_information), 1)
    assert_true(d2.color_information[0].kind == ColorKind.RestrictedIcc)
    assert_true(eq_bytes(d2.color_information[0].icc, "RESTRICTED-ICC"))
    assert_equal(d2.av1c.bit_depth, 12)


def test_largesize_size_zero_and_uuid() raises:
    var f = bmff_large("ftyp", cat(b("avif"), zeros(4), b("avif")))
    var uuid = bmff("uuid", List[UInt8](length=20, fill=0x55))
    var prefix = cat(pitm_v0(1), iinf_v0([infe_v2(1, "av01")]))
    var payload = "WIDE-PAYLOAD"
    var wide = assemble(f, prefix, [[1, 0, 0, 12]], b(payload), 16, 1)
    assert_true(eq_bytes(read_avif(wide).primary_item, payload))
    var to_eof = assemble(cat(f, uuid), prefix, [[1, 0, 0, 12]], b(payload), 8, 2)
    assert_true(eq_bytes(read_avif(to_eof).primary_item, payload))
    expect_err(cat(f, full("meta", 0, 0, bmff_eof("free", b("abc")))), "InvalidBox(")
    expect_err(cat(f, full("meta", 0, 0, bmff("iprp", bmff("ipco", bmff_eof("free", b("abc")))))), "InvalidBox(")
    # ImageRotation degrees (const context in Rust)
    var d = read_avif(wide)
    assert_false(d.has_irot)


def test_wide_versions_v1_v2_v3_and_15bit_ipma() raises:
    var pid = 0x00010005
    var pitm = full("pitm", 1, 0, be32(pid))
    var infe = full("infe", 3, 0, cat(be32(pid), be16(0), b("av01"), raw(0)))
    var iinf = full("iinf", 1, 0, cat(be32(1), infe))
    var ipco = bmff("ipco", ispe(32, 24))
    var ipma_b = full("ipma", 1, 1, cat(be32(1), be32(pid), raw(1), be16(1)))
    var iprp = bmff("iprp", cat(ipco, ipma_b))
    var f = ftyp_avif()
    var prefix = cat(pitm, iinf, iprp)

    def build_iloc(base: Int) -> List[UInt8]:
        var body = raw(0x88, 0x84)
        app(body, be32(1))
        app(body, be32(0x00010005))
        app(body, be16(0))
        app(body, be16(0))
        app(body, be32(0))
        app(body, be32(base))
        app(body, be16(1))
        app(body, be32(0))
        app(body, be32(0))
        app(body, be32(0))
        app(body, be32(0))
        app(body, be32(4))
        return full("iloc", 2, 0, body)

    var place = build_iloc(0)
    var off = len(f) + 12 + len(prefix) + len(place) + 8
    var bytes = cat(f, full("meta", 0, 0, cat(prefix, build_iloc(off))), bmff("mdat", b("V2OK")))
    var d = read_avif(bytes)
    assert_true(eq_bytes(d.primary_item, "V2OK"))
    assert_true(d.has_ispe and d.ispe.width == 32 and d.ispe.height == 24)


def test_negative_truncated_and_corrupt() raises:
    var f = ftyp_avif()
    expect_err(List[UInt8](), "UnexpectedEof")
    expect_err(bmff("free", List[UInt8]()), "InvalidSignature(")
    expect_err(ftyp("isom", 0, ["heic"]), "InvalidSignature(")
    expect_err(bmff("ftyp", cat(b("avif"), zeros(4), b("ab"))), "InvalidBox(")
    expect_err(raw(0, 0, 0, 4, 0x66, 0x74, 0x79, 0x70), "InvalidBox(")
    expect_err(cat(be32(1), b("ftyp"), be32(0), be32(12)), "InvalidBox(")
    # max largesize: IntegerOverflow or UnexpectedEof
    var ml = cat(f, be32(1), b("free"), raw(255, 255, 255, 255, 255, 255, 255, 255))
    try:
        _ = read_avif(ml)
        assert_true(False)
    except e:
        assert_true(String(e) == "IntegerOverflow" or String(e) == "UnexpectedEof")
    expect_err(f.copy(), 'MissingBox("meta")')
    expect_err(cat(f, full("meta", 0, 0, hdlr_vide())), "Unsupported(")
    expect_err(cat(f, full("meta", 0, 0, iloc_v(0, List[List[Int]]()))), 'MissingBox("pitm")')
    var bad_ipma = cat(f, full("meta", 0, 0, cat(pitm_v0(1), iloc_v(0, List[List[Int]]()), bmff("iprp", cat(bmff("ipco", List[UInt8]()), ipma([[1, 0, 5]]))))))
    expect_err(bad_ipma, "InvalidBox(")
    var self_ref = cat(f, full("meta", 0, 0, cat(pitm_v0(1), iloc_v(0, List[List[Int]]()), iref1("auxl", 1, [1]))))
    expect_err(self_ref, "InvalidReference(")
    var props = List[List[UInt8]]()
    props.append(bmff("clap", zeros(32)))
    props.append(bmff("pasp", raw(0, 0, 0, 1, 0, 0, 0, 0)))
    props.append(bmff("av1C", raw(0x01, 0, 0, 0)))
    props.append(bmff("av1C", raw(0x81, 0x00, 0x60, 0x00)))
    props.append(bmff("irot", raw(0, 1)))
    props.append(bmff("colr", cat(b("nclx"), raw(0, 1))))
    for i in range(len(props)):
        var bad = cat(f, full("meta", 0, 0, cat(pitm_v0(1), iloc_v(0, List[List[Int]]()), bmff("iprp", bmff("ipco", props[i])))))
        expect_err(bad, "InvalidBox(")
    var bad_exif = assemble(f, cat(pitm_v0(1), iinf_v0([infe_v2(1, "av01"), infe_v2(2, "Exif")]), iref1("cdsc", 2, [1])), [[1, 0, 0, 2], [2, 0, 2, 4]], cat(b("OK"), be32(10)), 8, 0)
    expect_err(bad_exif, "InvalidBox(")
    var bad_grid = cat(f, full("meta", 0, 0, cat(pitm_v0(1), iinf_v0([infe_v2(1, "grid"), infe_v2(2, "av01")]), iref1("dimg", 1, [2]), bmff("idat", raw(0, 0, 1, 1, 0, 16, 0, 16)), iloc_v(1, [[1, 1, 0, 8]]))))
    expect_err(bad_grid, "InvalidReference(")
    var valid = minimal_avif()
    for n in range(len(valid)):
        var t = List[UInt8]()
        for i in range(n):
            t.append(valid[i])
        expect_err(t, "")


def hdlr_vide() -> List[UInt8]:
    var body = cat(be32(0), b("vide"))
    app(body, zeros(13))
    return full("hdlr", 0, 0, body)


def test_negative_deep_nesting_and_box_count() raises:
    var f = ftyp_avif()
    var valid = minimal_avif()
    var l = ParseLimits.new()
    l.max_box_depth = 3
    expect_err_lim(valid, l, "MaxDepthExceeded")
    l.max_box_depth = 4
    _ = read_avif_with_limits(valid, l)
    var l2 = ParseLimits.new()
    l2.max_box_count = 11
    expect_err_lim(valid, l2, "MaxBoxCountExceeded")
    l2.max_box_count = 12
    _ = read_avif_with_limits(valid, l2)
    var dd = ParseLimits.new().max_box_depth
    var nested_meco = List[UInt8]()
    for _ in range(dd + 1):
        nested_meco = bmff("meco", nested_meco)
    expect_err(cat(f, nested_meco), "MaxDepthExceeded")
    var nested_meta = List[UInt8]()
    for _ in range(dd + 1):
        nested_meta = full("meta", 0, 0, nested_meta)
    expect_err(cat(f, nested_meta), "MaxDepthExceeded")
    var many = f.copy()
    for _ in range(ParseLimits.new().max_box_count):
        app(many, bmff("free", List[UInt8]()))
    expect_err(many, "MaxBoxCountExceeded")


def wrap(f: List[UInt8], iloc: List[UInt8], mdat: List[UInt8]) -> List[UInt8]:
    return cat(f, full("meta", 0, 0, cat(pitm_v0(1), iloc)), bmff("mdat", mdat))


def test_negative_bad_iloc_and_limits() raises:
    var f = ftyp_avif()
    expect_err(wrap(f, full("iloc", 0, 0, raw(0x34, 0, 0, 0)), List[UInt8]()), "InvalidBox(")
    expect_err(wrap(f, full("iloc", 0, 0, raw(0x44, 0, 0, 1, 0, 1, 0, 1, 0, 0)), List[UInt8]()), "Unsupported(")
    expect_err(wrap(f, iloc_v(1, [[1, 2, 0, 1]]), List[UInt8]()), "Unsupported(")
    expect_err(wrap(f, iloc_v(1, [[1, 5, 0, 1]]), List[UInt8]()), "InvalidBox(")
    var ov = full("iloc", 0, 0, cat(raw(0x88, 0x80), be16(1), be16(1), be16(0), raw(255, 255, 255, 255, 255, 255, 255, 255), be16(1), be32(0), be32(1), be32(0), be32(1)))
    expect_err(wrap(f, ov, b("X")), "IntegerOverflow")
    expect_err(wrap(f, iloc_v(0, [[1, 0, 0, 4]]), b("ABCD")), "InvalidLocation(")
    var crosses = assemble(f, pitm_v0(1), [[1, 0, 2, 10]], b("ABCD"), 8, 0)
    expect_err(crosses, "InvalidLocation(")
    expect_err(wrap(f, iloc_v(1, [[1, 1, 0, 1]]), List[UInt8]()), 'MissingBox("idat")')
    expect_err(wrap(f, iloc_v(0, [[1, 0]]), b("ABCD")), "InvalidLocation(")
    expect_err(wrap(f, iloc_v(0, [[1, 0, 0, 1], [1, 0, 0, 1]]), b("A")), "InvalidBox(")
    expect_err(wrap(f, full("iloc", 0, 0, raw(0, 0, 0, 1, 0, 1, 0, 0, 0, 2)), b("A")), "LimitExceeded(")
    var rep = List[Int]()
    rep.append(1)
    rep.append(0)
    for _ in range(32):
        rep.append(0)
        rep.append(16)
    var amp = assemble(f, pitm_v0(1), [rep^], List[UInt8](length=16, fill=0xAA), 8, 0)
    expect_err(amp, "LimitExceeded(")
    var l = ParseLimits.new()
    l.max_item_bytes = 4
    expect_err_lim(minimal_avif(), l, "LimitExceeded(")
    assert_equal(String(Error('MissingBox("meta")')), 'MissingBox("meta")')


def test_ipma_essential_unknown_property() raises:
    var f = ftyp_avif()
    var unk = bmff("unkn", b("1234"))

    def build(assocs: List[List[Int]]) -> List[UInt8]:
        var ipco = bmff("ipco", cat(bmff("unkn", b("1234")), auxc(ALPHA_AUX_URN)))
        var iprp = bmff("iprp", cat(ipco, ipma(assocs)))
        var iinf = iinf_v0([infe_v2(1, "av01"), infe_v2(2, "av01"), infe_v2(99, "av01")])
        var prefix = cat(pitm_v0(1), iinf, iprp, iref1("auxl", 2, [1]))
        return assemble(ftyp_avif(), prefix, [[1, 0, 0, 2], [2, 0, 2, 2]], b("PAAB"), 8, 0)

    var ok = read_avif(build([[1, 0, 1], [2, 1, 2], [99, 1, 1]]))
    assert_true(eq_bytes(ok.primary_item, "PA"))
    assert_true(ok.has_alpha_item and eq_bytes(ok.alpha_item, "AB"))
    expect_err(build([[1, 1, 1], [2, 1, 2]]), "Unsupported(")
    expect_err(build([[2, 1, 2, 1, 1]]), "Unsupported(")
    var gprp = bmff("iprp", cat(bmff("ipco", unk), ipma([[2, 1, 1]])))
    var gprefix = cat(pitm_v0(1), iinf_v0([infe_v2(1, "grid"), infe_v2(2, "av01")]), iref1("dimg", 1, [2]), gprp, bmff("idat", raw(0, 0, 0, 0, 0, 8, 0, 8)))
    var bad_tile = assemble(f, gprefix, [[1, 1, 0, 8], [2, 0, 0, 2]], b("T0"), 8, 0)
    # item 1 uses idat (method 1): build directly with iloc v1
    var place = iloc_v(1, [[1, 1, 0, 8], [2, 0, 0, 2]])
    var off = len(f) + 12 + len(gprefix) + len(place) + 8
    var bt = cat(f, full("meta", 0, 0, cat(gprefix, iloc_v(1, [[1, 1, 0, 8], [2, 0, off, 2]]))), bmff("mdat", b("T0")))
    expect_err(bt, "Unsupported(")
    _ = bad_tile^


def test_oversized_icc_and_primary_item_type() raises:
    var icc = List[UInt8](length=32, fill=0xAB)

    def build(kind: String, essential: Bool, include_iinf: Bool) -> List[UInt8]:
        var ic = List[UInt8](length=32, fill=0xAB)
        var ipco = bmff("ipco", cat(bmff("colr", cat(b(kind), ic)), auxc(ALPHA_AUX_URN)))
        var iprp = bmff("iprp", cat(ipco, ipma([[1, 1 if essential else 0, 1], [2, 1, 2]])))
        var iinf = List[UInt8]()
        if include_iinf:
            iinf = iinf_v0([infe_v2(1, "av01"), infe_v2(2, "av01")])
        var prefix = cat(pitm_v0(1), iinf, iprp, iref1("auxl", 2, [1]))
        return assemble(ftyp_avif(), prefix, [[1, 0, 0, 2], [2, 0, 2, 2]], b("PAAB"), 8, 0)

    var strict = ParseLimits.new()
    strict.max_metadata_bytes = 16
    var ignore = strict.copy()
    ignore.ignore_oversized_icc = True
    var kinds = ["prof", "rICC"]
    for k in range(2):
        var ne = build(kinds[k], False, True)
        expect_err_lim(ne, strict, "LimitExceeded(")
        var parsed = read_avif_with_limits(ne, ignore)
        assert_true(eq_bytes(parsed.primary_item, "PA"))
        assert_true(parsed.has_primary_item_type)
        assert_equal(fourcc_display(parsed.primary_item_type), "'av01'")
        assert_equal(parsed.icc_profile_index(), -1)
        expect_err_lim(build(kinds[k], True, True), ignore, "LimitExceeded(")
    var aipco = bmff("ipco", cat(bmff("colr", cat(b("prof"), icc)), auxc(ALPHA_AUX_URN)))
    var aiprp = bmff("iprp", cat(aipco, ipma([[2, 1, 2, 1, 1]])))
    var aprefix = cat(pitm_v0(1), iinf_v0([infe_v2(1, "av01"), infe_v2(2, "av01")]), aiprp, iref1("auxl", 2, [1]))
    var bad_alpha = assemble(ftyp_avif(), aprefix, [[1, 0, 0, 2], [2, 0, 2, 2]], b("PAAB"), 8, 0)
    expect_err_lim(bad_alpha, ignore, "LimitExceeded(")
    var pn = read_avif_with_limits(build("prof", False, False), ignore)
    assert_false(pn.has_primary_item_type)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
