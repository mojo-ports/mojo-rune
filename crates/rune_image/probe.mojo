# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/probe.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Header probe: encoded size and EXIF-upright size (`probe_raster`).

Deviation (step 71 scope): upright sizes are computed for PNG, JPEG, GIF, WebP. AVIF/HEIF
(`bmff::upright_size`), JXL and KTX2 are not ported (steps 73); a probe of those formats raises
`NotPorted`. The `Option<[u32; 2]>` upright size is `(has_upright, w, h)`.
"""

from rune_image.lib import ImageError, RasterFormat, not_ported
from rune_image.limits import ImageLimits, for_probe
from rune_image.header.common import be_u16, be_u32, le_u16, le_u32, u24_le
from rune_image.header.mod import probe_with_limits, read_riff_chunk, slice_of

comptime MAX_ORIENTATION_SCAN_ITEMS: Int = 4096
comptime MAX_EXIF_IFD_ENTRIES: Int = 256


@fieldwise_init
struct RasterInfo(Copyable, ImplicitlyCopyable):
    var encoded_w: Int
    var encoded_h: Int
    var has_upright: Bool
    var upright_w: Int
    var upright_h: Int


enum ExifOrientation(Copyable, ImplicitlyCopyable, Equatable):
    case Swapped
    case Unchanged
    case Unknown


def apply_exif_orientation(orient: Optional[ExifOrientation], w: Int, h: Int) -> Optional[Tuple[Int, Int]]:
    if not orient:
        return Optional[Tuple[Int, Int]]((w, h))
    var o = orient.value()
    if o == ExifOrientation.Swapped:
        return Optional[Tuple[Int, Int]]((h, w))
    if o == ExifOrientation.Unchanged:
        return Optional[Tuple[Int, Int]]((w, h))
    return Optional[Tuple[Int, Int]]()


def exif_orientation(tiff: List[UInt8]) -> Optional[ExifOrientation]:
    if len(tiff) < 4:
        return Optional[ExifOrientation]()
    var le: Bool
    if tiff[0] == 73 and tiff[1] == 73 and tiff[2] == 42 and tiff[3] == 0:
        le = True
    elif tiff[0] == 77 and tiff[1] == 77 and tiff[2] == 0 and tiff[3] == 42:
        le = False
    else:
        return Optional[ExifOrientation]()
    var ifd_opt = _rd32(tiff, 4, le)
    if not ifd_opt:
        return Optional[ExifOrientation]()
    var ifd = ifd_opt.value()
    var cnt_opt = _rd16(tiff, ifd, le)
    if not cnt_opt:
        return Optional[ExifOrientation]()
    var count = cnt_opt.value()
    var lim = count if count < MAX_EXIF_IFD_ENTRIES else MAX_EXIF_IFD_ENTRIES
    for idx in range(lim):
        var entry = ifd + 2 + idx * 12
        if entry + 12 > len(tiff):
            return Optional[ExifOrientation]()
        var tag = _rd16(tiff, entry, le)
        if not tag:
            return Optional[ExifOrientation]()
        if tag.value() == 0x0112:
            var ftype = _rd16(tiff, entry + 2, le)
            var vcount = _rd32(tiff, entry + 4, le)
            if not ftype or not vcount:
                return Optional[ExifOrientation]()
            if ftype.value() != 3 or vcount.value() != 1:
                return Optional[ExifOrientation]()
            var orient = _rd16(tiff, entry + 8, le)
            if not orient:
                return Optional[ExifOrientation]()
            var v = orient.value()
            if v >= 1 and v <= 4:
                return Optional[ExifOrientation](ExifOrientation.Unchanged)
            if v >= 5 and v <= 8:
                return Optional[ExifOrientation](ExifOrientation.Swapped)
            return Optional[ExifOrientation]()
    if count > MAX_EXIF_IFD_ENTRIES:
        return Optional[ExifOrientation](ExifOrientation.Unknown)
    return Optional[ExifOrientation](ExifOrientation.Unchanged)


def _rd16(t: List[UInt8], off: Int, le: Bool) -> Optional[Int]:
    if off < 0 or off + 2 > len(t):
        return Optional[Int]()
    if le:
        return Optional[Int](le_u16(t, off))
    return Optional[Int](be_u16(t, off))


def _rd32(t: List[UInt8], off: Int, le: Bool) -> Optional[Int]:
    if off < 0 or off + 4 > len(t):
        return Optional[Int]()
    if le:
        return le_u32(t, off)
    return be_u32(t, off)


def png_upright_size(bytes: List[UInt8], w: Int, h: Int) -> Optional[Tuple[Int, Int]]:
    var pos = 8
    var chunks = 0
    while pos + 12 <= len(bytes):
        if chunks >= MAX_ORIENTATION_SCAN_ITEMS:
            return Optional[Tuple[Int, Int]]()
        chunks += 1
        var ln = be_u32(bytes, pos)
        if not ln:
            return Optional[Tuple[Int, Int]]()
        var length = ln.value()
        var kind_is_exif = bytes[pos + 4] == 101 and bytes[pos + 5] == 88 and bytes[pos + 6] == 73 and bytes[pos + 7] == 102
        var kind_is_iend = bytes[pos + 4] == 73 and bytes[pos + 5] == 69 and bytes[pos + 6] == 78 and bytes[pos + 7] == 68
        var end = pos + 12 + length
        if end > len(bytes):
            break
        if kind_is_exif:
            var tiff = slice_of(bytes, pos + 8, length)
            return apply_exif_orientation(exif_orientation(tiff), w, h)
        if kind_is_iend:
            break
        pos = end
    return Optional[Tuple[Int, Int]]((w, h))


def scan_jpeg_header(bytes: List[UInt8]) -> Optional[Tuple[Bool, Int, Int, Optional[ExifOrientation]]]:
    """Returns `(has_dims, w, h, orientation)`, or `None` when the scan budget is exhausted."""
    var i = 2
    var segments = 0
    var has_dims = False
    var dw = 0
    var dh = 0
    var found = Optional[ExifOrientation]()
    var n = len(bytes)
    while i < n:
        if segments >= MAX_ORIENTATION_SCAN_ITEMS:
            return Optional[Tuple[Bool, Int, Int, Optional[ExifOrientation]]]()
        if bytes[i] != 0xFF:
            break
        while i < n and bytes[i] == 0xFF:
            i += 1
        if i >= n:
            break
        var marker = Int(bytes[i])
        i += 1
        segments += 1
        if marker == 0x01 or (marker >= 0xD0 and marker <= 0xD8):
            continue
        if marker == 0x00 or marker == 0xD9 or marker == 0xDA:
            break
        if i + 2 > n:
            return Optional[Tuple[Bool, Int, Int, Optional[ExifOrientation]]]()
        var seg_len = be_u16(bytes, i)
        if seg_len < 2:
            break
        var seg_end = i + seg_len
        if seg_end > n:
            return Optional[Tuple[Bool, Int, Int, Optional[ExifOrientation]]]()
        var p0 = i + 2
        var plen = seg_end - p0
        if marker == 0xE1:
            if plen >= 6 and bytes[p0] == 69 and bytes[p0 + 1] == 120 and bytes[p0 + 2] == 105 and bytes[p0 + 3] == 102 and bytes[p0 + 4] == 0 and bytes[p0 + 5] == 0:
                var tiff = slice_of(bytes, p0 + 6, plen - 6)
                var o = exif_orientation(tiff)
                if o:
                    found = o
        elif (marker >= 0xC0 and marker <= 0xC3) or (marker >= 0xC5 and marker <= 0xC7) or (marker >= 0xC9 and marker <= 0xCB) or (marker >= 0xCD and marker <= 0xCF):
            if plen >= 5:
                dh = be_u16(bytes, p0 + 1)
                dw = be_u16(bytes, p0 + 3)
                has_dims = True
        i = seg_end
    return Optional[Tuple[Bool, Int, Int, Optional[ExifOrientation]]]((has_dims, dw, dh, found))


def jpeg_upright_size(bytes: List[UInt8], w: Int, h: Int) -> Optional[Tuple[Int, Int]]:
    var s = scan_jpeg_header(bytes)
    if not s:
        return Optional[Tuple[Int, Int]]()
    return apply_exif_orientation(s.value()[3], w, h)


def webp_upright_size(bytes: List[UInt8], w: Int, h: Int) -> Optional[Tuple[Int, Int]]:
    var first_opt = read_riff_chunk(bytes, 12)
    if not first_opt:
        return Optional[Tuple[Int, Int]]()
    var first = first_opt.value().copy()
    if first.fourcc == "VP8 " or first.fourcc == "VP8L":
        return Optional[Tuple[Int, Int]]((w, h))
    if first.fourcc != "VP8X":
        return Optional[Tuple[Int, Int]]()
    if first.size < 1:
        return Optional[Tuple[Int, Int]]()
    var flags = Int(bytes[first.start])
    var has_anim = (flags & 0x02) != 0
    var has_exif = (flags & 0x08) != 0
    if has_anim and has_exif:
        return Optional[Tuple[Int, Int]]()
    var chunks = 0
    var saw_anmf = False
    var pos = first.next
    while True:
        var c = read_riff_chunk(bytes, pos)
        if not c:
            break
        var ch = c.value().copy()
        if chunks >= MAX_ORIENTATION_SCAN_ITEMS:
            return Optional[Tuple[Int, Int]]()
        chunks += 1
        if ch.fourcc == "EXIF":
            if has_anim or saw_anmf:
                return Optional[Tuple[Int, Int]]()
            var declared = le_u32(bytes, pos + 4).value()
            if ch.size < declared:
                return Optional[Tuple[Int, Int]]()
            var off = 0
            if ch.size >= 6 and bytes[ch.start] == 69 and bytes[ch.start + 1] == 120 and bytes[ch.start + 2] == 105 and bytes[ch.start + 3] == 102 and bytes[ch.start + 4] == 0 and bytes[ch.start + 5] == 0:
                off = 6
            var tiff = slice_of(bytes, ch.start + off, ch.size - off)
            return apply_exif_orientation(exif_orientation(tiff), w, h)
        if ch.fourcc == "ANMF":
            saw_anmf = True
            if has_exif:
                return Optional[Tuple[Int, Int]]()
        pos = ch.next
    if has_exif:
        return Optional[Tuple[Int, Int]]()
    return Optional[Tuple[Int, Int]]((w, h))


def upright_size_for_validated(format: RasterFormat, bytes: List[UInt8], w: Int, h: Int) raises -> Optional[Tuple[Int, Int]]:
    if format == RasterFormat.Png:
        return png_upright_size(bytes, w, h)
    if format == RasterFormat.Jpeg:
        return jpeg_upright_size(bytes, w, h)
    if format == RasterFormat.Webp:
        return webp_upright_size(bytes, w, h)
    if format == RasterFormat.Gif or format == RasterFormat.Exr:
        return Optional[Tuple[Int, Int]]((w, h))
    if format == RasterFormat.Jxl or format == RasterFormat.Ktx2:
        # Rust: JPEG XL orientation and KTX2 need deeper inspection than the probe does; no upright size.
        return Optional[Tuple[Int, Int]]()
    raise not_ported("upright size for AVIF/HEIF/BMP/ICO (bmff.rs upright_size and BMP/ICO are step 73)")


def probe_raster(bytes: List[UInt8], limits: ImageLimits) raises -> RasterInfo:
    var r = probe_raster_with_format(bytes, limits)
    return r[0]


def probe_raster_with_format(bytes: List[UInt8], limits: ImageLimits) raises -> Tuple[RasterInfo, RasterFormat]:
    var p = probe_with_limits(bytes, for_probe(limits))
    var fmt = p[0]
    var w = p[1]
    var h = p[2]
    var up = upright_size_for_validated(fmt, bytes, w, h)
    if up:
        var d = up.value()
        return (RasterInfo(w, h, True, d[0], d[1]), fmt)
    return (RasterInfo(w, h, False, 0, 0), fmt)


def web_upright_dimensions(bytes: List[UInt8]) -> Optional[Tuple[Int, Int]]:
    """Rust `probe::web_upright_dimensions`: upright `[w, h]` for the web preflight, or `None`."""
    var png_sig: List[UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    var is_png = len(bytes) >= 8
    if is_png:
        for i in range(8):
            if bytes[i] != png_sig[i]:
                is_png = False
    if is_png:
        if len(bytes) < 24:
            return Optional[Tuple[Int, Int]]()
        if not (bytes[12] == 73 and bytes[13] == 72 and bytes[14] == 68 and bytes[15] == 82):  # IHDR
            return Optional[Tuple[Int, Int]]()
        var w = (Int(bytes[16]) << 24) | (Int(bytes[17]) << 16) | (Int(bytes[18]) << 8) | Int(bytes[19])
        var h = (Int(bytes[20]) << 24) | (Int(bytes[21]) << 16) | (Int(bytes[22]) << 8) | Int(bytes[23])
        return png_upright_size(bytes, w, h)
    if len(bytes) >= 2 and bytes[0] == 0xFF and bytes[1] == 0xD8:
        var s = scan_jpeg_header(bytes)
        if not s:
            return Optional[Tuple[Int, Int]]()
        var v = s.value().copy()
        if not v[0]:
            return Optional[Tuple[Int, Int]]()
        return apply_exif_orientation(v[3], v[1], v[2])
    if len(bytes) >= 26 and bytes[0] == 66 and bytes[1] == 77:  # "BM"
        var dib = Int(bytes[14]) | (Int(bytes[15]) << 8) | (Int(bytes[16]) << 16) | (Int(bytes[17]) << 24)
        if dib >= 40:
            var w = Int(bytes[18]) | (Int(bytes[19]) << 8) | (Int(bytes[20]) << 16) | (Int(bytes[21]) << 24)
            var h = Int(bytes[22]) | (Int(bytes[23]) << 8) | (Int(bytes[24]) << 16) | (Int(bytes[25]) << 24)
            if w >= 2147483648:
                w -= 4294967296
            if h >= 2147483648:
                h -= 4294967296
            if w > 0 and h != 0 and h != -2147483648:
                return Optional[Tuple[Int, Int]]((w, abs(h)))
    if len(bytes) >= 10 and bytes[0] == 71 and bytes[1] == 73 and bytes[2] == 70:  # "GIF"
        var w = Int(bytes[6]) | (Int(bytes[7]) << 8)
        var h = Int(bytes[8]) | (Int(bytes[9]) << 8)
        return Optional[Tuple[Int, Int]]((w, h))
    return Optional[Tuple[Int, Int]]()
