# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/header.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Header-only dimension checks for PNG, JPEG, GIF and WebP (`probe_with_limits`).

Deviation (step 71 scope): BMP, ICO, AVIF/AVIS, HEIF, JXL, EXR and KTX2 header checks belong to
steps 73 (`header/bmff`, `av1`, `*_probe`) and are reported as `NotPorted`.
"""

from rune_image.lib import ImageError, RasterFormat, not_ported
from rune_image.limits import ImageLimits, fits
from rune_image.header.common import be_u16, be_u32, be_u64, le_u16, le_u32, u24_le, check_dimensions, read_bmff_box, BmffBox
from rune_image.header.exr_probe import is_exr, dimensions_with_limits as exr_dimensions_with_limits
from rune_image.header.jxl_probe import is_jxl, dimensions_with_limits as jxl_dimensions_with_limits
from rune_image.header.ktx2_probe import is_ktx2, probe_ktx2_dimensions


def is_png_sig(b: List[UInt8]) -> Bool:
    return len(b) >= 8 and b[0] == 0x89 and b[1] == 0x50 and b[2] == 0x4E and b[3] == 0x47 and b[4] == 0x0D and b[5] == 0x0A and b[6] == 0x1A and b[7] == 0x0A


def is_jpeg_sig(b: List[UInt8]) -> Bool:
    return len(b) >= 2 and b[0] == 0xFF and b[1] == 0xD8


def is_gif_sig(b: List[UInt8]) -> Bool:
    return len(b) >= 6 and b[0] == 71 and b[1] == 73 and b[2] == 70 and b[3] == 56 and (b[4] == 55 or b[4] == 57) and b[5] == 97


def is_webp_sig(b: List[UInt8]) -> Bool:
    return len(b) >= 12 and b[0] == 82 and b[1] == 73 and b[2] == 70 and b[3] == 70 and b[8] == 87 and b[9] == 69 and b[10] == 66 and b[11] == 80


def check_png(bytes: List[UInt8], limits: ImageLimits) raises -> Tuple[Int, Int]:
    if len(bytes) < 24:
        raise Error("ImageError(\"invalid PNG header\")")
    var ihdr_len = be_u32(bytes, 8)
    if not ihdr_len or ihdr_len.value() != 13 or not (bytes[12] == 73 and bytes[13] == 72 and bytes[14] == 68 and bytes[15] == 82):
        raise Error("ImageError(\"invalid PNG header\")")
    var w = be_u32(bytes, 16)
    var h = be_u32(bytes, 20)
    if not w or not h:
        raise Error("ImageError(\"invalid PNG header\")")
    check_dimensions(w.value(), h.value(), limits)
    return (w.value(), h.value())


def check_jpeg(bytes: List[UInt8], limits: ImageLimits) raises -> Tuple[Int, Int]:
    var i = 2
    var n = len(bytes)
    while i < n:
        if bytes[i] != 0xFF:
            raise Error("ImageError(\"invalid JPEG header\")")
        while i < n and bytes[i] == 0xFF:
            i += 1
        if i >= n:
            raise Error("ImageError(\"invalid JPEG header\")")
        var marker = Int(bytes[i])
        i += 1
        if marker == 0x01 or (marker >= 0xD0 and marker <= 0xD8):
            continue
        if marker == 0x00 or marker == 0xD9 or marker == 0xDA:
            raise Error("ImageError(\"invalid JPEG header\")")
        if (marker >= 0xC0 and marker <= 0xC3) or (marker >= 0xC5 and marker <= 0xC7) or (marker >= 0xC9 and marker <= 0xCB) or (marker >= 0xCD and marker <= 0xCF):
            if i + 7 > n:
                raise Error("ImageError(\"invalid JPEG header\")")
            var seg_len = be_u16(bytes, i)
            if seg_len < 8:
                raise Error("ImageError(\"invalid JPEG header\")")
            var h = be_u16(bytes, i + 3)
            var w = be_u16(bytes, i + 5)
            check_dimensions(w, h, limits)
            return (w, h)
        if i + 2 > n:
            raise Error("ImageError(\"invalid JPEG header\")")
        var seg = be_u16(bytes, i)
        if seg < 2:
            raise Error("ImageError(\"invalid JPEG header\")")
        i = i + seg
        if i > n:
            raise Error("ImageError(\"invalid JPEG header\")")
    raise Error("ImageError(\"invalid JPEG header\")")


def skip_gif_sub_blocks(bytes: List[UInt8], start: Int) -> Optional[Int]:
    var i = start
    while i < len(bytes):
        var n = Int(bytes[i])
        i += 1
        if n == 0:
            return Optional[Int](i)
        i = i + n
        if i > len(bytes):
            return Optional[Int]()
    return Optional[Int]()


def max_dims(a: Tuple[Int, Int], b: Tuple[Int, Int]) -> Tuple[Int, Int]:
    if b[0] * b[1] > a[0] * a[1]:
        return b
    return a


def check_gif(bytes: List[UInt8], limits: ImageLimits) raises -> Tuple[Int, Int]:
    if len(bytes) < 10:
        raise Error("ImageError(\"invalid GIF header\")")
    var w = le_u16(bytes, 6)
    var h = le_u16(bytes, 8)
    check_dimensions(w, h, limits)
    var dims = (w, h)
    if len(bytes) < 13:
        return dims
    var packed = Int(bytes[10])
    var i = 13
    if packed & 0x80 != 0:
        var gct = 3 << ((packed & 0x07) + 1)
        if i + gct > len(bytes):
            return dims
        i = i + gct
    while i < len(bytes):
        var introducer = Int(bytes[i])
        if introducer == 0x00:
            i += 1
        elif introducer == 0x21:
            var nxt = skip_gif_sub_blocks(bytes, i + 2)
            if not nxt:
                break
            i = nxt.value()
        elif introducer == 0x2C:
            if i + 10 > len(bytes):
                raise Error("ImageError(\"invalid GIF header\")")
            var fw = le_u16(bytes, i + 5)
            var fh = le_u16(bytes, i + 7)
            check_dimensions(fw, fh, limits)
            dims = max_dims(dims, (fw, fh))
            var frame_packed = Int(bytes[i + 9])
            i += 10
            if frame_packed & 0x80 != 0:
                var lct = 3 << ((frame_packed & 0x07) + 1)
                if i + lct > len(bytes):
                    break
                i = i + lct
            var nxt2 = skip_gif_sub_blocks(bytes, i + 1)
            if not nxt2:
                break
            i = nxt2.value()
        else:
            break
    return dims


@fieldwise_init
struct RiffChunk(Copyable, Movable):
    var fourcc: String
    var start: Int
    var size: Int
    var next: Int


def read_riff_chunk(bytes: List[UInt8], pos: Int) -> Optional[RiffChunk]:
    """`read_riff_chunk`: payload is `bytes[start : start + size]` clipped to the buffer."""
    if pos < 0 or pos + 8 > len(bytes):
        return Optional[RiffChunk]()
    var fourcc = String()
    for k in range(4):
        fourcc += chr(Int(bytes[pos + k]))
    var size = le_u32(bytes, pos + 4).value()
    var start = pos + 8
    var avail = len(bytes) - start
    var clipped = size if size < avail else avail
    var nxt = start + size + (size & 1)
    if nxt > len(bytes):
        nxt = len(bytes)
    return Optional[RiffChunk](RiffChunk(fourcc, start, clipped, nxt))


def slice_of(b: List[UInt8], start: Int, n: Int) -> List[UInt8]:
    var out = List[UInt8](capacity=n)
    for i in range(n):
        out.append(b[start + i])
    return out^


def check_vp8(data: List[UInt8], limits: ImageLimits) raises -> Tuple[Int, Int]:
    if len(data) < 10 or (Int(data[0]) & 1) != 0 or data[3] != 0x9D or data[4] != 0x01 or data[5] != 0x2A:
        raise Error("ImageError(\"invalid WebP VP8 header\")")
    var w = le_u16(data, 6) & 0x3FFF
    var h = le_u16(data, 8) & 0x3FFF
    check_dimensions(w, h, limits)
    return (w, h)


def check_vp8l(data: List[UInt8], limits: ImageLimits) raises -> Tuple[Int, Int]:
    if len(data) < 5 or data[0] != 0x2F:
        raise Error("ImageError(\"invalid WebP VP8L header\")")
    var bits = le_u32(data, 1).value()
    var w = (bits & 0x3FFF) + 1
    var h = ((bits >> 14) & 0x3FFF) + 1
    check_dimensions(w, h, limits)
    return (w, h)


def check_vp8x(data: List[UInt8], limits: ImageLimits) raises -> Tuple[Int, Int]:
    if len(data) < 10:
        raise Error("ImageError(\"invalid WebP VP8X header\")")
    var w = 1 + u24_le(data, 4)
    var h = 1 + u24_le(data, 7)
    check_dimensions(w, h, limits)
    return (w, h)


def check_webp_anmf(data: List[UInt8], limits: ImageLimits) raises -> Tuple[Int, Int]:
    if len(data) < 16:
        raise Error("ImageError(\"invalid WebP ANMF chunk\")")
    var w = 1 + u24_le(data, 6)
    var h = 1 + u24_le(data, 9)
    check_dimensions(w, h, limits)
    var dims = (w, h)
    var pos = 16
    while True:
        var c = read_riff_chunk(data, pos)
        if not c:
            break
        var ch = c.value().copy()
        var payload = slice_of(data, ch.start, ch.size)
        if ch.fourcc == "VP8 ":
            dims = max_dims(dims, check_vp8(payload, limits))
        elif ch.fourcc == "VP8L":
            dims = max_dims(dims, check_vp8l(payload, limits))
        pos = ch.next
    return dims


def check_webp(bytes: List[UInt8], limits: ImageLimits) raises -> Tuple[Int, Int]:
    var first_opt = read_riff_chunk(bytes, 12)
    if not first_opt:
        raise Error("ImageError(\"invalid WebP header\")")
    var first = first_opt.value().copy()
    var payload = slice_of(bytes, first.start, first.size)
    if first.fourcc == "VP8 ":
        return check_vp8(payload, limits)
    if first.fourcc == "VP8L":
        return check_vp8l(payload, limits)
    if first.fourcc == "VP8X":
        var dims = check_vp8x(payload, limits)
        var pos = first.next
        while True:
            var c = read_riff_chunk(bytes, pos)
            if not c:
                break
            var ch = c.value().copy()
            var p = slice_of(bytes, ch.start, ch.size)
            if ch.fourcc == "VP8 ":
                dims = max_dims(dims, check_vp8(p, limits))
            elif ch.fourcc == "VP8L":
                dims = max_dims(dims, check_vp8l(p, limits))
            elif ch.fourcc == "ANMF":
                dims = max_dims(dims, check_webp_anmf(p, limits))
            pos = ch.next
        return dims
    raise Error("ImageError(\"invalid WebP header\")")


def probe_web_with_limits(bytes: List[UInt8], limits: ImageLimits) raises -> Optional[Tuple[RasterFormat, Int, Int]]:
    """Dispatches on magic bytes; `None` when no web-decodable format matches."""
    if is_png_sig(bytes):
        var d = check_png(bytes, limits)
        return Optional[Tuple[RasterFormat, Int, Int]]((RasterFormat.Png, d[0], d[1]))
    if is_jpeg_sig(bytes):
        var d = check_jpeg(bytes, limits)
        return Optional[Tuple[RasterFormat, Int, Int]]((RasterFormat.Jpeg, d[0], d[1]))
    if is_gif_sig(bytes):
        var d = check_gif(bytes, limits)
        return Optional[Tuple[RasterFormat, Int, Int]]((RasterFormat.Gif, d[0], d[1]))
    if is_webp_sig(bytes):
        var d = check_webp(bytes, limits)
        return Optional[Tuple[RasterFormat, Int, Int]]((RasterFormat.Webp, d[0], d[1]))
    if len(bytes) >= 2 and bytes[0] == 66 and bytes[1] == 77:
        raise not_ported("BMP header probe (step 73)")
    if len(bytes) >= 12 and bytes[4] == 102 and bytes[5] == 116 and bytes[6] == 121 and bytes[7] == 112:
        # ISO-BMFF `ftyp`: AVIF/AVIS and HEIF headers (bmff.rs, av1.rs) are step 73.
        raise not_ported("ISO-BMFF (AVIF/HEIF) header probe (step 73)")
    if is_jxl(bytes):
        var j = jxl_dimensions_with_limits(bytes, limits)
        return Optional[Tuple[RasterFormat, Int, Int]]((RasterFormat.Jxl, j[0], j[1]))
    return Optional[Tuple[RasterFormat, Int, Int]]()


def probe_with_limits(bytes: List[UInt8], limits: ImageLimits) raises -> Tuple[RasterFormat, Int, Int]:
    var web = probe_web_with_limits(bytes, limits)
    if web:
        return web.value()
    if is_exr(bytes):
        var e = exr_dimensions_with_limits(bytes, limits)
        return (RasterFormat.Exr, e[0], e[1])
    if is_ktx2(bytes):
        var k = probe_ktx2_dimensions(bytes, limits)
        return (RasterFormat.Ktx2, k[0], k[1])
    raise Error("ImageError(\"unsupported image format (web accepts only formats Chrome decodes)\")")
