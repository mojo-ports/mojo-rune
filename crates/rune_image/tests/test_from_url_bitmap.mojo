# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/from_url/bitmap_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports the 4 upstream tests of `from_url/bitmap_tests.rs` (header opacity probe): JPEG, PNG, WebP, BMP
and the other formats. The `WebBitmap` (wasm-only) has no tests upstream.

Run with `pixi run mojo run --Werror --fp-mode contract=off -I crates -I port` on this file."""

from std.testing import assert_true, assert_false, TestSuite
from rune_image.from_url.bitmap import header_proven_opaque


@fieldwise_init
struct Chunk(Copyable, Movable):
    var kind: String
    var data: List[UInt8]


def ascii(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for c in s.as_bytes():
        out.append(c)
    return out^


def be32(v: Int) -> List[UInt8]:
    return [UInt8((v >> 24) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)]


def le32(v: Int) -> List[UInt8]:
    return [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)]


def le16(v: Int) -> List[UInt8]:
    return [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)]


def concat(mut out: List[UInt8], more: List[UInt8]):
    for b in more:
        out.append(b)


def push_png_chunk(mut out: List[UInt8], kind: String, data: List[UInt8]):
    concat(out, be32(len(data)))
    concat(out, ascii(kind))
    concat(out, data)
    concat(out, [0, 0, 0, 0])


def png_sig() -> List[UInt8]:
    return [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]


def make_png(color_type: UInt8, extra: List[Chunk], include_idat: Bool) -> List[UInt8]:
    var out = png_sig()
    var ihdr = List[UInt8]()
    for _ in range(13):
        ihdr.append(0)
    ihdr[3] = 1  # width = 1
    ihdr[7] = 1  # height = 1
    ihdr[8] = 8  # bit depth = 8
    ihdr[9] = color_type
    push_png_chunk(out, "IHDR", ihdr)
    for c in extra:
        push_png_chunk(out, c.kind, c.data)
    if include_idat:
        push_png_chunk(out, "IDAT", [0])
    push_png_chunk(out, "IEND", List[UInt8]())
    return out^


def make_webp(chunks: List[Chunk]) -> List[UInt8]:
    var body = ascii("WEBP")
    for c in chunks:
        concat(body, ascii(c.kind))
        concat(body, le32(len(c.data)))
        concat(body, c.data)
        if (len(c.data) & 1) == 1:
            body.append(0)
    var out = ascii("RIFF")
    concat(out, le32(len(body)))
    concat(out, body)
    return out^


def vp8_keyframe_payload() -> List[UInt8]:
    return [0x00, 0x00, 0x00, 0x9D, 0x01, 0x2A, 0x10, 0x00, 0x10, 0x00]


def vp8l_payload(alpha_is_used: Bool, version: Int) -> List[UInt8]:
    var bits = 0  # 1x1
    if alpha_is_used:
        bits |= 1 << 28
    bits |= (version & 0x07) << 29
    var le = le32(bits)
    return [0x2F, le[0], le[1], le[2], le[3]]


def make_bmp(dib_size: Int, bpp: Int, compression: Int, total_len: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for _ in range(total_len):
        out.append(0)
    if total_len >= 2:
        out[0] = UInt8(ord("B"))
        out[1] = UInt8(ord("M"))
    if total_len >= 18:
        var d = le32(dib_size)
        for i in range(4):
            out[14 + i] = d[i]
    if total_len >= 30:
        var p = le16(bpp)
        out[28] = p[0]
        out[29] = p[1]
    if total_len >= 34:
        var c = le32(compression)
        for i in range(4):
            out[30 + i] = c[i]
    return out^


def chunk(kind: String, data: List[UInt8]) -> Chunk:
    return Chunk(kind, data.copy())


def avif_head() -> List[UInt8]:
    var out: List[UInt8] = [0x00, 0x00, 0x00, 0x1C]
    concat(out, ascii("ftypavif"))
    return out^


def test_jpeg_is_proven_opaque() raises:
    assert_true(header_proven_opaque([0xFF, 0xD8]))
    assert_true(header_proven_opaque([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10]))
    assert_false(header_proven_opaque([0xFF]))
    assert_false(header_proven_opaque(List[UInt8]()))


def test_png_opacity_rules() raises:
    for ct in [UInt8(0), UInt8(2), UInt8(3)]:
        assert_true(header_proven_opaque(make_png(ct, List[Chunk](), True)), "color_type opaque")
        var anc = List[Chunk]()
        anc.append(chunk("gAMA", [0, 0, 0, 0]))
        anc.append(chunk("PLTE", [0, 0, 0]))
        assert_true(header_proven_opaque(make_png(ct, anc, True)), "color_type with ancillary chunks")
        var trns = List[Chunk]()
        trns.append(chunk("tRNS", [0]))
        assert_false(header_proven_opaque(make_png(ct, trns, True)), "tRNS must be false")
        assert_false(header_proven_opaque(make_png(ct, List[Chunk](), False)), "without IDAT must be false")

    for ct in [UInt8(1), UInt8(4), UInt8(5), UInt8(6), UInt8(7), UInt8(255)]:
        assert_false(header_proven_opaque(make_png(ct, List[Chunk](), True)), "other color types must be false")

    # Truncated before IDAT CRC finishes.
    var truncated = make_png(2, List[Chunk](), True)
    truncated.resize(8 + 25 + 10, 0)  # IHDR (25 B) + partial IDAT header/crc
    assert_false(header_proven_opaque(truncated))

    # Wrong first chunk.
    var bad_first = png_sig()
    push_png_chunk(bad_first, "IDAT", [0])
    assert_false(header_proven_opaque(bad_first))

    # Wrong IHDR length.
    var bad_ihdr_len = png_sig()
    var zeros12 = List[UInt8]()
    for _ in range(12):
        zeros12.append(0)
    push_png_chunk(bad_ihdr_len, "IHDR", zeros12)
    push_png_chunk(bad_ihdr_len, "IDAT", [0])
    assert_false(header_proven_opaque(bad_ihdr_len))

    # Duplicate IHDR.
    var zeros13 = List[UInt8]()
    for _ in range(13):
        zeros13.append(0)
    var dup = List[Chunk]()
    dup.append(chunk("IHDR", zeros13))
    assert_false(header_proven_opaque(make_png(2, dup, True)))

    # Chunk limit boundary: IHDR (1) + 4094 tEXt + IDAT (1) = 4096 chunks -> true.
    var at_limit = List[Chunk]()
    for _ in range(4094):
        at_limit.append(chunk("tEXt", List[UInt8]()))
    assert_true(header_proven_opaque(make_png(2, at_limit, True)))
    # 4095 tEXt pushes IDAT to chunk #4097 -> false.
    var over_limit = List[Chunk]()
    for _ in range(4095):
        over_limit.append(chunk("tEXt", List[UInt8]()))
    assert_false(header_proven_opaque(make_png(2, over_limit, True)))

    # Oversized PNG chunk length (> 0x7FFF_FFFF) must reject cleanly.
    var huge_len = png_sig()
    concat(huge_len, [0x80, 0x00, 0x00, 0x00])
    concat(huge_len, ascii("IHDR"))
    for _ in range(32):
        huge_len.append(0)
    assert_false(header_proven_opaque(huge_len))


def test_webp_opacity_rules() raises:
    var vp8 = vp8_keyframe_payload()
    var one_vp8 = List[Chunk]()
    one_vp8.append(chunk("VP8 ", vp8.copy()))
    assert_true(header_proven_opaque(make_webp(one_vp8)))

    # Odd-length VP8 payload (padded to even in RIFF).
    var vp8_odd = vp8.copy()
    vp8_odd.append(0x42)
    var odd_chunks = List[Chunk]()
    odd_chunks.append(chunk("VP8 ", vp8_odd))
    assert_true(header_proven_opaque(make_webp(odd_chunks)))

    # Invalid VP8 start code, and a too-short VP8 payload.
    var bad_vp8 = vp8.copy()
    bad_vp8[0] = 1
    var bad_chunks = List[Chunk]()
    bad_chunks.append(chunk("VP8 ", bad_vp8))
    assert_false(header_proven_opaque(make_webp(bad_chunks)))
    var short_chunks = List[Chunk]()
    short_chunks.append(chunk("VP8 ", [0, 0, 0, 0, 0, 0, 0, 0, 0]))
    assert_false(header_proven_opaque(make_webp(short_chunks)))

    # VP8L bit-28 `alpha_is_used` is advisory, so ALL VP8L files return false.
    var vp8l_no_alpha = vp8l_payload(False, 0)
    var vp8l_alpha = vp8l_payload(True, 0)
    var vp8l_bad_ver = vp8l_payload(False, 1)
    var c1 = List[Chunk]()
    c1.append(chunk("VP8L", vp8l_no_alpha.copy()))
    assert_false(header_proven_opaque(make_webp(c1)))
    var c2 = List[Chunk]()
    c2.append(chunk("VP8L", vp8l_alpha.copy()))
    assert_false(header_proven_opaque(make_webp(c2)))
    var c3 = List[Chunk]()
    c3.append(chunk("VP8L", vp8l_bad_ver.copy()))
    assert_false(header_proven_opaque(make_webp(c3)))
    var c4 = List[Chunk]()
    c4.append(chunk("VP8L", [0x00, 0, 0, 0, 0]))
    assert_false(header_proven_opaque(make_webp(c4)))

    # VP8X opaque: ICCP/EXIF/XMP bits allowed; 0x12 alpha|anim bits disallowed; must contain VP8.
    var vp8x_ok: List[UInt8] = [0x20 | 0x08 | 0x04, 0, 0, 0, 0, 0, 0, 0, 0, 0]
    var x1 = List[Chunk]()
    x1.append(chunk("VP8X", vp8x_ok.copy()))
    x1.append(chunk("VP8 ", vp8.copy()))
    assert_true(header_proven_opaque(make_webp(x1)))
    var x2 = List[Chunk]()
    x2.append(chunk("VP8X", vp8x_ok.copy()))
    x2.append(chunk("EXIF", [1, 2, 3]))
    x2.append(chunk("VP8 ", vp8.copy()))
    assert_true(header_proven_opaque(make_webp(x2)))
    var x3 = List[Chunk]()
    x3.append(chunk("VP8X", vp8x_ok.copy()))
    x3.append(chunk("EXIF", [1, 2, 3]))
    x3.append(chunk("VP8L", vp8l_no_alpha.copy()))
    assert_false(header_proven_opaque(make_webp(x3)))
    var x4 = List[Chunk]()
    x4.append(chunk("VP8X", vp8x_ok.copy()))
    x4.append(chunk("VP8 ", vp8.copy()))
    x4.append(chunk("VP8L", vp8l_no_alpha.copy()))
    assert_false(header_proven_opaque(make_webp(x4)))

    # VP8X with alpha flag (0x10) or animation flag (0x02).
    var vp8x_alpha: List[UInt8] = [0x10, 0, 0, 0, 0, 0, 0, 0, 0, 0]
    var y1 = List[Chunk]()
    y1.append(chunk("VP8X", vp8x_alpha))
    y1.append(chunk("VP8 ", vp8.copy()))
    assert_false(header_proven_opaque(make_webp(y1)))
    var vp8x_anim: List[UInt8] = [0x02, 0, 0, 0, 0, 0, 0, 0, 0, 0]
    var y2 = List[Chunk]()
    y2.append(chunk("VP8X", vp8x_anim))
    y2.append(chunk("VP8 ", vp8.copy()))
    assert_false(header_proven_opaque(make_webp(y2)))

    # VP8X without flag but containing ALPH, ANIM, ANMF, or VP8L.
    var z1 = List[Chunk]()
    z1.append(chunk("VP8X", vp8x_ok.copy()))
    z1.append(chunk("ALPH", [0]))
    z1.append(chunk("VP8 ", vp8.copy()))
    assert_false(header_proven_opaque(make_webp(z1)))
    var z2 = List[Chunk]()
    z2.append(chunk("VP8X", vp8x_ok.copy()))
    z2.append(chunk("ANIM", [0, 0, 0, 0, 0, 0]))
    z2.append(chunk("VP8 ", vp8.copy()))
    assert_false(header_proven_opaque(make_webp(z2)))
    var z3 = List[Chunk]()
    z3.append(chunk("VP8X", vp8x_ok.copy()))
    z3.append(chunk("ANMF", List[UInt8](length=16, fill=0)))
    assert_false(header_proven_opaque(make_webp(z3)))
    var z4 = List[Chunk]()
    z4.append(chunk("VP8X", vp8x_ok.copy()))
    z4.append(chunk("VP8L", vp8l_alpha.copy()))
    assert_false(header_proven_opaque(make_webp(z4)))

    # VP8X with no VP8 image chunk, or a wrong payload size.
    var w1 = List[Chunk]()
    w1.append(chunk("VP8X", vp8x_ok.copy()))
    assert_false(header_proven_opaque(make_webp(w1)))
    var w2 = List[Chunk]()
    w2.append(chunk("VP8X", vp8x_ok.copy()))
    w2.append(chunk("EXIF", [1, 2, 3]))
    assert_false(header_proven_opaque(make_webp(w2)))
    var w3 = List[Chunk]()
    w3.append(chunk("VP8X", List[UInt8](length=9, fill=0)))
    w3.append(chunk("VP8 ", vp8.copy()))
    assert_false(header_proven_opaque(make_webp(w3)))

    # Unclean RIFF (trailing byte or truncated).
    var clean = List[Chunk]()
    clean.append(chunk("VP8 ", vp8.copy()))
    var trailing = make_webp(clean.copy())
    trailing.append(0)
    assert_false(header_proven_opaque(trailing))
    var truncated_webp = make_webp(clean)
    _ = truncated_webp.pop()
    assert_false(header_proven_opaque(truncated_webp))


def test_bmp_and_other_formats_opacity_rules() raises:
    for bpp in [1, 4, 8, 24]:
        assert_true(header_proven_opaque(make_bmp(40, bpp, 0, 54)), "BI_RGB")
        assert_true(header_proven_opaque(make_bmp(124, bpp, 0, 138)), "V5 BI_RGB")
    # 16bpp, 32bpp, compressed, too short, BITMAPCOREHEADER (12), or truncated DIB.
    assert_false(header_proven_opaque(make_bmp(40, 16, 0, 54)))
    assert_false(header_proven_opaque(make_bmp(40, 32, 0, 54)))
    assert_false(header_proven_opaque(make_bmp(40, 24, 3, 54)))  # BI_BITFIELDS
    assert_false(header_proven_opaque(make_bmp(40, 8, 1, 54)))  # BI_RLE8
    assert_false(header_proven_opaque(make_bmp(12, 24, 0, 54)))
    assert_false(header_proven_opaque(make_bmp(40, 24, 0, 53)))
    assert_false(header_proven_opaque(make_bmp(108, 24, 0, 100)))

    # GIF, AVIF, SVG, ICO, random bytes are conservatively false.
    assert_false(header_proven_opaque(ascii("GIF89a\x01\x00\x01\x00")))
    assert_false(header_proven_opaque(avif_head()))
    assert_false(header_proven_opaque(ascii("<svg xmlns=\"http://www.w3.org/2000/svg\"/>")))
    assert_false(header_proven_opaque([0x00, 0x00, 0x01, 0x00, 0x01, 0x00]))
    assert_false(header_proven_opaque(ascii("not an image")))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
