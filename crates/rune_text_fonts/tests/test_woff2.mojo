# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/woff2/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports of all 14 upstream WOFF2 tests (tests.rs 5, sfnt.rs 2, glyf.rs 2, glyf_fast_tests.rs 5).

Run from the repository root: `pixi run mojo run --Werror -I brotli -I font brotli/test_woff2.mojo`.
"""

from std.pathlib import Path
from std.testing import assert_equal, assert_true, assert_false, TestSuite

from rune_font.be import HMTX
from rune_font.sfnt import FontRef
from rune_font.cmap import Cmap
from rune_font.name import NAME_FAMILY
from rune_font.glyf import GlyphScratch
from rune_font.cff import CffScratch
from rune_font.outline import PathSink
from rune_font.outline_glyph import outline_glyph

from rune_text_fonts.woff2_cursor import Cursor
from rune_text_fonts.woff2_decode import decode_woff2, decode_woff2_with_limit, decode_if_woff2, is_woff2
from rune_text_fonts.woff2_glyf import *
from rune_text_fonts.woff2_sfnt import (
    HEAD_CHECKSUM_MAGIC,
    TableSet,
    ReconstructionCache,
    MaterializedTable,
    PAYLOAD_BORROWED,
    assemble_sfnt,
    opentype_checksum,
)

comptime GEIST_WOFF2 = "upstream/src/site/public/fonts/geist.woff2"
comptime GEIST_MONO_WOFF2 = "upstream/src/site/public/fonts/geist-mono.woff2"
comptime GEIST_TTF = "upstream/src/www/public/fonts/geist.ttf"


def read_file(p: String) raises -> List[UInt8]:
    return List[UInt8](Path(p).read_bytes())


def bytes_of(*vals: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for v in vals:
        out.append(UInt8(v & 0xFF))
    return out^


def pu16(mut o: List[UInt8], v: Int):
    push_u16(o, v & 0xFFFF)


def pu32(mut o: List[UInt8], v: Int):
    push_u32(o, v & 0xFFFFFFFF)


def ext(mut o: List[UInt8], src: List[UInt8]):
    append_bytes(o, src)


def zeros(n: Int) -> List[UInt8]:
    return List[UInt8](length=n, fill=0)


def rd_u16(d: List[UInt8], p: Int) -> Int:
    return (Int(d[p]) << 8) | Int(d[p + 1])


def rd_i16(d: List[UInt8], p: Int) -> Int:
    var v = rd_u16(d, p)
    return v - 0x10000 if v >= 0x8000 else v


def rd_u32(d: List[UInt8], p: Int) -> Int:
    return (rd_u16(d, p) << 16) | rd_u16(d, p + 2)


def dec_err(b: List[UInt8], limit: Int) -> String:
    """Error text of `decode_woff2_with_limit`, or `OK` on success."""
    try:
        _ = decode_woff2_with_limit(b, limit)
        return "OK"
    except e:
        return String(e)


def dec_err_default(b: List[UInt8]) -> String:
    try:
        _ = decode_woff2(b)
        return "OK"
    except e:
        return String(e)


def starts(s: String, prefix: String) -> Bool:
    return s.startswith(prefix)


# ---------------------------------------------------------------------------------------------
# Synthetic WOFF2 builder (stored Brotli stream)
# ---------------------------------------------------------------------------------------------


def brotli_stored(data: List[UInt8]) -> List[UInt8]:
    """Encodes `data` (<= 65536 bytes) into a valid RFC 7932 stored (uncompressed) Brotli stream."""
    var out = List[UInt8]()
    var bit_buf = 0
    var bit_cnt = 0

    def push_bits(mut out: List[UInt8], mut bit_buf: Int, mut bit_cnt: Int, val: Int, n: Int):
        bit_buf |= val << bit_cnt
        bit_cnt += n
        while bit_cnt >= 8:
            out.append(UInt8(bit_buf & 0xFF))
            bit_buf >>= 8
            bit_cnt -= 8

    push_bits(out, bit_buf, bit_cnt, 0, 1)  # WBITS = 16
    if len(data) != 0:
        push_bits(out, bit_buf, bit_cnt, 0, 1)  # ISLAST = 0
        push_bits(out, bit_buf, bit_cnt, 0, 2)  # MNIBBLES = 4
        push_bits(out, bit_buf, bit_cnt, len(data) - 1, 16)
        push_bits(out, bit_buf, bit_cnt, 1, 1)  # ISUNCOMPRESSED
        if bit_cnt > 0:
            out.append(UInt8(bit_buf & 0xFF))
            bit_buf = 0
            bit_cnt = 0
        ext(out, data)
    push_bits(out, bit_buf, bit_cnt, 1, 1)  # ISLAST
    push_bits(out, bit_buf, bit_cnt, 1, 1)  # ISLASTEMPTY
    if bit_cnt > 0:
        out.append(UInt8(bit_buf & 0xFF))
    return out^


def push_base128(mut out: List[UInt8], v: Int):
    var tmp = List[Int]()
    var val = v
    while True:
        tmp.append(val & 0x7F)
        val >>= 7
        if val == 0:
            break
    for i in range(len(tmp) - 1, -1, -1):
        var b = tmp[i]
        if i != 0:
            b |= 0x80
        out.append(UInt8(b))


struct TE(Copyable, Movable):
    """`(flags, None, orig_len, transform_len, payload)`; `transform_len < 0` is `None`."""

    var flags: Int
    var orig_len: Int
    var transform_len: Int
    var payload: List[UInt8]

    def __init__(out self, flags: Int, orig_len: Int, transform_len: Int, var payload: List[UInt8]):
        self.flags = flags
        self.orig_len = orig_len
        self.transform_len = transform_len
        self.payload = payload^


def build_woff2(
    flavor: Int,
    total_sfnt_size: Int,
    tables: List[TE],
    collection_dir: List[UInt8],
    override_compressed: Optional[List[UInt8]],
) -> List[UInt8]:
    var dir = List[UInt8]()
    var raw_stream = List[UInt8]()
    for i in range(len(tables)):
        dir.append(UInt8(tables[i].flags))
        push_base128(dir, tables[i].orig_len)
        if tables[i].transform_len >= 0:
            push_base128(dir, tables[i].transform_len)
        ext(raw_stream, tables[i].payload)
    ext(dir, collection_dir)

    var compressed: List[UInt8]
    if override_compressed:
        compressed = override_compressed.value().copy()
    else:
        compressed = brotli_stored(raw_stream)
    var unpadded_len = 48 + len(dir) + len(compressed)
    var padded_len = (unpadded_len + 3) & ~3

    var out = List[UInt8]()
    out.append(0x77)
    out.append(0x4F)
    out.append(0x46)
    out.append(0x32)
    pu32(out, flavor)
    pu32(out, padded_len)
    pu16(out, len(tables))
    pu16(out, 0)
    pu32(out, total_sfnt_size)
    pu32(out, len(compressed))
    ext(out, zeros(24))
    ext(out, dir)
    ext(out, compressed)
    while len(out) < padded_len:
        out.append(0)
    return out^


def minimal_head(index_to_loc_format: Int) -> List[UInt8]:
    var head = zeros(54)
    head[0] = 0x00
    head[1] = 0x01
    head[12] = 0x5F
    head[13] = 0x0F
    head[14] = 0x3C
    head[15] = 0xF5
    head[18] = 0x03
    head[19] = 0xE8
    head[50] = UInt8((index_to_loc_format >> 8) & 0xFF)
    head[51] = UInt8(index_to_loc_format & 0xFF)
    return head^


def minimal_hhea(num_h_metrics: Int) -> List[UInt8]:
    var hhea = zeros(36)
    hhea[1] = 0x01
    hhea[4] = 0x03
    hhea[5] = 0x20  # ascent 800
    hhea[6] = 0xFF
    hhea[7] = 0x38  # descent -200
    hhea[34] = UInt8((num_h_metrics >> 8) & 0xFF)
    hhea[35] = UInt8(num_h_metrics & 0xFF)
    return hhea^


def minimal_maxp(num_glyphs: Int) -> List[UInt8]:
    var maxp = List[UInt8]()
    pu32(maxp, 0x5000)
    pu16(maxp, num_glyphs)
    return maxp^


def pack_glyf_header(
    mut out: List[UInt8], option_flags: Int, num_glyphs: Int, index_format: Int, lens: List[Int]
):
    pu16(out, 0)
    pu16(out, option_flags)
    pu16(out, num_glyphs)
    pu16(out, index_format)
    for i in range(len(lens)):
        pu32(out, lens[i])


def minimal_transformed_glyf() -> List[UInt8]:
    var n_contour = List[UInt8]()
    pu16(n_contour, 0)
    pu16(n_contour, 1)
    var n_points = bytes_of(3)
    var flags = bytes_of(11, 11, 122)
    var glyph_stream = bytes_of(100, 200, 0x06, 0x41, 0xF4, 0)
    var bbox_stream = zeros(4)
    var out = List[UInt8]()
    var lens = List[Int]()
    lens.append(len(n_contour))
    lens.append(len(n_points))
    lens.append(len(flags))
    lens.append(len(glyph_stream))
    lens.append(0)
    lens.append(len(bbox_stream))
    lens.append(0)
    pack_glyf_header(out, 0, 2, 0, lens)
    ext(out, n_contour)
    ext(out, n_points)
    ext(out, flags)
    ext(out, glyph_stream)
    ext(out, bbox_stream)
    return out^


def transformed_glyf_with_triangles(num_glyphs: Int) -> List[UInt8]:
    var tri_count = num_glyphs - 1
    var n_contour = List[UInt8]()
    pu16(n_contour, 0)
    for _ in range(tri_count):
        pu16(n_contour, 1)
    var n_points = List[UInt8]()
    for _ in range(tri_count):
        n_points.append(3)
    var flags = List[UInt8]()
    var glyph_stream = List[UInt8]()
    for _ in range(tri_count):
        ext(flags, bytes_of(11, 11, 122))
        ext(glyph_stream, bytes_of(100, 200, 0x06, 0x41, 0xF4, 0))
    var bitmap_len = ((num_glyphs + 31) // 32) * 4
    var bbox_stream = zeros(bitmap_len)
    var out = List[UInt8]()
    var lens = List[Int]()
    lens.append(len(n_contour))
    lens.append(len(n_points))
    lens.append(len(flags))
    lens.append(len(glyph_stream))
    lens.append(0)
    lens.append(len(bbox_stream))
    lens.append(0)
    pack_glyf_header(out, 0, num_glyphs, 0, lens)
    ext(out, n_contour)
    ext(out, n_points)
    ext(out, flags)
    ext(out, glyph_stream)
    ext(out, bbox_stream)
    return out^


def no_override() -> Optional[List[UInt8]]:
    return Optional[List[UInt8]]()


def some_override(var v: List[UInt8]) -> Optional[List[UInt8]]:
    return Optional[List[UInt8]](v^)


def cmp_paths(a: PathSink, b: PathSink) -> Bool:
    if len(a.cmds) != len(b.cmds) or len(a.coords) != len(b.coords):
        return False
    for i in range(len(a.cmds)):
        if a.cmds[i] != b.cmds[i]:
            return False
    for i in range(len(a.coords)):
        if a.coords[i] != b.coords[i]:
            return False
    return True


def family_of(face: FontRef) raises -> String:
    var f = face.name().get(NAME_FAMILY)
    if f:
        return f.value()
    return String("<none>")


# ---------------------------------------------------------------------------------------------
# tests.rs
# ---------------------------------------------------------------------------------------------


def test_decodes_real_woff2_fonts_to_valid_sfnt_matching_ttf_outlines() raises:
    var geist = read_file(GEIST_WOFF2)
    var geist_mono = read_file(GEIST_MONO_WOFF2)
    var geist_ttf = read_file(GEIST_TTF)
    assert_true(is_woff2(geist))
    assert_true(is_woff2(geist_mono))
    assert_false(is_woff2(geist_ttf))

    for k in range(2):
        var woff2 = geist.copy() if k == 0 else geist_mono.copy()
        var expected = String("Geist") if k == 0 else String("Geist Mono")
        var sfnt = decode_woff2(woff2)
        assert_true(len(sfnt) > len(woff2))
        assert_equal(opentype_checksum(sfnt, 0, len(sfnt)), HEAD_CHECKSUM_MAGIC)

        var face = FontRef(sfnt^, 0)
        assert_equal(family_of(face), expected)
        var metrics = face.scaled_metrics(None)
        var glyph_count = Int(metrics.glyph_count)
        assert_true(glyph_count > 500)

        var scratch = GlyphScratch()
        var cs = CffScratch()
        var coords = List[Int16]()
        for gid in range(glyph_count):
            var pen = PathSink()
            _ = outline_glyph(face, UInt16(gid), coords, scratch, cs, pen)

    var decoded_geist = decode_woff2(geist)
    var a = FontRef(decoded_geist^, 0)
    var b = FontRef(geist_ttf^, 0)
    var ca = a.cmap()
    var cb = b.cmap()
    var scratch = GlyphScratch()
    var cs = CffScratch()
    var coords = List[Int16]()
    var compared = 0
    for ch in range(ord("!"), ord("~") + 1):
        var ga = ca.map_codepoint(UInt32(ch))
        var gb = cb.map_codepoint(UInt32(ch))
        if not ga or not gb:
            continue
        var wa = a.advance_width(ga.value(), None)
        var wb = b.advance_width(gb.value(), None)
        assert_true(Bool(wa) and Bool(wb))
        assert_equal(wa.value(), wb.value())
        var pa = PathSink()
        var pb = PathSink()
        _ = outline_glyph(a, ga.value(), coords, scratch, cs, pa)
        _ = outline_glyph(b, gb.value(), coords, scratch, cs, pb)
        assert_true(cmp_paths(pa, pb))
        compared += 1
    assert_equal(compared, 94)


def test_decodes_transformed_hmtx_from_glyf_xmins() raises:
    var head = minimal_head(0)
    var hhea = minimal_hhea(1)
    var maxp = minimal_maxp(2)
    var glyf = minimal_transformed_glyf()
    var hmtx = bytes_of(0x03)
    pu16(hmtx, 600)

    var tables = List[TE]()
    tables.append(TE(1, len(head), -1, head.copy()))
    tables.append(TE(2, len(hhea), -1, hhea.copy()))
    tables.append(TE(3 | (1 << 6), 6, len(hmtx), hmtx.copy()))
    tables.append(TE(4, len(maxp), -1, maxp.copy()))
    tables.append(TE(10, 64, len(glyf), glyf.copy()))
    tables.append(TE(11, 6, 0, List[UInt8]()))
    var woff2 = build_woff2(0x00010000, 512, tables, List[UInt8](), no_override())

    var sfnt = decode_woff2(woff2)
    var face = FontRef(sfnt^, 0)
    var t = face.table_data(HMTX)
    assert_true(Bool(t))
    var hb = t.value().copy()
    assert_equal(len(hb), 6)
    assert_equal(rd_u16(hb, 0), 600)
    assert_equal(rd_i16(hb, 2), 0)
    assert_equal(rd_i16(hb, 4), 100)


def test_decodes_woff2_font_collection_ttcf() raises:
    var head0 = minimal_head(0)
    var head1 = minimal_head(0)
    var maxp = minimal_maxp(1)

    var coll = List[UInt8]()
    pu32(coll, 0x00010000)
    coll.append(2)
    coll.append(2)
    pu32(coll, 0x00010000)
    coll.append(0)
    coll.append(2)
    coll.append(2)
    pu32(coll, 0x00010000)
    coll.append(1)
    coll.append(2)

    var tables = List[TE]()
    tables.append(TE(1, len(head0), -1, head0.copy()))
    tables.append(TE(1, len(head1), -1, head1.copy()))
    tables.append(TE(4, len(maxp), -1, maxp.copy()))
    var woff2 = build_woff2(0x74746366, 512, tables, coll, no_override())

    var ttc = decode_woff2(woff2)
    assert_equal(ttc[0], 0x74)
    assert_equal(ttc[1], 0x74)
    assert_equal(ttc[2], 0x63)
    assert_equal(ttc[3], 0x66)
    _ = FontRef(ttc.copy(), 0)  # raises when the face does not parse
    _ = FontRef(ttc^, 1)


def test_rejects_malformed_corrupt_and_oversized_woff2_inputs() raises:
    var geist = read_file(GEIST_WOFF2)
    var bomb = bytes_of(155, 255, 255, 31, 248, 39, 0, 226, 177, 64, 32, 247, 254, 3)

    assert_equal(dec_err_default(List[UInt8]()), "InvalidSignature")
    var s = List[UInt8]()
    for c in String("wOFF1234").as_bytes():
        s.append(c)
    assert_equal(dec_err_default(s), "InvalidSignature")
    var s2 = List[UInt8]()
    for c in String("wOF2short").as_bytes():
        s2.append(c)
    assert_equal(dec_err_default(s2), "TruncatedInput")

    assert_equal(dec_err(geist, 1024), "SizeLimitExceeded limit=1024")
    var l2 = len(geist) + 100
    assert_equal(dec_err(geist, l2), "SizeLimitExceeded limit=" + String(l2))
    assert_false(Bool(decode_if_woff2(geist.copy(), 1024)))

    var bad_reserved = geist.copy()
    bad_reserved[14] = 1
    assert_true(starts(dec_err_default(bad_reserved), "InvalidHeader"))

    var bad_len = geist.copy()
    bad_len.append(0)
    assert_true(starts(dec_err_default(bad_len), "InvalidHeader"))

    var head = minimal_head(0)
    var t1 = List[TE]()
    t1.append(TE(1 | (1 << 6), len(head), -1, head.copy()))
    var bad_transform = build_woff2(0x00010000, 128, t1, List[UInt8](), no_override())
    assert_true(starts(dec_err_default(bad_transform), "InvalidTableDirectory"))

    var t2 = List[TE]()
    t2.append(TE(1, len(head), -1, head.copy()))
    t2.append(TE(1, len(head), -1, head.copy()))
    var dup_tag = build_woff2(0x00010000, 256, t2, List[UInt8](), no_override())
    assert_true(starts(dec_err_default(dup_tag), "InvalidTableDirectory"))

    var t3 = List[TE]()
    t3.append(TE(1, len(head), -1, head.copy()))
    var bad_brotli = build_woff2(
        0x00010000, 128, t3, List[UInt8](), some_override(bytes_of(0xFF, 0xFF, 0xFF, 0xFF))
    )
    assert_equal(dec_err_default(bad_brotli), "BrotliDecompressFailed")

    var t4 = List[TE]()
    t4.append(TE(1, 54, -1, head.copy()))
    var forged = build_woff2(0x00010000, 128, t4, List[UInt8](), some_override(bomb.copy()))
    var e = dec_err(forged, 64 * 1024)
    assert_true(starts(e, "DecompressedSizeMismatch") or starts(e, "SizeLimitExceeded"))

    var t5 = List[TE]()
    t5.append(TE(1, 2 * 1024 * 1024, -1, List[UInt8]()))
    var declared = build_woff2(
        0x00010000, 2 * 1024 * 1024 + 64, t5, List[UInt8](), some_override(bomb.copy())
    )
    assert_equal(dec_err(declared, 64 * 1024), "SizeLimitExceeded limit=" + String(64 * 1024))

    from rune_text_fonts.woff2_decode import MAX_WOFF2_DECOMPRESSED_BYTES

    assert_equal(MAX_WOFF2_DECOMPRESSED_BYTES, 64 * 1024 * 1024)


def test_collection_shares_transformed_tables_and_enforces_cumulative_budget() raises:
    var num_glyphs = 250
    var head = minimal_head(0)
    var hhea = minimal_hhea(1)
    var maxp = minimal_maxp(num_glyphs)
    var glyf = transformed_glyf_with_triangles(num_glyphs)
    var loca_orig_len = (num_glyphs + 1) * 2
    var hmtx_orig_len = 4 + (num_glyphs - 1) * 2
    var hmtx = bytes_of(0x03)
    pu16(hmtx, 600)

    var num_fonts = 200
    var coll = List[UInt8]()
    pu32(coll, 0x00010000)
    coll.append(UInt8(num_fonts))
    for _ in range(num_fonts):
        coll.append(6)
        pu32(coll, 0x00010000)
        ext(coll, bytes_of(0, 1, 2, 3, 4, 5))

    var tables = List[TE]()
    tables.append(TE(1, len(head), -1, head.copy()))
    tables.append(TE(2, len(hhea), -1, hhea.copy()))
    tables.append(TE(3 | (1 << 6), hmtx_orig_len, len(hmtx), hmtx.copy()))
    tables.append(TE(4, len(maxp), -1, maxp.copy()))
    tables.append(TE(10, 8192, len(glyf), glyf.copy()))
    tables.append(TE(11, loca_orig_len, 0, List[UInt8]()))
    var woff2 = build_woff2(0x74746366, 512, tables, coll, no_override())

    var tight_limit = 32 * 1024
    var ttc = decode_woff2_with_limit(woff2, tight_limit)
    assert_equal(ttc[0], 0x74)
    assert_equal(ttc[3], 0x66)
    assert_true(len(ttc) <= tight_limit)

    var scratch = GlyphScratch()
    var cs = CffScratch()
    var coords = List[Int16]()
    for k in range(2):
        var face_idx = 0 if k == 0 else num_fonts - 1
        var face = FontRef(ttc.copy(), UInt32(face_idx))
        var t = face.table_data(HMTX)
        assert_true(Bool(t))
        var hb = t.value().copy()
        assert_equal(len(hb), hmtx_orig_len)
        assert_equal(rd_u16(hb, 0), 600)
        assert_equal(rd_i16(hb, 4), 100)
        var pen = PathSink()
        _ = outline_glyph(face, UInt16(1), coords, scratch, cs, pen)
        assert_true(len(pen.cmds) != 0)

    var over_by_one = len(ttc) - 1
    assert_equal(dec_err(woff2, over_by_one), "SizeLimitExceeded limit=" + String(over_by_one))

    var distinct_coll = List[UInt8]()
    pu32(distinct_coll, 0x00010000)
    distinct_coll.append(4)
    for i in range(4):
        distinct_coll.append(4)
        pu32(distinct_coll, 0x00010000)
        ext(distinct_coll, bytes_of(0, 1, 2 + 2 * i, 3 + 2 * i))
    var t2 = List[TE]()
    t2.append(TE(1, len(head), -1, head.copy()))
    t2.append(TE(4, len(maxp), -1, maxp.copy()))
    for _ in range(4):
        t2.append(TE(10, 8192, len(glyf), glyf.copy()))
        t2.append(TE(11, loca_orig_len, 0, List[UInt8]()))
    var distinct_woff2 = build_woff2(0x74746366, 512, t2, distinct_coll, no_override())
    assert_equal(dec_err(distinct_woff2, 16 * 1024), "SizeLimitExceeded limit=" + String(16 * 1024))


# ---------------------------------------------------------------------------------------------
# sfnt.rs
# ---------------------------------------------------------------------------------------------


def reference_checksum(data: List[UInt8]) -> Int:
    var s = 0
    var n = len(data)
    var i = 0
    while i + 4 <= n:
        s = (s + ((Int(data[i]) << 24) | (Int(data[i + 1]) << 16) | (Int(data[i + 2]) << 8) | Int(data[i + 3]))) & 0xFFFFFFFF
        i += 4
    if i < n:
        var tail = List[UInt8](length=4, fill=0)
        for k in range(n - i):
            tail[k] = data[i + k]
        s = (s + rd_u32(tail, 0)) & 0xFFFFFFFF
    return s


def test_opentype_checksum_matches_reference_across_lengths() raises:
    var lens = List[Int]()
    for i in range(68):
        lens.append(i)
    lens.append(127)
    lens.append(128)
    lens.append(129)
    lens.append(255)
    lens.append(256)
    lens.append(257)
    lens.append(1024)
    for li in range(len(lens)):
        var n = lens[li]
        var pattern = List[UInt8](capacity=n)
        for i in range(n):
            pattern.append(UInt8(((i * 131 + n * 17) ^ 0xA5) & 0xFF))
        assert_equal(opentype_checksum(pattern, 0, len(pattern)), reference_checksum(pattern))
        var ones = List[UInt8](length=n, fill=0xFF)
        assert_equal(opentype_checksum(ones, 0, len(ones)), reference_checksum(ones))


def add_entry(mut ts: TableSet, tag: String, payload: List[UInt8]):
    var b = tag.as_bytes()
    ts.tag.append((Int(b[0]) << 24) | (Int(b[1]) << 16) | (Int(b[2]) << 8) | Int(b[3]))
    ts.orig_len.append(len(payload))
    ts.transform_len.append(0)
    ts.transformed.append(False)
    ts.raw_off.append(len(ts.decompressed))
    ts.raw_len.append(len(payload))
    ext(ts.decompressed, payload)


def borrowed(ts: TableSet, i: Int) -> MaterializedTable:
    return MaterializedTable(i, ts.tag[i], PAYLOAD_BORROWED, 0)


def test_assemble_sfnt_incremental_checksum_matches_full_scan() raises:
    var t_one = bytes_of(0x11)
    var t_three = bytes_of(0x22, 0x33, 0x44)
    var t_glyf = List[UInt8]()
    for i in range(67):
        t_glyf.append(UInt8(((i * 29) & 0xFF) ^ 0x5A))
    var t_head = List[UInt8](length=54, fill=0x7F)
    for i in range(8, 12):
        t_head[i] = 0
    var t_hhea = List[UInt8](length=36, fill=0xAB)
    var t_maxp = List[UInt8](length=32, fill=0xFF)
    var t_empty = List[UInt8]()

    var names = List[String]()
    names.append("aaa1")
    names.append("bbb3")
    names.append("glyf")
    names.append("head")
    names.append("hhea")
    names.append("maxp")
    names.append("zzzz")
    var payloads = List[List[UInt8]]()
    payloads.append(t_one.copy())
    payloads.append(t_three.copy())
    payloads.append(t_glyf.copy())
    payloads.append(t_head.copy())
    payloads.append(t_hhea.copy())
    payloads.append(t_maxp.copy())
    payloads.append(t_empty.copy())

    var ts = TableSet()
    var tables = List[MaterializedTable]()
    for i in range(len(names)):
        add_entry(ts, names[i], payloads[i])
        tables.append(borrowed(ts, i))
    var cache = ReconstructionCache(ts.count(), 4096)
    var sfnt = assemble_sfnt(0x00010000, tables, ts, cache, 4096)
    assert_equal(len(sfnt), 324)
    assert_equal(reference_checksum(sfnt), HEAD_CHECKSUM_MAGIC)

    var head_dir = 12 + 3 * 16
    assert_equal(sfnt[head_dir], UInt8(ord("h")))
    assert_equal(sfnt[head_dir + 3], UInt8(ord("d")))
    var head_off = rd_u32(sfnt, head_dir + 8)
    assert_equal(head_off, 200)

    var adj = rd_u32(sfnt, head_off + 8)
    var unadjusted = sfnt.copy()
    for i in range(head_off + 8, head_off + 12):
        unadjusted[i] = 0
    assert_equal(adj, (HEAD_CHECKSUM_MAGIC - reference_checksum(unadjusted)) & 0xFFFFFFFF)

    for i in range(len(names)):
        var dir = 12 + i * 16
        var nb = names[i].as_bytes()
        for k in range(4):
            assert_equal(sfnt[dir + k], nb[k])
        assert_equal(rd_u32(sfnt, dir + 4), reference_checksum(payloads[i]))

    var ts2 = TableSet()
    add_entry(ts2, "bbb3", t_three)
    var one = List[MaterializedTable]()
    one.append(borrowed(ts2, 0))
    var cache2 = ReconstructionCache(1, 4096)
    var no_head = assemble_sfnt(0x00010000, one, ts2, cache2, 4096)
    assert_equal(len(no_head), 12 + 16 + 4)
    assert_equal(no_head[28], 0x22)
    assert_equal(no_head[29], 0x33)
    assert_equal(no_head[30], 0x44)
    assert_equal(no_head[31], 0x00)


# ---------------------------------------------------------------------------------------------
# glyf.rs
# ---------------------------------------------------------------------------------------------


def make_hhea(n: Int, len_: Int = 36) -> List[UInt8]:
    var b = zeros(len_)
    if len_ >= 36:
        b[34] = UInt8((n >> 8) & 0xFF)
        b[35] = UInt8(n & 0xFF)
    return b^


def make_maxp(n: Int, len_: Int = 6) -> List[UInt8]:
    var b = zeros(len_)
    if len_ >= 6:
        b[4] = UInt8((n >> 8) & 0xFF)
        b[5] = UInt8(n & 0xFF)
    return b^


def hm(data: List[UInt8], hhea: List[UInt8], maxp: List[UInt8], x_mins: List[Int], max_bytes: Int) raises -> List[UInt8]:
    return reconstruct_hmtx(data, 0, len(data), hhea, 0, len(hhea), maxp, 0, len(maxp), x_mins, max_bytes)


def hm_err(data: List[UInt8], hhea: List[UInt8], maxp: List[UInt8], x_mins: List[Int], max_bytes: Int) -> String:
    try:
        _ = hm(data, hhea, maxp, x_mins, max_bytes)
        return "OK"
    except e:
        return String(e)


def pack_pairs(advances: List[Int], lsbs: List[Int], mono: List[Int]) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(len(advances)):
        pu16(out, advances[i])
        pu16(out, lsbs[i])
    for i in range(len(mono)):
        pu16(out, mono[i])
    return out^


def ints(*v: Int) -> List[Int]:
    var o = List[Int]()
    for x in v:
        o.append(x)
    return o^


def test_reconstruct_hmtx_matches_expected_across_flag_combos() raises:
    var hhea = make_hhea(3)
    var maxp = make_maxp(5)
    var x_mins = ints(10, -250, 32767, -1, -32768)
    var advances = ints(600, 0, 65535)
    var stream_prop = ints(-12, 340, 0)
    var stream_mono = ints(77, -888)

    var data_01 = bytes_of(0x01)
    for a in advances:
        pu16(data_01, a)
    for m in stream_mono:
        pu16(data_01, m)
    var data_02 = bytes_of(0x02)
    for a in advances:
        pu16(data_02, a)
    for m in stream_prop:
        pu16(data_02, m)
    var data_03 = bytes_of(0x03)
    for a in advances:
        pu16(data_03, a)

    assert_true(hm(data_01, hhea, maxp, x_mins, 16) == pack_pairs(advances, ints(10, -250, 32767), stream_mono))
    assert_true(hm(data_02, hhea, maxp, x_mins, 16) == pack_pairs(advances, stream_prop, ints(-1, -32768)))
    assert_true(hm(data_03, hhea, maxp, x_mins, 16) == pack_pairs(advances, ints(10, -250, 32767), ints(-1, -32768)))

    var hhea2 = make_hhea(2)
    var maxp2 = make_maxp(2)
    var x2 = ints(4, -9)
    var adv2 = ints(500, 600)
    var d01 = bytes_of(0x01)
    pu16(d01, 500)
    pu16(d01, 600)
    var d02 = bytes_of(0x02)
    pu16(d02, 500)
    pu16(d02, 600)
    pu16(d02, 15)
    pu16(d02, -20)
    var d03 = d01.copy()
    d03[0] = 0x03
    var empty = List[Int]()
    assert_true(hm(d01, hhea2, maxp2, x2, 8) == pack_pairs(adv2, x2, empty))
    assert_true(hm(d02, hhea2, maxp2, x2, 8) == pack_pairs(adv2, ints(15, -20), empty))
    assert_true(hm(d03, hhea2, maxp2, x2, 8) == pack_pairs(adv2, x2, empty))


def test_reconstruct_hmtx_rejects_invalid_flags_bounds_and_lengths() raises:
    var hhea = make_hhea(2)
    var maxp = make_maxp(3)
    var x_mins = ints(1, 2, 3)
    var inv = "InvalidTransform "
    var d03 = bytes_of(0x03)

    assert_equal(hm_err(d03, make_hhea(0, 35), maxp, x_mins, 64), inv + "hhea table shorter than 36 bytes")
    assert_equal(hm_err(d03, hhea, make_maxp(0, 5), x_mins, 64), inv + "maxp table shorter than 6 bytes")
    assert_equal(hm_err(d03, make_hhea(0), maxp, x_mins, 64), inv + "invalid hhea.numberOfHMetrics")
    assert_equal(hm_err(d03, make_hhea(4), maxp, x_mins, 64), inv + "invalid hhea.numberOfHMetrics")
    assert_equal(hm_err(d03, hhea, maxp, ints(1, 2), 64), inv + "glyf numGlyphs disagrees with maxp.numGlyphs")
    assert_equal(hm_err(List[UInt8](), hhea, maxp, x_mins, 64), "TruncatedInput")
    var bads = ints(0x00, 0x04, 0x05, 0x80, 0xFF)
    for b in bads:
        assert_equal(hm_err(bytes_of(b, 0, 0, 0, 0), hhea, maxp, x_mins, 64), inv + "invalid transformed hmtx flags")

    assert_equal(hm_err(d03, hhea, maxp, x_mins, 9), "SizeLimitExceeded limit=9")
    assert_equal(hm_err(bytes_of(0x03, 0, 1, 0), hhea, maxp, x_mins, 10), "TruncatedInput")
    assert_equal(hm_err(bytes_of(0x02, 0, 1, 0, 2, 0, 3, 0), hhea, maxp, x_mins, 10), "TruncatedInput")
    assert_equal(hm_err(bytes_of(0x01, 0, 1, 0, 2, 0), hhea, maxp, x_mins, 10), "TruncatedInput")

    var tr = inv + "trailing bytes in transformed hmtx"
    assert_equal(hm_err(bytes_of(0x01, 0, 1, 0, 2, 0, 3, 0xEE), hhea, maxp, x_mins, 10), tr)
    assert_equal(hm_err(bytes_of(0x02, 0, 1, 0, 2, 0, 3, 0, 4, 0xEE), hhea, maxp, x_mins, 10), tr)
    assert_equal(hm_err(bytes_of(0x03, 0, 1, 0, 2, 0xEE), hhea, maxp, x_mins, 10), tr)


# ---------------------------------------------------------------------------------------------
# glyf_fast_tests.rs
# ---------------------------------------------------------------------------------------------


struct SplitMix64(Movable):
    var s: UInt64

    def __init__(out self, seed: UInt64):
        self.s = seed

    def next_u64(mut self) -> UInt64:
        self.s = self.s + 0x9E3779B97F4A7C15
        var z = self.s
        z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) * 0x94D049BB133111EB
        return z ^ (z >> 31)

    def next_u8(mut self) -> Int:
        return Int(self.next_u64() & 0xFF)

    def next_range(mut self, bound: Int) -> Int:
        return Int(self.next_u64() % UInt64(bound))


struct Tri(Copyable, Movable):
    var dx: Int
    var dy: Int
    var on_curve: Bool

    def __init__(out self, dx: Int, dy: Int, on_curve: Bool):
        self.dx = dx
        self.dy = dy
        self.on_curve = on_curve


def ref_decode_triplet(flag: Int, mut cur: Cursor) raises -> Tri:
    var idx = flag & 0x7F
    var on_curve = (flag & 0x80) == 0
    var p = cur.data
    if idx < 10:
        var s = cur.read_bytes(1)
        var b0 = Int(p[unsafe_offset=s])
        var mag = ((idx >> 1) << 8) + b0
        return Tri(0, -mag if (idx & 1) == 0 else mag, on_curve)
    elif idx < 20:
        var k = idx - 10
        var s = cur.read_bytes(1)
        var b0 = Int(p[unsafe_offset=s])
        var mag = ((k >> 1) << 8) + b0
        return Tri(-mag if (k & 1) == 0 else mag, 0, on_curve)
    elif idx < 84:
        var k = idx - 20
        var s = cur.read_bytes(1)
        var b0 = Int(p[unsafe_offset=s])
        var dx_mag = 1 + (((k >> 4) & 3) << 4) + (b0 >> 4)
        var dy_mag = 1 + (((k >> 2) & 3) << 4) + (b0 & 0x0F)
        return Tri(-dx_mag if (k & 1) == 0 else dx_mag, -dy_mag if (k & 2) == 0 else dy_mag, on_curve)
    elif idx < 120:
        var k = idx - 84
        var s = cur.read_bytes(2)
        var b0 = Int(p[unsafe_offset=s])
        var b1 = Int(p[unsafe_offset=s + 1])
        var grp = k >> 2
        var dx_mag = 1 + (grp // 3) * 256 + b0
        var dy_mag = 1 + (grp % 3) * 256 + b1
        return Tri(-dx_mag if (k & 1) == 0 else dx_mag, -dy_mag if (k & 2) == 0 else dy_mag, on_curve)
    elif idx < 124:
        var k = idx - 120
        var s = cur.read_bytes(3)
        var b0 = Int(p[unsafe_offset=s])
        var b1 = Int(p[unsafe_offset=s + 1])
        var b2 = Int(p[unsafe_offset=s + 2])
        var dx_mag = (b0 << 4) | (b1 >> 4)
        var dy_mag = ((b1 & 0x0F) << 8) | b2
        return Tri(-dx_mag if (k & 1) == 0 else dx_mag, -dy_mag if (k & 2) == 0 else dy_mag, on_curve)
    else:
        var k = idx - 124
        var s = cur.read_bytes(4)
        var b0 = Int(p[unsafe_offset=s])
        var b1 = Int(p[unsafe_offset=s + 1])
        var b2 = Int(p[unsafe_offset=s + 2])
        var b3 = Int(p[unsafe_offset=s + 3])
        var dx_mag = (b0 << 8) | b1
        var dy_mag = (b2 << 8) | b3
        return Tri(-dx_mag if (k & 1) == 0 else dx_mag, -dy_mag if (k & 2) == 0 else dy_mag, on_curve)


struct Enc(Movable):
    var rle: List[UInt8]
    var xs: List[UInt8]
    var ys: List[UInt8]

    def __init__(out self):
        self.rle = List[UInt8]()
        self.xs = List[UInt8]()
        self.ys = List[UInt8]()


def ref_encode_points(points: List[Tri], overlap_simple: Bool) -> Enc:
    var raw_flags = List[Int]()
    var r = Enc()
    var prev_x = 0
    var prev_y = 0
    for i in range(len(points)):
        var dx = points[i].dx - prev_x
        var dy = points[i].dy - prev_y
        prev_x = points[i].dx
        prev_y = points[i].dy
        var f = TT_ON_CURVE if points[i].on_curve else 0
        if i == 0 and overlap_simple:
            f |= TT_OVERLAP_SIMPLE
        if dx == 0:
            f |= TT_X_SAME_OR_POS
        elif dx >= 1 and dx <= 255:
            f |= TT_X_SHORT | TT_X_SAME_OR_POS
            r.xs.append(UInt8(dx))
        elif dx >= -255 and dx <= -1:
            f |= TT_X_SHORT
            r.xs.append(UInt8(-dx))
        else:
            pu16(r.xs, dx)
        if dy == 0:
            f |= TT_Y_SAME_OR_POS
        elif dy >= 1 and dy <= 255:
            f |= TT_Y_SHORT | TT_Y_SAME_OR_POS
            r.ys.append(UInt8(dy))
        elif dy >= -255 and dy <= -1:
            f |= TT_Y_SHORT
            r.ys.append(UInt8(-dy))
        else:
            pu16(r.ys, dy)
        raw_flags.append(f)
    var i = 0
    while i < len(raw_flags):
        var flag = raw_flags[i]
        var run = 1
        while i + run < len(raw_flags) and raw_flags[i + run] == flag and run < 256:
            run += 1
        if run >= 3:
            r.rle.append(UInt8(flag | TT_REPEAT))
            r.rle.append(UInt8(run - 1))
        else:
            for _ in range(run):
                r.rle.append(UInt8(flag))
        i += run
    return r^


def push_255_u16(mut out: List[UInt8], v: Int):
    if v < 253:
        out.append(UInt8(v))
    elif v < 506:
        out.append(255)
        out.append(UInt8(v - 253))
    elif v < 759:
        out.append(254)
        out.append(UInt8(v - 506))
    else:
        out.append(253)
        pu16(out, v)


struct Enc16(Movable):
    var flag: Int
    var pay: List[UInt8]

    def __init__(out self, flag: Int, var pay: List[UInt8]):
        self.flag = flag
        self.pay = pay^


def encode_triplet_16(dx: Int, dy: Int, on_curve: Bool) -> Enc16:
    var k = (1 if dx >= 0 else 0) | ((1 if dy >= 0 else 0) << 1)
    var flag = (124 + k) | (0 if on_curve else 0x80)
    var ax = dx if dx >= 0 else -dx
    var ay = dy if dy >= 0 else -dy
    var pay = List[UInt8]()
    pay.append(UInt8((ax >> 8) & 0xFF))
    pay.append(UInt8(ax & 0xFF))
    pay.append(UInt8((ay >> 8) & 0xFF))
    pay.append(UInt8(ay & 0xFF))
    return Enc16(flag, pay^)


def pack_transformed_glyf(
    num_glyphs: Int,
    index_format: Int,
    n_contour: List[UInt8],
    n_points: List[UInt8],
    flags: List[UInt8],
    glyph_stream: List[UInt8],
    bbox: List[UInt8],
    overlap: List[UInt8],
) -> List[UInt8]:
    var out = List[UInt8]()
    var lens = List[Int]()
    lens.append(len(n_contour))
    lens.append(len(n_points))
    lens.append(len(flags))
    lens.append(len(glyph_stream))
    lens.append(0)
    lens.append(len(bbox))
    lens.append(0)
    pack_glyf_header(out, 1 if len(overlap) != 0 else 0, num_glyphs, index_format, lens)
    ext(out, n_contour)
    ext(out, n_points)
    ext(out, flags)
    ext(out, glyph_stream)
    ext(out, bbox)
    ext(out, overlap)
    return out^


def glyf_err(raw: List[UInt8], loca_len: Int, max_bytes: Int) -> String:
    try:
        _ = reconstruct_glyf_and_loca(raw, 0, len(raw), loca_len, max_bytes)
        return "OK"
    except e:
        return String(e)


def test_triplet_lut_is_512_bytes_and_matches_reference_exhaustively() raises:
    var lut = build_triplet_lut()
    assert_equal(len(lut), 128)
    for idx in range(128):
        var spec = Int(lut[idx])
        var n_bytes = spec & 7
        var layout = (spec >> 3) & 7
        var expected: Int
        if layout <= 2:
            expected = 1
        elif layout == 3:
            expected = 2
        elif layout == 4:
            expected = 3
        elif layout == 5:
            expected = 4
        else:
            expected = -1
        assert_equal(n_bytes, expected)
        assert_true(((spec >> 8) & 0x7FF) <= 1024 and ((spec >> 19) & 0x7FF) <= 1024)

    var boundary = bytes_of(0x00, 0x01, 0x0F, 0x10, 0x7F, 0x80, 0xFE, 0xFF)
    for flag in range(256):
        var n = Int(lut[flag & 0x7F]) & 7
        var total = 1 << (n * 3)
        var payload = zeros(4)
        for combo in range(total):
            for lane in range(n):
                payload[lane] = boundary[(combo >> (lane * 3)) & 7]
            var c_ref = Cursor(payload, 0, n)
            var c_lut = Cursor(payload, 0, n)
            var a = decode_triplet(lut, flag, c_lut)
            var b = ref_decode_triplet(flag, c_ref)
            assert_equal(a.dx, b.dx)
            assert_equal(a.dy, b.dy)
            assert_equal(a.on_curve, b.on_curve)
            assert_equal(c_lut.pos, n)
            assert_equal(c_ref.pos, n)
        for short_len in range(n):
            var c1 = Cursor(payload, 0, short_len)
            var c2 = Cursor(payload, 0, short_len)
            var got1 = String("OK")
            var got2 = String("OK")
            try:
                _ = decode_triplet(lut, flag, c1)
            except e:
                got1 = String(e)
            try:
                _ = ref_decode_triplet(flag, c2)
            except e:
                got2 = String(e)
            assert_equal(got1, "TruncatedInput")
            assert_equal(got2, "TruncatedInput")


def test_fused_point_decode_handles_empty_deltas_and_rle_boundaries() raises:
    var lut = build_triplet_lut()
    var rle = bytes_of(0xAA)
    var xs = bytes_of(0xBB)
    var ys = bytes_of(0xCC)
    var empty = List[UInt8]()
    var c1 = Cursor(empty, 0, 0)
    var c2 = Cursor(empty, 0, 0)
    var bb0 = decode_simple_glyph_points(lut, 0, True, c1, c2, rle, xs, ys, empty)
    assert_true(bb0.x_min == 0 and bb0.y_min == 0 and bb0.x_max == 0 and bb0.y_max == 0)
    assert_true(len(rle) == 0 and len(xs) == 0 and len(ys) == 0)

    var vals = ints(-32768, -256, -255, -1, 0, 1, 255, 256, 32767)
    for dx in vals:
        for dy in vals:
            var e = encode_triplet_16(dx, dy, True)
            var fl = bytes_of(e.flag)
            var fc = Cursor(fl, 0, 1)
            var gc = Cursor(e.pay, 0, 4)
            var bbox = decode_simple_glyph_points(lut, 1, False, fc, gc, rle, xs, ys, fl)
            assert_true(bbox.x_min == dx and bbox.y_min == dy and bbox.x_max == dx and bbox.y_max == dy)
            var pts = List[Tri]()
            pts.append(Tri(dx, dy, True))
            var r = ref_encode_points(pts, False)
            assert_true(rle == r.rle and xs == r.xs and ys == r.ys)
            _ = len(fl) + len(e.pay)  # keep the Cursor backing lists alive

    var bads = ints(-2147483648, -32769, 32768)
    for bad in bads:
        var scratch = List[UInt8]()
        var got = String("OK")
        try:
            _ = encode_delta(bad, TT_X_SHORT, TT_X_SAME_OR_POS, scratch, "overflow")
        except e:
            got = String(e)
        assert_equal(got, "InvalidTransform overflow")

    var runs = ints(1, 2, 3, 4, 254, 255, 256, 257, 258, 259, 511, 512, 513)
    for run in runs:
        for oc in range(2):
            var on_curve = oc == 1
            for ov in range(2):
                var overlap = ov == 1
                for w in range(2):
                    var wide = w == 1
                    var flags = List[UInt8]()
                    var gs = List[UInt8]()
                    var pts = List[Tri]()
                    var x = 0
                    var y = 0
                    for k in range(run):
                        var dx = 1
                        var dy = 0
                        if wide:
                            dx = 300 if (k & 1) == 0 else -300
                            dy = dx
                        var e = encode_triplet_16(dx, dy, on_curve)
                        flags.append(UInt8(e.flag))
                        ext(gs, e.pay)
                        x += dx
                        y += dy
                        pts.append(Tri(x, y, on_curve))
                    var fc = Cursor(flags, 0, len(flags))
                    var gc = Cursor(gs, 0, len(gs))
                    var got = decode_simple_glyph_points(lut, run, overlap, fc, gc, rle, xs, ys, flags)
                    var r = ref_encode_points(pts, overlap)
                    assert_true(rle == r.rle and xs == r.xs and ys == r.ys)
                    _ = len(flags) + len(gs)  # keep the Cursor backing lists alive
                    var mn = pts[0].dx
                    var mx = pts[0].dx
                    for q in range(len(pts)):
                        mn = min(mn, pts[q].dx)
                        mx = max(mx, pts[q].dx)
                    assert_equal(got.x_min, mn)
                    assert_equal(got.x_max, mx)
                    if (not on_curve) and (not overlap) and wide:
                        if run == 1:
                            assert_true(rle == bytes_of(0x00))
                        elif run == 2:
                            assert_true(rle == bytes_of(0x00, 0x00))
                        elif run == 3:
                            assert_true(rle == bytes_of(TT_REPEAT, 2))
                        elif run == 256:
                            assert_true(rle == bytes_of(TT_REPEAT, 255))
                        elif run == 257:
                            assert_true(rle == bytes_of(TT_REPEAT, 255, 0x00))
                        elif run == 512:
                            assert_true(rle == bytes_of(TT_REPEAT, 255, TT_REPEAT, 255))


def test_reconstruct_glyf_checks_overflow_bbox_overlap_and_size_limit() raises:
    var inv = "InvalidTransform "
    var cases = List[List[Int]]()
    cases.append(ints(-32769, 0))
    cases.append(ints(32768, 0))
    cases.append(ints(0, -32769))
    cases.append(ints(0, 32768))
    for c in cases:
        var e = encode_triplet_16(c[0], c[1], True)
        var gs = e.pay.copy()
        gs.append(0)
        var nc = List[UInt8]()
        pu16(nc, 1)
        var g = pack_transformed_glyf(1, 0, nc, bytes_of(1), bytes_of(e.flag), gs, zeros(4), List[UInt8]())
        assert_equal(glyf_err(g, 0, 1024), inv + "glyph coordinate outside i16 range")

    var cases2 = List[List[Int]]()
    cases2.append(ints(-20000, 40000, 0, 0, 0))
    cases2.append(ints(20000, -40000, 0, 0, 0))
    cases2.append(ints(-32768, 65535, 0, 0, 0))
    cases2.append(ints(0, 0, -20000, 40000, 1))
    cases2.append(ints(0, 0, 32767, -65535, 1))
    for c in cases2:
        var e0 = encode_triplet_16(c[0], c[2], True)
        var e1 = encode_triplet_16(c[1], c[3], True)
        var gs = List[UInt8]()
        ext(gs, e0.pay)
        ext(gs, e1.pay)
        gs.append(0)
        var nc = List[UInt8]()
        pu16(nc, 1)
        var g = pack_transformed_glyf(1, 0, nc, bytes_of(2), bytes_of(e0.flag, e1.flag), gs, zeros(4), List[UInt8]())
        var msg = "glyph dx delta outside i16 range" if c[4] == 0 else "glyph dy delta outside i16 range"
        assert_equal(glyf_err(g, 0, 1024), inv + msg)

    var nc0 = List[UInt8]()
    pu16(nc0, 0)
    var bad_empty = pack_transformed_glyf(
        1, 0, nc0, List[UInt8](), List[UInt8](), List[UInt8](), bytes_of(0x80, 0, 0, 0), List[UInt8]()
    )
    assert_equal(glyf_err(bad_empty, 0, 1024), inv + "empty glyph must not have explicit bbox")

    var nc = List[UInt8]()
    var np = List[UInt8]()
    var fl = List[UInt8]()
    var gs = List[UInt8]()
    for gid in range(10):
        pu16(nc, 1)
        np.append(3)
        ext(fl, bytes_of(11, 11, 11))
        ext(gs, bytes_of(gid + 1, 2, 2, 0))
    var bb = bytes_of(0x40, 0, 0, 0)
    for v in ints(-50, -25, 400, 500):
        pu16(bb, v)
    var overlap_bm = bytes_of(0x81, 0xC0)
    var raw = pack_transformed_glyf(10, 0, nc, np, fl, gs, bb, overlap_bm)
    var rg = reconstruct_glyf_and_loca(raw, 0, len(raw), 22, 1024)
    assert_equal(rg.x_mins[0], 1)
    assert_equal(rg.x_mins[1], -50)
    var want = bytes_of(0, 1, 0, 1, 0, 0, 0, 5, 0, 0)
    for i in range(10):
        assert_equal(rg.glyf[i], want[i])
    var base_flag = TT_ON_CURVE | TT_X_SHORT | TT_X_SAME_OR_POS | TT_Y_SAME_OR_POS
    for gid in range(10):
        var off = rd_u16(rg.loca, gid * 2) * 2
        var first_flag = Int(rg.glyf[off + 14])
        var flagged = gid == 0 or gid == 7 or gid == 8 or gid == 9
        assert_equal((first_flag & TT_OVERLAP_SIMPLE) != 0, flagged)
        if flagged:
            assert_equal(first_flag, base_flag | TT_OVERLAP_SIMPLE)
            assert_equal(Int(rg.glyf[off + 15]), base_flag)
            assert_equal(Int(rg.glyf[off + 16]), base_flag)
        else:
            assert_equal(first_flag, base_flag | TT_REPEAT)
            assert_equal(Int(rg.glyf[off + 15]), 2)

    var exact = len(rg.glyf) + len(rg.loca)
    assert_equal(glyf_err(raw, 22, exact), "OK")
    assert_equal(glyf_err(raw, 22, exact - 1), "SizeLimitExceeded limit=" + String(exact - 1))


def test_batched_loca_and_hmtx_match_across_256_byte_boundaries() raises:
    var ngs = ints(1, 62, 63, 64, 65, 126, 127, 128, 129, 255, 256)
    for ng in ngs:
        for ifmt in range(2):
            var align = 2 if ifmt == 0 else 4
            var nc = List[UInt8]()
            var np = List[UInt8]()
            var fl = List[UInt8]()
            var gs = List[UInt8]()
            var expected_offs = List[Int]()
            var cur_off = 0
            for gid in range(ng):
                expected_offs.append(cur_off)
                if gid % 3 == 0:
                    pu16(nc, 0)
                else:
                    pu16(nc, 1)
                    np.append(1)
                    fl.append(11)
                    ext(gs, bytes_of(7, 0))
                    cur_off += ((16 + align - 1) // align) * align
            expected_offs.append(cur_off)
            var bb = zeros(((ng + 31) // 32) * 4)
            var raw = pack_transformed_glyf(ng, ifmt, nc, np, fl, gs, bb, List[UInt8]())
            var rg = reconstruct_glyf_and_loca(raw, 0, len(raw), (ng + 1) * align, 1 << 20)
            assert_equal(rg.index_format, ifmt)
            for i in range(len(expected_offs)):
                var got: Int
                if ifmt == 0:
                    got = rd_u16(rg.loca, i * 2) * 2
                else:
                    got = rd_u32(rg.loca, i * 4)
                assert_equal(got, expected_offs[i])

    var ng = 130
    var nc = List[UInt8]()
    var np = List[UInt8]()
    var fl = List[UInt8]()
    var gs = List[UInt8]()
    for _ in range(ng):
        pu16(nc, 1)
        push_255_u16(np, 600)
        for k in range(600):
            var e = encode_triplet_16(1 if (k & 1) == 0 else -1, 0, True)
            fl.append(UInt8(e.flag))
            ext(gs, e.pay)
        gs.append(0)
    var bb = zeros(20)
    var raw = pack_transformed_glyf(ng, 0, nc, np, fl, gs, bb, List[UInt8]())
    var rg = reconstruct_glyf_and_loca(raw, 0, len(raw), (ng + 1) * 2, 1 << 22)
    assert_equal(rg.index_format, 1)
    assert_true(len(rg.glyf) > 65535 * 2)
    assert_equal(len(rg.loca), (ng + 1) * 4)
    assert_equal(rd_u32(rg.loca, len(rg.loca) - 4), len(rg.glyf))

    var rng = SplitMix64(0x123456789ABCDEF0)
    for nh in ints(1, 62, 63, 64, 65, 128, 129):
        for mc in ints(0, 1, 2, 3, 127, 128, 129):
            var ng2 = nh + mc
            var hhea = make_hhea(nh)
            var maxp = make_maxp(ng2)
            var x_mins = List[Int]()
            var advs = List[Int]()
            var pls = List[Int]()
            var mls = List[Int]()
            for _ in range(ng2):
                var v = Int(rng.next_u64() & 0xFFFF)
                x_mins.append(v - 0x10000 if v >= 0x8000 else v)
            for _ in range(nh):
                advs.append(Int(rng.next_u64() & 0xFFFF))
            for _ in range(nh):
                var v = Int(rng.next_u64() & 0xFFFF)
                pls.append(v - 0x10000 if v >= 0x8000 else v)
            for _ in range(mc):
                var v = Int(rng.next_u64() & 0xFFFF)
                mls.append(v - 0x10000 if v >= 0x8000 else v)
            for flag in ints(1, 2, 3):
                var data = bytes_of(flag)
                for a in advs:
                    pu16(data, a)
                if (flag & 1) == 0:
                    for l in pls:
                        pu16(data, l)
                if (flag & 2) == 0:
                    for l in mls:
                        pu16(data, l)
                var want = List[UInt8]()
                for i in range(nh):
                    pu16(want, advs[i])
                    pu16(want, x_mins[i] if (flag & 1) != 0 else pls[i])
                for i in range(mc):
                    pu16(want, x_mins[nh + i] if (flag & 2) != 0 else mls[i])
                assert_true(hm(data, hhea, maxp, x_mins, len(want)) == want)

    var out = List[UInt8]()
    var batch = ByteBatch()
    batch.flush(out)
    assert_true(len(out) == 0)


def test_fused_point_decode_matches_reference_on_10000_seeded_glyphs() raises:
    var lut = build_triplet_lut()
    var rng = SplitMix64(0xCAFEBABEDEADBEEF)
    var rle = List[UInt8]()
    var xs = List[UInt8]()
    var ys = List[UInt8]()
    for _ in range(10000):
        var count = 1 + rng.next_range(32)
        var overlap = (rng.next_u8() & 1) != 0
        var flags = List[UInt8]()
        var gs = List[UInt8]()
        var pts = List[Tri]()
        var x = 0
        var y = 0
        for _ in range(count):
            var flag = rng.next_u8()
            var pay = bytes_of(rng.next_u8(), rng.next_u8(), rng.next_u8(), rng.next_u8())
            var n = Int(lut[flag & 0x7F]) & 7
            var pc = Cursor(pay, 0, n)
            var t = ref_decode_triplet(flag, pc)
            var dx = t.dx
            var dy = t.dy
            var on_curve = t.on_curve
            var ok = (x + dx >= -32768 and x + dx <= 32767 and y + dy >= -32768 and y + dy <= 32767)
            ok = ok and dx >= -32768 and dx <= 32767 and dy >= -32768 and dy <= 32767
            if not ok:
                # Rust `-x / 2` truncates toward zero, as does `Int.__floordiv__`-free manual form here.
                var hx = -x
                var hy = -y
                var ex = -((-hx) // 2) if hx < 0 else hx // 2
                var ey = -((-hy) // 2) if hy < 0 else hy // 2
                var e = encode_triplet_16(ex, ey, (flag & 0x80) == 0)
                flag = e.flag
                pay = e.pay.copy()
                n = 4
                var pc2 = Cursor(pay, 0, 4)
                var t2 = ref_decode_triplet(flag, pc2)
                dx = t2.dx
                dy = t2.dy
                on_curve = t2.on_curve
            x += dx
            y += dy
            flags.append(UInt8(flag))
            for k in range(n):
                gs.append(pay[k])
            pts.append(Tri(x, y, on_curve))
        var fc = Cursor(flags, 0, len(flags))
        var gc = Cursor(gs, 0, len(gs))
        var got = decode_simple_glyph_points(lut, count, overlap, fc, gc, rle, xs, ys, flags)
        var x_min = pts[0].dx
        var x_max = pts[0].dx
        var y_min = pts[0].dy
        var y_max = pts[0].dy
        for q in range(len(pts)):
            x_min = min(x_min, pts[q].dx)
            x_max = max(x_max, pts[q].dx)
            y_min = min(y_min, pts[q].dy)
            y_max = max(y_max, pts[q].dy)
        assert_true(got.x_min == x_min and got.y_min == y_min and got.x_max == x_max and got.y_max == y_max)
        var r = ref_encode_points(pts, overlap)
        assert_true(rle == r.rle and xs == r.xs and ys == r.ys)
        _ = len(flags) + len(gs)  # keep the Cursor backing lists alive


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
