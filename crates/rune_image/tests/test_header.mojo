# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/header_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports the pure `header_tests.rs` tests: PNG, JPEG, GIF, WebP and JPEG XL header bounds, the web
accept/refuse list (PNG, JPEG, GIF, WebP VP8L, JPEG XL accepted; TIFF, JPEG 2000, XBM, ICNS, QOI, EXR,
HDR, DDS, PSD, PPM, Farbfeld, TGA refused with a Chrome message), the caller-budget check and the GIF
all-frames scan.

Not ported (deviation, step 73): `bmp_and_ico_headers_bound_dimensions_and_embedded_payloads`,
`avif_header_reuses_native_limits_and_rejects_unrecognized_bytes`, `avis_header_bounds_tracks_frames_duration_and_scan_limit`
(BMP, ICO, CUR, AVIF and AVIS header probes), the HEIC/HEIF and AVIF/AVIS/BMP/ICO/CUR entries of the web
list, and `real_encoded_images_in_every_raster_format_pass_header_check` (needs the encoders of later steps).
Run with `pixi run mojo run --Werror --fp-mode contract=off -I crates -I port` on this file."""

from std.testing import TestSuite
from rune_image.lib import MAX_SIDE
from rune_image.limits import ImageLimits, limits_new, with_max_side, with_max_pixels, with_max_alloc
from rune_image.header.mod import probe_web_with_limits, probe_with_limits


def check(cond: Bool, msg: String) raises:
    if not cond:
        raise Error("header check failed: " + msg)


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


def png_header(w: Int, h: Int) -> List[UInt8]:
    var out: List[UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    out = cat(out, be32(13))
    out = cat(out, bstr("IHDR"))
    out = cat(out, be32(w))
    out = cat(out, be32(h))
    var tail: List[UInt8] = [8, 6, 0, 0, 0]
    return cat(out, tail)


def jpeg_header(marker: Int, w: Int, h: Int) -> List[UInt8]:
    var out: List[UInt8] = [0xFF, 0xD8]
    # APP0 JFIF segment skipped before SOF.
    var app0: List[UInt8] = [0xFF, 0xE0, 0x00, 0x06, 0x4A, 0x46, 0x49, 0x46]
    out = cat(out, app0)
    # Fill 0xFF bytes before the SOF marker.
    var fill: List[UInt8] = [0xFF, 0xFF, UInt8(marker)]
    out = cat(out, fill)
    out = cat(out, be16(11))
    out.append(8)  # precision
    out = cat(out, be16(h))
    out = cat(out, be16(w))
    var tail: List[UInt8] = [1, 1, 0x11, 0]
    return cat(out, tail)


def gif_header(version: String, w: Int, h: Int) -> List[UInt8]:
    var out = bstr(version)
    out = cat(out, le16(w))
    return cat(out, le16(h))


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


def webp_vp8x_payload(w: Int, h: Int) -> List[UInt8]:
    var wm1 = w - 1
    var hm1 = h - 1
    var p: List[UInt8] = [0, 0, 0, 0]
    p.append(UInt8(wm1 & 0xFF))
    p.append(UInt8((wm1 >> 8) & 0xFF))
    p.append(UInt8((wm1 >> 16) & 0xFF))
    p.append(UInt8(hm1 & 0xFF))
    p.append(UInt8((hm1 >> 8) & 0xFF))
    p.append(UInt8((hm1 >> 16) & 0xFF))
    return p^


def jxl_codestream(w: Int, h: Int) -> List[UInt8]:
    var bits = List[Int]()
    bits.append(0)  # small = false
    bits.append(1)
    bits.append(0)  # ysize selector 1 (13 bits)
    for i in range(13):
        bits.append(((h - 1) >> i) & 1)
    bits.append(0)
    bits.append(0)
    bits.append(0)  # ratio 0
    bits.append(1)
    bits.append(0)  # xsize selector 1 (13 bits)
    for i in range(13):
        bits.append(((w - 1) >> i) & 1)
    var nbytes = (len(bits) + 7) // 8
    var out: List[UInt8] = [0xFF, 0x0A]
    for _ in range(nbytes):
        out.append(0)
    for i in range(len(bits)):
        out[2 + i // 8] = out[2 + i // 8] | UInt8(bits[i] << (i % 8))
    return out^


def accepted(bytes: List[UInt8], lim: ImageLimits) -> Bool:
    try:
        var r = probe_web_with_limits(bytes, lim)
        return Bool(r)
    except:
        return False


def refuse_message(bytes: List[UInt8], lim: ImageLimits) -> String:
    """Empty when the bytes are accepted, else the error message."""
    try:
        var r = probe_web_with_limits(bytes, lim)
        if not r:
            # Rust `check_with_limits` maps None to `unsupported_web_format()`.
            return String("unsupported image format (web accepts only formats Chrome decodes)")
        return String("")
    except e:
        return String(e)


def one_frame_webp(w: Int, h: Int) -> List[UInt8]:
    var k: List[String] = ["VP8L"]
    var b: List[List[UInt8]] = [webp_vp8l_payload(w, h)]
    return riff_webp(k, b)


def test_png_header_bounds_width_and_height_before_decode() raises:
    var lim = limits_new()
    check(accepted(png_header(1, 1), lim), "1x1")
    check(accepted(png_header(MAX_SIDE, MAX_SIDE), lim), "max side")
    check(not accepted(png_header(MAX_SIDE + 1, 1), lim), "over side width")
    check(not accepted(png_header(1, MAX_SIDE + 1), lim), "over side height")
    check(not accepted(png_header(65536, 65536), lim), "65536")
    check(not accepted(png_header(0, 16), lim), "zero width")
    check(not accepted(png_header(16, 0), lim), "zero height")
    # Truncated or non-IHDR first chunk must fail.
    var sig: List[UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    check(not accepted(sig, lim), "truncated png")
    var bad = png_header(16, 16)
    var idat = bstr("IDAT")
    for i in range(4):
        bad[12 + i] = idat[i]
    check(not accepted(bad, lim), "non-IHDR first chunk")


def test_jpeg_header_bounds_sof_dimensions_and_skips_exif_thumbnails() raises:
    var lim = limits_new()
    var markers: List[Int] = [0xC0, 0xC1, 0xC2]
    for marker in markers:
        check(accepted(jpeg_header(marker, 16, 8), lim), "jpeg 16x8")
        check(accepted(jpeg_header(marker, MAX_SIDE, MAX_SIDE), lim), "jpeg max side")
        check(not accepted(jpeg_header(marker, MAX_SIDE + 1, 1), lim), "jpeg over width")
        check(not accepted(jpeg_header(marker, 1, MAX_SIDE + 1), lim), "jpeg over height")
        check(not accepted(jpeg_header(marker, 65535, 65535), lim), "jpeg 65535")
        # Zero height (DNL bypass attempt) must be refused.
        check(not accepted(jpeg_header(marker, 16, 0), lim), "jpeg zero height")

    # APP1 EXIF containing an embedded small JPEG thumbnail must not hide an oversized main SOF.
    var thumb = jpeg_header(0xC0, 16, 16)
    var with_thumb: List[UInt8] = [0xFF, 0xD8, 0xFF, 0xE1]
    with_thumb = cat(with_thumb, be16(len(thumb) + 2))
    with_thumb = cat(with_thumb, thumb)
    var main = jpeg_header(0xC0, MAX_SIDE + 1, 16)
    var tail = List[UInt8]()
    for i in range(2, len(main)):
        tail.append(main[i])
    with_thumb = cat(with_thumb, tail)
    check(not accepted(with_thumb, lim), "thumbnail hides oversized sof")
    # Missing SOF before SOS or EOI fails.
    var sos_first: List[UInt8] = [0xFF, 0xD8, 0xFF, 0xDA, 0x00, 0x02]
    check(not accepted(sos_first, lim), "sos before sof")
    var eoi_only: List[UInt8] = [0xFF, 0xD8, 0xFF, 0xD9]
    check(not accepted(eoi_only, lim), "eoi before sof")


def test_gif_header_bounds_logical_screen_and_first_frame_descriptor() raises:
    var lim = limits_new()
    var versions: List[String] = ["GIF87a", "GIF89a"]
    for v in versions:
        check(accepted(gif_header(v, 16, 8), lim), "gif 16x8")
        check(accepted(gif_header(v, MAX_SIDE, MAX_SIDE), lim), "gif max side")
        check(not accepted(gif_header(v, MAX_SIDE + 1, 1), lim), "gif over width")
        check(not accepted(gif_header(v, 1, MAX_SIDE + 1), lim), "gif over height")
        check(not accepted(gif_header(v, 0, 8), lim), "gif zero width")

    # Small logical screen with a 2-entry GCT and graphic control extension before an oversized frame.
    var spoofed = gif_header("GIF89a", 16, 16)
    var gct_flag: List[UInt8] = [0x80, 0, 0]  # GCT flag set, size = 2^(0+1) = 2 entries (6 bytes)
    spoofed = cat(spoofed, gct_flag)
    var gct: List[UInt8] = [0, 0, 0, 0, 0, 0]
    spoofed = cat(spoofed, gct)
    var gce: List[UInt8] = [0x21, 0xF9, 4, 0, 0, 0, 0, 0]  # Graphic Control Extension
    spoofed = cat(spoofed, gce)
    spoofed.append(0x2C)  # Image Descriptor
    spoofed = cat(spoofed, le16(0))  # left
    spoofed = cat(spoofed, le16(0))  # top
    spoofed = cat(spoofed, le16(MAX_SIDE + 1))  # frame width
    spoofed = cat(spoofed, le16(16))  # frame height
    spoofed.append(0)  # packed
    check(not accepted(spoofed, lim), "spoofed oversized frame")
    var trunc: List[UInt8] = bstr("GIF89a")
    var tail: List[UInt8] = [1, 0]
    check(not accepted(cat(trunc, tail), lim), "truncated gif screen")


def test_webp_header_bounds_vp8_vp8l_vp8x_and_nested_chunks() raises:
    var lim = limits_new()
    var k_vp8: List[String] = ["VP8 "]
    var k_vp8l: List[String] = ["VP8L"]
    var k_vp8x: List[String] = ["VP8X"]

    # Lossy VP8.
    var b: List[List[UInt8]] = [webp_vp8_payload(16, 8)]
    check(accepted(riff_webp(k_vp8, b), lim), "vp8 16x8")
    b = [webp_vp8_payload(MAX_SIDE, MAX_SIDE)]
    check(accepted(riff_webp(k_vp8, b), lim), "vp8 max")
    b = [webp_vp8_payload(MAX_SIDE + 1, 1)]
    check(not accepted(riff_webp(k_vp8, b), lim), "vp8 over width")
    b = [webp_vp8_payload(1, MAX_SIDE + 1)]
    check(not accepted(riff_webp(k_vp8, b), lim), "vp8 over height")

    # Lossless VP8L.
    b = [webp_vp8l_payload(16, 8)]
    check(accepted(riff_webp(k_vp8l, b), lim), "vp8l 16x8")
    b = [webp_vp8l_payload(MAX_SIDE, MAX_SIDE)]
    check(accepted(riff_webp(k_vp8l, b), lim), "vp8l max")
    b = [webp_vp8l_payload(MAX_SIDE + 1, 1)]
    check(not accepted(riff_webp(k_vp8l, b), lim), "vp8l over width")
    b = [webp_vp8l_payload(1, MAX_SIDE + 1)]
    check(not accepted(riff_webp(k_vp8l, b), lim), "vp8l over height")

    # Extended VP8X.
    b = [webp_vp8x_payload(16, 8)]
    check(accepted(riff_webp(k_vp8x, b), lim), "vp8x 16x8")
    b = [webp_vp8x_payload(MAX_SIDE, MAX_SIDE)]
    check(accepted(riff_webp(k_vp8x, b), lim), "vp8x max")
    b = [webp_vp8x_payload(MAX_SIDE + 1, 1)]
    check(not accepted(riff_webp(k_vp8x, b), lim), "vp8x over width")
    b = [webp_vp8x_payload(1, 16000000)]
    check(not accepted(riff_webp(k_vp8x, b), lim), "vp8x huge height")

    # Small VP8X canvas hiding an oversized VP8L or ANMF chunk.
    var k_hide: List[String] = ["VP8X", "VP8L"]
    var b_hide: List[List[UInt8]] = [webp_vp8x_payload(16, 16), webp_vp8l_payload(MAX_SIDE + 1, 16)]
    check(not accepted(riff_webp(k_hide, b_hide), lim), "vp8x hides oversized vp8l")

    var anmf = zeros16()
    var wm1 = MAX_SIDE
    anmf[6] = UInt8(wm1 & 0xFF)
    anmf[7] = UInt8((wm1 >> 8) & 0xFF)
    anmf[8] = UInt8((wm1 >> 16) & 0xFF)
    var k_anmf: List[String] = ["VP8X", "ANMF"]
    var b_anmf: List[List[UInt8]] = [webp_vp8x_payload(16, 16), anmf.copy()]
    check(not accepted(riff_webp(k_anmf, b_anmf), lim), "vp8x hides oversized anmf")


def zeros16() -> List[UInt8]:
    var out = List[UInt8]()
    for _ in range(16):
        out.append(0)
    return out^


def test_web_header_check_matches_chrome_supported_and_refused_formats() raises:
    var lim = limits_new()
    # Every raster format accepted here is one Chrome decodes with valid dimensions.
    check(accepted(png_header(16, 16), lim), "web PNG")
    check(accepted(jpeg_header(0xC0, 16, 16), lim), "web JPEG")
    check(accepted(gif_header("GIF89a", 16, 16), lim), "web GIF")
    check(accepted(one_frame_webp(16, 16), lim), "web WebP")
    check(accepted(jxl_codestream(16, 16), lim), "web JPEG XL codestream")

    # Formats Chrome 158 does not decode stay refused, citing Chrome.
    var tiff_le: List[UInt8] = [0x49, 0x49, 42, 0, 8, 0, 0, 0, 0, 0]
    var tiff_be: List[UInt8] = [0x4D, 0x4D, 0, 42, 0, 0, 0, 8, 0, 0]
    var jp2: List[UInt8] = [0x00, 0x00, 0x00, 0x0C, 0x6A, 0x50, 0x20, 0x20, 0x0D, 0x0A, 0x87, 0x0A]
    var j2k: List[UInt8] = [0xFF, 0x4F, 0xFF, 0x51, 0x00, 0x2F]
    var xbm = bstr("#define icon_width 1\n#define icon_height 1\nstatic unsigned char icon_bits[] = { 0x01 };")
    var icns: List[UInt8] = [0x69, 0x63, 0x6E, 0x73, 0, 0, 0, 8]
    var qoi: List[UInt8] = [0x71, 0x6F, 0x69, 0x66, 0, 0, 0, 1, 0, 0, 0, 1, 4, 0]
    var exr: List[UInt8] = [0x76, 0x2F, 0x31, 0x01, 0x02, 0, 0, 0]
    var hdr = bstr("#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n-Y 1 +X 1\n")
    hdr.append(0)
    hdr.append(0)
    hdr.append(0)
    hdr.append(0)
    var dds: List[UInt8] = [0x44, 0x44, 0x53, 0x20, 0x7C, 0, 0, 0]
    var psd: List[UInt8] = [0x38, 0x42, 0x50, 0x53, 0, 1, 0, 0, 0, 0, 0, 0]
    var ppm = bstr("P6\n1 1\n255\n")
    ppm.append(0)
    ppm.append(0)
    ppm.append(0)
    var farbfeld: List[UInt8] = [0x66, 0x61, 0x72, 0x62, 0x66, 0x65, 0x6C, 0x64, 0, 0, 0, 1, 0, 0, 0, 1]
    var tga_rle: List[UInt8] = [0, 0, 10, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 1, 0, 24, 0]

    var refused = List[Tuple[String, List[UInt8]]]()
    refused.append(("TIFF (LE)", tiff_le^))
    refused.append(("TIFF (BE)", tiff_be^))
    refused.append(("JPEG 2000", jp2^))
    refused.append(("JPEG 2000 codestream", j2k^))
    refused.append(("XBM", xbm^))
    refused.append(("ICNS", icns^))
    refused.append(("QOI", qoi^))
    refused.append(("OpenEXR", exr^))
    refused.append(("Radiance HDR", hdr^))
    refused.append(("DDS", dds^))
    refused.append(("PSD", psd^))
    refused.append(("PPM", ppm^))
    refused.append(("Farbfeld", farbfeld^))
    refused.append(("TGA (RLE)", tga_rle^))
    for item in refused:
        var name = item[0]
        var msg = refuse_message(item[1], lim)
        check(msg.byte_length() > 0 and "Chrome" in msg, name + " should be refused with a Chrome message, got: " + msg)

    # Uncompressed true-color TGA starts with 00 00 02 00 (same magic as CUR) and is refused by ICO validation.
    var tga_uncompressed: List[UInt8] = [0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 1, 0, 24, 0]
    check(not accepted(tga_uncompressed, lim), "uncompressed tga refused")


def test_header_check_with_limits_enforces_caller_pixel_budget_across_formats() raises:
    var tight_side = with_max_side(limits_new(), 15)
    var tight_px = with_max_pixels(limits_new(), 16 * 16 - 1)
    var exact = with_max_alloc(with_max_pixels(with_max_side(limits_new(), 16), 16 * 16), 16 * 16 * 4)

    var k_vp8l: List[String] = ["VP8L"]
    var b_vp8l: List[List[UInt8]] = [webp_vp8l_payload(16, 16)]
    var cases = List[Tuple[String, List[UInt8]]]()
    cases.append(("PNG", png_header(16, 16)))
    cases.append(("JPEG", jpeg_header(0xC0, 16, 16)))
    cases.append(("GIF", gif_header("GIF89a", 16, 16)))
    cases.append(("WebP", riff_webp(k_vp8l, b_vp8l)))
    cases.append(("JPEG XL", jxl_codestream(16, 16)))
    for c in cases:
        var name = c[0]
        var bytes = c[1].copy()
        check(accepted(bytes, exact), name + " should pass exact budget")
        check(not accepted(bytes, tight_side), name + " should fail max_side")
        check(not accepted(bytes, tight_px), name + " should fail max_pixels")


def zero_desc(w: Int, h: Int, packed: Int) -> List[UInt8]:
    var out: List[UInt8] = [0x2C, 0, 0, 0, 0]
    out = cat(out, le16(w))
    out = cat(out, le16(h))
    out.append(UInt8(packed))
    return out^


def push_frame(w: Int, h: Int, lct_bits: Int, sub_blocks: List[List[UInt8]]) -> List[UInt8]:
    """A GIF frame: descriptor, optional LCT (filled with a decoy 0x2C descriptor), LZW size, sub-blocks."""
    var packed = 0 if lct_bits < 0 else (0x80 | (lct_bits & 0x07))
    var out = zero_desc(w, h, packed)
    if lct_bits >= 0:
        var lct_len = 3 << ((lct_bits & 0x07) + 1)
        var decoy: List[UInt8] = [0x2C, 0, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0xFF, 0]
        for idx in range(lct_len):
            out.append(decoy[idx % len(decoy)])
    out.append(2)  # LZW minimum code size
    for sb in sub_blocks:
        out.append(UInt8(len(sb)))
        out = cat(out, sb)
    out.append(0)  # block terminator
    return out^


def base_prefix() -> List[UInt8]:
    var out = gif_header("GIF89a", 16, 16)
    var gct_flag: List[UInt8] = [0x80, 0, 0]  # 2-entry GCT (6 bytes)
    out = cat(out, gct_flag)
    var gct_desc: List[UInt8] = [0x2C, 0, 0, 0, 0, 0]
    out = cat(out, gct_desc)
    var pad: List[UInt8] = [0x00, 0x00]  # zero padding
    out = cat(out, pad)
    var gce: List[UInt8] = [0x21, 0xF9, 4, 0x2C, 0xFF, 0xFF, 0, 0]  # GCE with decoy 0x2C
    out = cat(out, gce)
    out.append(0x00)
    var sb0: List[UInt8] = [0x2C, 0x3B, 0xFF]
    var sb1: List[UInt8] = [0x2C, 0x00]
    var subs = List[List[UInt8]]()
    subs.append(sb0^)
    subs.append(sb1^)
    out = cat(out, push_frame(16, 16, 1, subs))
    out = cat(out, pad)
    return out^


def test_gif_header_bounds_all_frames_lct_and_zero_padding_blocks() raises:
    # Valid later frame larger than the logical screen updates the returned max dimensions, and
    # trailing garbage after the 0x3b trailer is ignored.
    var multi = base_prefix()
    var subs = List[List[UInt8]]()
    var s0: List[UInt8] = [0x01, 0x02]
    subs.append(s0^)
    multi = cat(multi, push_frame(48, 24, 0, subs))
    multi.append(0x3B)
    multi = cat(multi, zero_desc(MAX_SIDE + 1, 16, 0))
    var got = probe_with_limits(multi, with_max_side(limits_new(), 64))
    check(got[1] == 48 and got[2] == 24, "all frames max dims 48x24")
    check(not accepted(multi, with_max_side(limits_new(), 47)), "all frames side 47 rejects 48")

    # Oversized, zero-sized, and truncated later frame descriptors are rejected.
    var oversized = base_prefix()
    var empty = List[List[UInt8]]()
    oversized = cat(oversized, push_frame(MAX_SIDE + 1, 8, -1, empty))
    check(not accepted(oversized, limits_new()), "oversized later frame")

    var zero_frames: List[Tuple[Int, Int]] = [(0, 8), (8, 0)]
    for fr in zero_frames:
        var zero = base_prefix()
        zero = cat(zero, zero_desc(fr[0], fr[1], 0))
        check(not accepted(zero, limits_new()), "zero frame")

    var trunc_desc = base_prefix()
    var td: List[UInt8] = [0x2C, 0, 0, 0, 0]
    trunc_desc = cat(trunc_desc, td)
    check(not accepted(trunc_desc, limits_new()), "truncated descriptor")

    # Unknown introducer stops scanning without inspecting following bytes.
    var unknown = base_prefix()
    unknown.append(0x99)
    unknown = cat(unknown, zero_desc(MAX_SIDE + 1, 16, 0))
    var got2 = probe_with_limits(unknown, limits_new())
    check(got2[1] == 16 and got2[2] == 16, "unknown introducer stops scan at 16x16")

    # Truncated tails inside an extension, LCT, missing LZW min code size, or data sub-block break cleanly.
    var trunc_ext = gif_header("GIF89a", 16, 16)
    var te: List[UInt8] = [0x00, 0x00, 0x00, 0x21, 0xFE, 5, 1, 2]
    trunc_ext = cat(trunc_ext, te)
    var trunc_lct = gif_header("GIF89a", 16, 16)
    var tl: List[UInt8] = [0x00, 0x00, 0x00]
    trunc_lct = cat(trunc_lct, tl)
    trunc_lct = cat(trunc_lct, zero_desc(16, 16, 0x81))
    var tl4: List[UInt8] = [0, 0, 0, 0]
    trunc_lct = cat(trunc_lct, tl4)
    var trunc_lzw = gif_header("GIF89a", 16, 16)
    trunc_lzw = cat(trunc_lzw, tl)
    trunc_lzw = cat(trunc_lzw, zero_desc(16, 16, 0))
    var trunc_data = gif_header("GIF89a", 16, 16)
    trunc_data = cat(trunc_data, tl)
    trunc_data = cat(trunc_data, zero_desc(16, 16, 0))
    var td2: List[UInt8] = [2, 4, 0xAA, 0xBB]
    trunc_data = cat(trunc_data, td2)
    var samples = List[List[UInt8]]()
    samples.append(trunc_ext^)
    samples.append(trunc_lct^)
    samples.append(trunc_lzw^)
    samples.append(trunc_data^)
    for s in samples:
        var r = probe_with_limits(s, limits_new())
        check(r[1] == 16 and r[2] == 16, "truncated tail keeps 16x16")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
