# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/probe_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports the `probe_tests.rs` tests that cover PNG, JPEG, WebP, GIF, JPEG XL, OpenEXR and KTX2 probing.

Not ported here (deviation, step scope): BMP, ICO, CUR, AVIF still and AVIS probes (step 73 header
probes; `probe_raster` reports them as NotPorted), `probe_matches_decoded_upright_size_and_never_mutates_image_cache`
(ImageCache runtime, steps 72/73) and `web_resize_target_preserves_format_limit_and_jpeg_exif_compat` (web-only).
Those BMP/ICO/AVIF lines are omitted from the tests that mix them with the formats above.
Run with `pixi run mojo run --Werror --fp-mode contract=off -I crates -I port` on this file."""

from std.testing import TestSuite
from rune_image.limits import (
    ImageLimits,
    limits_new,
    with_max_side,
    with_max_pixels,
    with_max_alloc,
    with_max_source_side,
    with_max_source_pixels,
    with_max_source_alloc,
)
from rune_image.lib import RasterFormat
from rune_image.probe import (
    RasterInfo,
    probe_raster,
    probe_raster_with_format,
    MAX_ORIENTATION_SCAN_ITEMS,
    MAX_EXIF_IFD_ENTRIES,
)


def check(cond: Bool, msg: String) raises:
    if not cond:
        raise Error("probe check failed: " + msg)


def bstr(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def cat(a: List[UInt8], b: List[UInt8]) -> List[UInt8]:
    var out = a.copy()
    for x in b:
        out.append(x)
    return out^


def be32(v: Int) -> List[UInt8]:
    var out = List[UInt8]()
    out.append(UInt8((v >> 24) & 0xFF))
    out.append(UInt8((v >> 16) & 0xFF))
    out.append(UInt8((v >> 8) & 0xFF))
    out.append(UInt8(v & 0xFF))
    return out^


def le32(v: Int) -> List[UInt8]:
    var out = List[UInt8]()
    out.append(UInt8(v & 0xFF))
    out.append(UInt8((v >> 8) & 0xFF))
    out.append(UInt8((v >> 16) & 0xFF))
    out.append(UInt8((v >> 24) & 0xFF))
    return out^


def be16(v: Int) -> List[UInt8]:
    var out = List[UInt8]()
    out.append(UInt8((v >> 8) & 0xFF))
    out.append(UInt8(v & 0xFF))
    return out^


def le16(v: Int) -> List[UInt8]:
    var out = List[UInt8]()
    out.append(UInt8(v & 0xFF))
    out.append(UInt8((v >> 8) & 0xFF))
    return out^


def zeros(n: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for _ in range(n):
        out.append(0)
    return out^


def sig_png() -> List[UInt8]:
    var out: List[UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    return out^


def png_ihdr_body(w: Int, h: Int) -> List[UInt8]:
    var out = be32(w)
    out = cat(out, be32(h))
    var tail: List[UInt8] = [8, 6, 0, 0, 0]
    return cat(out, tail)


def png_header_bytes(w: Int, h: Int) -> List[UInt8]:
    var out = sig_png()
    out = cat(out, be32(13))
    out = cat(out, bstr("IHDR"))
    return cat(out, png_ihdr_body(w, h))


def push_png_chunk(mut out: List[UInt8], kind: String, body: List[UInt8]):
    out = cat(out, be32(len(body)))
    out = cat(out, bstr(kind))
    out = cat(out, body)
    out = cat(out, zeros(4))  # CRC is not verified by bounded header probing


def png_with_chunks(w: Int, h: Int, kinds: List[String], bodies: List[List[UInt8]]) -> List[UInt8]:
    var out = sig_png()
    push_png_chunk(out, "IHDR", png_ihdr_body(w, h))
    for i in range(len(kinds)):
        push_png_chunk(out, kinds[i], bodies[i])
    push_png_chunk(out, "IEND", List[UInt8]())
    return out^


def tiff_exif_orientation(orient: Int, little_endian: Bool) -> List[UInt8]:
    var tiff: List[UInt8]
    if little_endian:
        tiff = bstr("II*")
        tiff.append(0)
        tiff = cat(tiff, le32(8))
        tiff = cat(tiff, le16(1))
        tiff = cat(tiff, le16(0x0112))
        tiff = cat(tiff, le16(3))
        tiff = cat(tiff, le32(1))
        tiff = cat(tiff, le16(orient))
        tiff = cat(tiff, le16(0))
        tiff = cat(tiff, le32(0))
    else:
        tiff = bstr("MM")
        tiff.append(0)
        tiff.append(42)
        tiff = cat(tiff, be32(8))
        tiff = cat(tiff, be16(1))
        tiff = cat(tiff, be16(0x0112))
        tiff = cat(tiff, be16(3))
        tiff = cat(tiff, be32(1))
        tiff = cat(tiff, be16(orient))
        tiff = cat(tiff, be16(0))
        tiff = cat(tiff, be32(0))
    return tiff^


def push_jpeg_segment(mut out: List[UInt8], marker: UInt8, payload: List[UInt8]):
    out.append(0xFF)
    out.append(marker)
    out = cat(out, be16(len(payload) + 2))
    out = cat(out, payload)


def jpeg_sof_payload(w: Int, h: Int) -> List[UInt8]:
    var sof: List[UInt8] = [8]
    sof = cat(sof, be16(h))
    sof = cat(sof, be16(w))
    var tail: List[UInt8] = [1, 1, 0x11, 0]
    return cat(sof, tail)


def jpeg_sof(marker: UInt8, w: Int, h: Int) -> List[UInt8]:
    var out: List[UInt8] = [0xFF, 0xD8]
    push_jpeg_segment(out, marker, jpeg_sof_payload(w, h))
    # Corrupt entropy stream after SOS; probing must never decode pixel data.
    var sos: List[UInt8] = [0xFF, 0xDA, 0x00, 0x04, 0x00, 0x00, 0xDE, 0xAD, 0xBE, 0xEF]
    return cat(out, sos)


def jpeg_with_exif(w: Int, h: Int, orient: Int, little_endian: Bool) -> List[UInt8]:
    var app1 = bstr("Exif")
    app1 = cat(app1, zeros(2))
    app1 = cat(app1, tiff_exif_orientation(orient, little_endian))
    var out: List[UInt8] = [0xFF, 0xD8]
    push_jpeg_segment(out, 0xE1, app1)
    push_jpeg_segment(out, 0xC0, jpeg_sof_payload(w, h))
    var eoi: List[UInt8] = [0xFF, 0xD9]
    return cat(out, eoi)


def riff_webp(kinds: List[String], bodies: List[List[UInt8]]) -> List[UInt8]:
    var body = bstr("WEBP")
    for i in range(len(kinds)):
        body = cat(body, bstr(kinds[i]))
        body = cat(body, le32(len(bodies[i])))
        body = cat(body, bodies[i])
        if len(bodies[i]) & 1 != 0:
            body.append(0)
    var out = bstr("RIFF")
    out = cat(out, le32(len(body)))
    return cat(out, body)


def webp_vp8_payload(w: Int, h: Int) -> List[UInt8]:
    var p: List[UInt8] = [0x10, 0x00, 0x00, 0x9D, 0x01, 0x2A]
    p = cat(p, le16(w & 0x3FFF))
    return cat(p, le16(h & 0x3FFF))


def webp_vp8l_payload(w: Int, h: Int) -> List[UInt8]:
    var bits = ((w - 1) & 0x3FFF) | (((h - 1) & 0x3FFF) << 14)
    var p: List[UInt8] = [0x2F]
    return cat(p, le32(bits))


def webp_vp8x_payload(flags: Int, w: Int, h: Int) -> List[UInt8]:
    var wm1 = w - 1
    var hm1 = h - 1
    var p: List[UInt8] = [UInt8(flags), 0, 0, 0]
    p.append(UInt8(wm1 & 0xFF))
    p.append(UInt8((wm1 >> 8) & 0xFF))
    p.append(UInt8((wm1 >> 16) & 0xFF))
    p.append(UInt8(hm1 & 0xFF))
    p.append(UInt8((hm1 >> 8) & 0xFF))
    p.append(UInt8((hm1 >> 16) & 0xFF))
    return p^


def gif_header(version: String, w: Int, h: Int) -> List[UInt8]:
    var out = bstr(version)
    out = cat(out, le16(w))
    return cat(out, le16(h))


def jxl_codestream(w: Int, h: Int) -> List[UInt8]:
    # Bit stream: small=0, ysize selector 1 (13 bits), ratio 0 (3 bits), xsize selector 1 (13 bits).
    var bits = List[Int]()

    def push(val: Int, n: Int, mut bits: List[Int]):
        for i in range(n):
            bits.append((val >> i) & 1)

    push(0, 1, bits)
    push(1, 2, bits)
    push(h - 1, 13, bits)
    push(0, 3, bits)
    push(1, 2, bits)
    push(w - 1, 13, bits)
    var nbytes = (len(bits) + 7) // 8
    var out: List[UInt8] = [0xFF, 0x0A]
    for _ in range(nbytes):
        out.append(0)
    for i in range(len(bits)):
        out[2 + i // 8] = out[2 + i // 8] | UInt8(bits[i] << (i % 8))
    return out^


def minimal_exr_header(w: Int, h: Int) -> List[UInt8]:
    var out: List[UInt8] = [0x76, 0x2F, 0x31, 0x01]
    out = cat(out, le32(2))
    var chlist = List[UInt8]()
    var names = List[String]()
    names.append("A")
    names.append("B")
    names.append("G")
    names.append("R")
    for ch in names:
        chlist = cat(chlist, bstr(ch))
        chlist.append(0)
        chlist = cat(chlist, le32(1))
        chlist = cat(chlist, zeros(4))
        chlist = cat(chlist, le32(1))
        chlist = cat(chlist, le32(1))
    chlist.append(0)
    var box2i = zeros(16)
    var bw = le32(w - 1)
    var bh = le32(h - 1)
    for i in range(4):
        box2i[8 + i] = bw[i]
        box2i[12 + i] = bh[i]
    out = push_exr_attr(out^, "channels", "chlist", chlist)
    out = push_exr_attr(out^, "compression", "compression", [UInt8(0)])
    out = push_exr_attr(out^, "dataWindow", "box2i", box2i)
    out = push_exr_attr(out^, "displayWindow", "box2i", box2i)
    out = push_exr_attr(out^, "lineOrder", "lineOrder", [UInt8(0)])
    out = push_exr_attr(out^, "pixelAspectRatio", "float", le32(0x3F800000))
    out = push_exr_attr(out^, "screenWindowCenter", "v2f", zeros(8))
    out = push_exr_attr(out^, "screenWindowWidth", "float", le32(0x3F800000))
    out.append(0)
    return out^


def push_exr_attr(var out: List[UInt8], name: String, kind: String, val: List[UInt8]) -> List[UInt8]:
    out = cat(out, bstr(name))
    out.append(0)
    out = cat(out, bstr(kind))
    out.append(0)
    out = cat(out, le32(len(val)))
    return cat(out, val)


def minimal_ktx2_header(w: Int, h: Int) -> List[UInt8]:
    var hdr = zeros(80)
    var ident: List[UInt8] = [0xAB, 0x4B, 0x54, 0x58, 0x20, 0x32, 0x30, 0xBB, 0x0D, 0x0A, 0x1A, 0x0A]
    for i in range(12):
        hdr[i] = ident[i]
    var vk = le32(146)
    var ts = le32(1)
    var ww = le32(w)
    var hh = le32(h)
    var fc = le32(1)
    var lc = le32(1)
    for i in range(4):
        hdr[12 + i] = vk[i]
        hdr[16 + i] = ts[i]
        hdr[20 + i] = ww[i]
        hdr[24 + i] = hh[i]
        hdr[36 + i] = fc[i]
        hdr[40 + i] = lc[i]
    return hdr^


def probe_fails(bytes: List[UInt8], lim: ImageLimits) -> Bool:
    try:
        _ = probe_raster(bytes, lim)
        return False
    except:
        return True


def expect_info(
    name: String, bytes: List[UInt8], lim: ImageLimits, ew: Int, eh: Int, has_up: Bool, uw: Int, uh: Int
) raises:
    var info = probe_raster(bytes, lim)
    var ok = info.encoded_w == ew and info.encoded_h == eh and info.has_upright == has_up
    if has_up:
        ok = ok and info.upright_w == uw and info.upright_h == uh
    check(ok, name)


def test_png_probe_reads_encoded_and_upright_dimensions_with_pre_and_post_idat_exif() raises:
    var minimal = png_header_bytes(320, 180)
    expect_info("minimal png", minimal, limits_new(), 320, 180, True, 320, 180)

    # Pre-IDAT little-endian eXIf across all 8 orientations, with corrupt IDAT bytes (never decoded).
    for orient in range(1, 9):
        var exif = tiff_exif_orientation(orient, True)
        var idat: List[UInt8] = [0xDE, 0xAD, 0xBE, 0xEF]
        var kinds: List[String] = ["eXIf", "IDAT"]
        var bodies: List[List[UInt8]] = [exif.copy(), idat.copy()]
        var png = png_with_chunks(400, 200, kinds, bodies)
        if orient >= 5:
            expect_info("png pre-idat orient", png, limits_new(), 400, 200, True, 200, 400)
        else:
            expect_info("png pre-idat orient", png, limits_new(), 400, 200, True, 400, 200)

    # Post-IDAT big-endian eXIf with quarter-turn orientations (6 and 8) swaps upright_size.
    for orient in [6, 8]:
        var exif = tiff_exif_orientation(orient, False)
        var kinds: List[String] = ["IDAT", "eXIf"]
        var idat: List[UInt8] = [0x01, 0x02, 0x03]
        var bodies: List[List[UInt8]] = [idat.copy(), exif.copy()]
        var png = png_with_chunks(400, 200, kinds, bodies)
        expect_info("png post-idat quarter turn", png, limits_new(), 400, 200, True, 200, 400)

    # Malformed eXIf falls back to unchanged orientation (matching decoder's NoTransforms fallback).
    var kinds: List[String] = ["eXIf"]
    var bad: List[UInt8] = bstr("not-tiff")
    var bodies: List[List[UInt8]] = [bad.copy()]
    expect_info("png bad exif", png_with_chunks(400, 200, kinds, bodies), limits_new(), 400, 200, True, 400, 200)


def test_jpeg_probe_reads_dimensions_and_exif_orientation_without_decoding_entropy() raises:
    for marker in [UInt8(0xC0), UInt8(0xC2)]:
        expect_info("jpeg sof", jpeg_sof(marker, 640, 480), limits_new(), 640, 480, True, 640, 480)

    # Both Intel (II) and Motorola (MM) EXIF byte orders across orientations 1..=8.
    for le in [True, False]:
        for orient in range(1, 9):
            var jpg = jpeg_with_exif(640, 480, orient, le)
            if orient >= 5:
                expect_info("jpeg exif", jpg, limits_new(), 640, 480, True, 480, 640)
            else:
                expect_info("jpeg exif", jpg, limits_new(), 640, 480, True, 640, 480)

    # Non-EXIF APP1 (XMP) before EXIF APP1 is skipped; post-SOF EXIF APP1 before SOS is still read.
    var jpg: List[UInt8] = [0xFF, 0xD8]
    var xmp = bstr("http://ns.adobe.com/xap/1.0/")
    xmp.append(0)
    xmp = cat(xmp, bstr("<x:xmpmeta/>"))
    push_jpeg_segment(jpg, 0xE1, xmp)
    push_jpeg_segment(jpg, 0xC0, jpeg_sof_payload(500, 300))  # Rust writes h=300 then w=500
    var exif_app1 = bstr("Exif")
    exif_app1 = cat(exif_app1, zeros(2))
    exif_app1 = cat(exif_app1, tiff_exif_orientation(8, False))
    push_jpeg_segment(jpg, 0xE1, exif_app1)
    var sos: List[UInt8] = [0xFF, 0xDA, 0x00, 0x04, 0x00, 0x00, 0xFF, 0x00]
    jpg = cat(jpg, sos)
    expect_info("jpeg xmp then exif", jpg, limits_new(), 500, 300, True, 300, 500)


def test_webp_probe_supports_vp8_vp8l_and_vp8x_with_optional_exif() raises:
    var k_vp8: List[String] = ["VP8 "]
    var b_vp8: List[List[UInt8]] = [webp_vp8_payload(300, 200)]
    expect_info("webp vp8", riff_webp(k_vp8, b_vp8), limits_new(), 300, 200, True, 300, 200)

    var k_vp8l: List[String] = ["VP8L"]
    var b_vp8l: List[List[UInt8]] = [webp_vp8l_payload(300, 200)]
    expect_info("webp vp8l", riff_webp(k_vp8l, b_vp8l), limits_new(), 300, 200, True, 300, 200)

    # VP8X still without EXIF.
    var k_plain: List[String] = ["VP8X", "VP8L"]
    var b_plain: List[List[UInt8]] = [webp_vp8x_payload(0x00, 300, 200), webp_vp8l_payload(300, 200)]
    expect_info("webp vp8x plain", riff_webp(k_plain, b_plain), limits_new(), 300, 200, True, 300, 200)

    # VP8X still with EXIF Rotate90 (raw TIFF) and Rotate270 (Exif\0\0 prefix).
    var raw_exif = tiff_exif_orientation(6, True)
    var k_rot: List[String] = ["VP8X", "VP8L", "EXIF"]
    var b_rot: List[List[UInt8]] = [webp_vp8x_payload(0x08, 300, 200), webp_vp8l_payload(300, 200), raw_exif.copy()]
    expect_info("webp vp8x raw exif", riff_webp(k_rot, b_rot), limits_new(), 300, 200, True, 200, 300)

    var prefixed_exif = bstr("Exif")
    prefixed_exif = cat(prefixed_exif, zeros(2))
    prefixed_exif = cat(prefixed_exif, tiff_exif_orientation(8, False))
    var k_pre: List[String] = ["VP8X", "EXIF"]
    var b_pre: List[List[UInt8]] = [webp_vp8x_payload(0x08, 300, 200), prefixed_exif.copy()]
    expect_info("webp vp8x prefixed exif", riff_webp(k_pre, b_pre), limits_new(), 300, 200, True, 200, 300)

    # VP8X declares EXIF flag, but trailing EXIF chunk is absent (prefix-only buffer) -> upright_size None.
    var k_miss: List[String] = ["VP8X"]
    var b_miss: List[List[UInt8]] = [webp_vp8x_payload(0x08, 300, 200)]
    expect_info("webp vp8x missing exif", riff_webp(k_miss, b_miss), limits_new(), 300, 200, False, 0, 0)

    # VP8X animated without EXIF vs animated with EXIF flag.
    var k_anim: List[String] = ["VP8X"]
    var b_anim: List[List[UInt8]] = [webp_vp8x_payload(0x02, 300, 200)]
    expect_info("webp anim", riff_webp(k_anim, b_anim), limits_new(), 300, 200, True, 300, 200)
    var b_anim_exif: List[List[UInt8]] = [webp_vp8x_payload(0x0A, 300, 200)]
    expect_info("webp anim exif flag", riff_webp(k_anim, b_anim_exif), limits_new(), 300, 200, False, 0, 0)


def test_gif_and_jxl_probe_metadata() raises:
    expect_info("gif87a", gif_header("GIF87a", 120, 80), limits_new(), 120, 80, True, 120, 80)
    expect_info("gif89a", gif_header("GIF89a", 120, 80), limits_new(), 120, 80, True, 120, 80)
    # JPEG XL reports no upright size.
    expect_info("jxl codestream", jxl_codestream(320, 180), limits_new(), 320, 180, False, 0, 0)


def test_limits_enforce_side_pixels_alloc_and_source_overrides_on_encoded_dimensions() raises:
    var exact = with_max_alloc(with_max_pixels(with_max_side(limits_new(), 64), 64 * 32), 64 * 32 * 4)
    var tight_side = with_max_side(limits_new(), 63)
    var tight_pixels = with_max_pixels(limits_new(), 64 * 32 - 1)
    var tight_alloc = with_max_alloc(limits_new(), 64 * 32 * 4 - 1)

    var webp_vp8l_k: List[String] = ["VP8L"]
    var webp_vp8l_b: List[List[UInt8]] = [webp_vp8l_payload(64, 32)]
    var cases = List[Tuple[String, List[UInt8]]]()
    cases.append(("PNG", png_header_bytes(64, 32)))
    cases.append(("JPEG rotated", jpeg_with_exif(64, 32, 6, True)))
    cases.append(("WebP", riff_webp(webp_vp8l_k, webp_vp8l_b)))
    cases.append(("GIF", gif_header("GIF89a", 64, 32)))
    for c in cases:
        var name = c[0]
        var bytes = c[1].copy()
        check(not probe_fails(bytes, exact), name + " should pass exact budget")
        check(probe_fails(bytes, tight_side), name + " should fail max_side")
        check(probe_fails(bytes, tight_pixels), name + " should fail max_pixels")
        check(probe_fails(bytes, tight_alloc), name + " should fail max_alloc")

    # Zero budgets reject even 1x1.
    var tiny = png_header_bytes(1, 1)
    check(probe_fails(tiny, with_max_side(limits_new(), 0)), "zero max_side")
    check(probe_fails(tiny, with_max_pixels(limits_new(), 0)), "zero max_pixels")
    check(probe_fails(tiny, with_max_alloc(limits_new(), 3)), "tiny max_alloc")

    # Opt-in source limits allow probing >8192 panoramas and >256 MiB streaming rasters.
    var pano = png_header_bytes(12000, 2000)
    check(probe_fails(pano, limits_new()), "panorama default rejected")
    var pano_limits = with_max_source_side(with_max_side(limits_new(), 512), 16384)
    expect_info("panorama opt-in", pano, pano_limits, 12000, 2000, True, 12000, 2000)

    var huge = jpeg_with_exif(9000, 8000, 6, True)
    check(probe_fails(huge, with_max_source_side(limits_new(), 16384)), "huge jpeg needs pixel source limit")
    var streaming_limits = with_max_source_pixels(with_max_source_side(limits_new(), 16384), 80000000)
    expect_info("huge jpeg streaming", huge, streaming_limits, 9000, 8000, True, 8000, 9000)
    check(probe_fails(png_header_bytes(10000, 9000), streaming_limits), "streaming pixel cap")

    # Tightened max_alloc stays enforced unless raised via with_max_source_alloc.
    var sq = png_header_bytes(64, 64)
    var tight = with_max_alloc(limits_new(), 4096)
    check(probe_fails(sq, tight), "tight alloc rejects 64x64")
    var raised = with_max_source_alloc(tight, 64 * 64 * 4)
    expect_info("raised source alloc", sq, raised, 64, 64, True, 64, 64)
    check(probe_fails(png_header_bytes(64, 65), raised), "64x65 over raised alloc")


def test_malformed_truncated_zero_sized_and_unsupported_headers_error() raises:
    var lim = limits_new()
    var inputs = List[Tuple[String, List[UInt8]]]()
    inputs.append(("empty", List[UInt8]()))
    inputs.append(("random", bstr("hello world")))
    inputs.append(("svg", bstr("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"10\"/>")))
    var svgz: List[UInt8] = [0x1F, 0x8B, 0x08, 0, 0, 0, 0, 0]
    inputs.append(("svgz", svgz.copy()))
    var trunc_png = sig_png()
    trunc_png = cat(trunc_png, be32(13))
    trunc_png = cat(trunc_png, bstr("IHDR"))
    trunc_png = cat(trunc_png, zeros(2))
    inputs.append(("truncated png", trunc_png.copy()))
    var trunc_jpeg: List[UInt8] = [0xFF, 0xD8, 0xFF, 0xD9]
    inputs.append(("truncated jpeg", trunc_jpeg.copy()))
    var sos_first: List[UInt8] = [0xFF, 0xD8, 0xFF, 0xDA, 0x00, 0x02]
    inputs.append(("jpeg sos before sof", sos_first.copy()))
    var trunc_webp = bstr("RIFF")
    trunc_webp = cat(trunc_webp, le32(4))
    trunc_webp = cat(trunc_webp, bstr("WEBP"))
    inputs.append(("truncated webp", trunc_webp.copy()))
    var trunc_gif = bstr("GIF89a")
    var g: List[UInt8] = [1, 0]
    inputs.append(("truncated gif", cat(trunc_gif, g)))
    for item in inputs:
        check(probe_fails(item[1], lim), item[0] + " must error")

    check(probe_fails(png_header_bytes(0, 10), lim), "png zero width")
    check(probe_fails(png_header_bytes(10, 0), lim), "png zero height")
    check(probe_fails(jpeg_sof(0xC0, 0, 10), lim), "jpeg zero width")
    check(probe_fails(gif_header("GIF89a", 10, 0), lim), "gif zero height")


def test_bounded_scans_return_unknown_upright_size_on_hostile_metadata() raises:
    # Excessive PNG chunks before IEND hit the scan ceiling and omit upright_size.
    var many_png = sig_png()
    push_png_chunk(many_png, "IHDR", png_ihdr_body(100, 50))
    for _ in range(MAX_ORIENTATION_SCAN_ITEMS):
        push_png_chunk(many_png, "tEXt", List[UInt8]())
    push_png_chunk(many_png, "IEND", List[UInt8]())
    expect_info("png scan ceiling", many_png, limits_new(), 100, 50, False, 0, 0)

    # Excessive IFD0 entries in EXIF hit MAX_EXIF_IFD_ENTRIES and omit upright_size.
    var excess_count = MAX_EXIF_IFD_ENTRIES + 1
    var tiff = bstr("II*")
    tiff.append(0)
    tiff = cat(tiff, le32(8))
    tiff = cat(tiff, le16(excess_count))
    for _ in range(excess_count):
        tiff = cat(tiff, le16(0x010F))  # Make (not Orientation)
        tiff = cat(tiff, le16(2))
        tiff = cat(tiff, le32(1))
        tiff = cat(tiff, le32(0))
    var app1 = bstr("Exif")
    app1 = cat(app1, zeros(2))
    app1 = cat(app1, tiff)
    var jpg: List[UInt8] = [0xFF, 0xD8]
    push_jpeg_segment(jpg, 0xE1, app1)
    push_jpeg_segment(jpg, 0xC0, jpeg_sof_payload(100, 50))
    var eoi: List[UInt8] = [0xFF, 0xD9]
    jpg = cat(jpg, eoi)
    expect_info("jpeg exif ifd ceiling", jpg, limits_new(), 100, 50, False, 0, 0)


def test_probe_raster_with_format_reports_every_supported_container_family_and_upright_size() raises:
    var lim = limits_new()
    var exif_rot90 = tiff_exif_orientation(6, True)
    var apng_k: List[String] = ["acTL", "eXIf", "IDAT"]
    var actl = cat(be32(2), be32(0))
    var idat_b: List[UInt8] = [0xDE, 0xAD, 0xBE, 0xEF]
    var apng_b: List[List[UInt8]] = [actl^, exif_rot90.copy(), idat_b^]
    var apng_rot90 = png_with_chunks(400, 200, apng_k, apng_b)

    var anim_anmf: List[UInt8] = [0, 0, 0, 0, 0, 0, 0x2B, 0x01, 0x00, 0xC7, 0x00, 0x00, 10, 0, 0, 0]
    var anim_k: List[String] = ["VP8X", "ANMF"]
    var anim_b: List[List[UInt8]] = [webp_vp8x_payload(0x02, 300, 200), anim_anmf.copy()]
    var anim_webp = riff_webp(anim_k, anim_b)

    var rot_k: List[String] = ["VP8X", "VP8L", "EXIF"]
    var rot_b: List[List[UInt8]] = [webp_vp8x_payload(0x08, 300, 200), webp_vp8l_payload(300, 200), exif_rot90.copy()]
    var webp_rot90 = riff_webp(rot_k, rot_b)

    var k_vp8: List[String] = ["VP8 "]
    var b_vp8: List[List[UInt8]] = [webp_vp8_payload(300, 200)]
    var k_vp8l: List[String] = ["VP8L"]
    var b_vp8l: List[List[UInt8]] = [webp_vp8l_payload(300, 200)]

    # Name, bytes, expected (w, h, has_upright, uw, uh), expected format.
    var names = List[String]()
    var bytes_list = List[List[UInt8]]()
    var ws = List[Int]()
    var hs = List[Int]()
    var has = List[Bool]()
    var uws = List[Int]()
    var uhs = List[Int]()
    var fmts = List[RasterFormat]()

    def add(
        mut names: List[String],
        mut bytes_list: List[List[UInt8]],
        mut ws: List[Int],
        mut hs: List[Int],
        mut has: List[Bool],
        mut uws: List[Int],
        mut uhs: List[Int],
        mut fmts: List[RasterFormat],
        name: String,
        var b: List[UInt8],
        w: Int,
        h: Int,
        hu: Bool,
        uw: Int,
        uh: Int,
        f: RasterFormat,
    ):
        names.append(name)
        bytes_list.append(b^)
        ws.append(w)
        hs.append(h)
        has.append(hu)
        uws.append(uw)
        uhs.append(uh)
        fmts.append(f)

    add(names, bytes_list, ws, hs, has, uws, uhs, fmts, "PNG", png_header_bytes(320, 180), 320, 180, True, 320, 180, RasterFormat.Png)
    add(names, bytes_list, ws, hs, has, uws, uhs, fmts, "APNG rotated", apng_rot90^, 400, 200, True, 200, 400, RasterFormat.Png)
    add(names, bytes_list, ws, hs, has, uws, uhs, fmts, "JPEG", jpeg_sof(0xC0, 640, 480), 640, 480, True, 640, 480, RasterFormat.Jpeg)
    add(names, bytes_list, ws, hs, has, uws, uhs, fmts, "JPEG EXIF rot90", jpeg_with_exif(640, 480, 6, True), 640, 480, True, 480, 640, RasterFormat.Jpeg)
    add(names, bytes_list, ws, hs, has, uws, uhs, fmts, "GIF87a", gif_header("GIF87a", 120, 80), 120, 80, True, 120, 80, RasterFormat.Gif)
    add(names, bytes_list, ws, hs, has, uws, uhs, fmts, "GIF89a", gif_header("GIF89a", 120, 80), 120, 80, True, 120, 80, RasterFormat.Gif)
    add(names, bytes_list, ws, hs, has, uws, uhs, fmts, "WebP VP8", riff_webp(k_vp8, b_vp8), 300, 200, True, 300, 200, RasterFormat.Webp)
    add(names, bytes_list, ws, hs, has, uws, uhs, fmts, "WebP VP8L", riff_webp(k_vp8l, b_vp8l), 300, 200, True, 300, 200, RasterFormat.Webp)
    add(names, bytes_list, ws, hs, has, uws, uhs, fmts, "WebP EXIF rot90", webp_rot90^, 300, 200, True, 200, 300, RasterFormat.Webp)
    add(names, bytes_list, ws, hs, has, uws, uhs, fmts, "WebP animated", anim_webp^, 300, 200, True, 300, 200, RasterFormat.Webp)
    add(names, bytes_list, ws, hs, has, uws, uhs, fmts, "JXL codestream", jxl_codestream(320, 180), 320, 180, False, 0, 0, RasterFormat.Jxl)
    add(names, bytes_list, ws, hs, has, uws, uhs, fmts, "KTX2", minimal_ktx2_header(64, 32), 64, 32, False, 0, 0, RasterFormat.Ktx2)
    add(names, bytes_list, ws, hs, has, uws, uhs, fmts, "OpenEXR", minimal_exr_header(320, 180), 320, 180, True, 320, 180, RasterFormat.Exr)

    for i in range(len(names)):
        var got = probe_raster_with_format(bytes_list[i], lim)
        var info = got[0]
        var ok = (
            info.encoded_w == ws[i]
            and info.encoded_h == hs[i]
            and info.has_upright == has[i]
            and got[1] == fmts[i]
        )
        if has[i]:
            ok = ok and info.upright_w == uws[i] and info.upright_h == uhs[i]
        check(ok, "probe_raster_with_format " + names[i])
        expect_info(names[i] + " probe_raster parity", bytes_list[i], lim, ws[i], hs[i], has[i], uws[i], uhs[i])


def test_probe_raster_with_format_matches_probe_raster_errors_exactly() raises:
    var lim = limits_new()
    var tight_side = with_max_side(limits_new(), 31)
    var tight_pixels = with_max_pixels(limits_new(), 64 * 32 - 1)
    var tight_alloc = with_max_alloc(limits_new(), 64 * 32 * 4 - 1)

    var webp_k: List[String] = ["VP8L"]
    var webp_b: List[List[UInt8]] = [webp_vp8l_payload(64, 32)]
    var trunc_webp = bstr("RIFF")
    trunc_webp = cat(trunc_webp, le32(4))
    trunc_webp = cat(trunc_webp, bstr("WEBP"))
    var trunc_png = sig_png()
    trunc_png = cat(trunc_png, be32(13))
    trunc_png = cat(trunc_png, bstr("IHDR"))
    trunc_png = cat(trunc_png, zeros(2))
    var names = List[String]()
    var cases = List[List[UInt8]]()
    var limits = List[ImageLimits]()

    def add(mut names: List[String], mut cases: List[List[UInt8]], mut limits: List[ImageLimits], name: String, var b: List[UInt8], l: ImageLimits):
        names.append(name)
        cases.append(b^)
        limits.append(l)

    add(names, cases, limits, "empty", List[UInt8](), lim)
    add(names, cases, limits, "random", bstr("not an image"), lim)
    add(names, cases, limits, "svg", bstr("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"10\"/>"), lim)
    var svgz: List[UInt8] = [0x1F, 0x8B, 0x08, 0, 0, 0, 0, 0]
    add(names, cases, limits, "svgz", svgz^, lim)
    add(names, cases, limits, "truncated png", trunc_png^, lim)
    var trunc_jpeg: List[UInt8] = [0xFF, 0xD8, 0xFF, 0xD9]
    add(names, cases, limits, "truncated jpeg", trunc_jpeg^, lim)
    add(names, cases, limits, "truncated webp", trunc_webp^, lim)
    var trunc_gif_tail: List[UInt8] = [1, 0]
    add(names, cases, limits, "truncated gif", cat(bstr("GIF89a"), trunc_gif_tail), lim)
    add(names, cases, limits, "zero png", png_header_bytes(0, 10), lim)
    add(names, cases, limits, "zero jpeg", jpeg_sof(0xC0, 10, 0), lim)
    add(names, cases, limits, "oversized side png", png_header_bytes(64, 32), tight_side)
    add(names, cases, limits, "oversized pixels jpeg", jpeg_with_exif(64, 32, 6, True), tight_pixels)
    add(names, cases, limits, "oversized alloc webp", riff_webp(webp_k, webp_b), tight_alloc)
    add(names, cases, limits, "oversized side exr", minimal_exr_header(64, 32), tight_side)
    add(names, cases, limits, "oversized side ktx2", minimal_ktx2_header(64, 32), tight_side)
    var exr_magic: List[UInt8] = [0x76, 0x2F, 0x31, 0x01]
    add(names, cases, limits, "truncated exr", exr_magic^, lim)
    var ktx2_ident: List[UInt8] = [0xAB, 0x4B, 0x54, 0x58, 0x20, 0x32, 0x30, 0xBB, 0x0D, 0x0A, 0x1A, 0x0A]
    add(names, cases, limits, "truncated ktx2", ktx2_ident^, lim)

    for i in range(len(names)):
        var base_msg = String("")
        var fmt_msg = String("")
        var base_failed = False
        var fmt_failed = False
        try:
            _ = probe_raster(cases[i], limits[i])
        except e:
            base_failed = True
            base_msg = String(e)
        try:
            _ = probe_raster_with_format(cases[i], limits[i])
        except e:
            fmt_failed = True
            fmt_msg = String(e)
        check(base_failed, names[i] + " expected probe_raster error")
        check(fmt_failed, names[i] + " expected probe_raster_with_format error")
        check(base_msg == fmt_msg, names[i] + " error mismatch: " + base_msg + " vs " + fmt_msg)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
