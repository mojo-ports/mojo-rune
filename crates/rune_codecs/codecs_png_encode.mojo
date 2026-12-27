# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-codecs/src/png/encode.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""PNG encoder with optional adaptive row filtering and metadata chunks."""

from rune_codecs.codecs_crc32 import crc32
from rune_deflate.container import ZlibDeflater, compress_zlib
from rune_codecs.codecs_error import MAX_PNG_U31, checked_mul
from rune_codecs.codecs_png_filter import (
    F_NONE,
    F_SUB,
    F_UP,
    F_AVERAGE,
    F_PAETH,
    filter_row,
    filter_row_adaptive,
    rptr,
)
from rune_codecs.codecs_png_types import (
    BitDepth,
    Chromaticities,
    Cicp,
    ColorType,
    PixelDimensions,
    SrgbIntent,
    png_signature,
)

comptime MAX_IDAT_CHUNK: Int = 16 * 1024 * 1024
comptime DEFAULT_LEVEL: Int = 6


enum FilterStrategy(Copyable, ImplicitlyCopyable, Equatable):
    case Adaptive
    case None_
    case Sub
    case Up
    case Average
    case Paeth


struct EncodeOptions(Copyable):
    var compression: Int
    var filter: FilterStrategy
    var srgb: Optional[SrgbIntent]
    var iccp_name: Optional[String]
    """`iCCP` profile name; present together with `iccp_data`."""
    var iccp_data: List[UInt8]
    var cicp: Optional[Cicp]
    var gamma: Optional[Int]
    var chrm: Optional[Chromaticities]
    var phys: Optional[PixelDimensions]
    var exif: Optional[List[UInt8]]

    def __init__(out self):
        self.compression = DEFAULT_LEVEL
        self.filter = FilterStrategy.Adaptive
        self.srgb = None
        self.iccp_name = None
        self.iccp_data = List[UInt8]()
        self.cicp = None
        self.gamma = None
        self.chrm = None
        self.phys = None
        self.exif = None


def encode_rgba8(width: Int, height: Int, rgba: List[UInt8]) raises -> List[UInt8]:
    return encode_rgba8_with_options(width, height, rgba, EncodeOptions())


def encode_rgba8_with_options(
    width: Int, height: Int, rgba: List[UInt8], opts: EncodeOptions
) raises -> List[UInt8]:
    return encode_raw(width, height, ColorType.Rgba, BitDepth.Eight, rgba, None, None, opts)


def encode_rgba16_with_options(
    width: Int, height: Int, rgba16_be: List[UInt8], opts: EncodeOptions
) raises -> List[UInt8]:
    return encode_raw(width, height, ColorType.Rgba, BitDepth.Sixteen, rgba16_be, None, None, opts)


def encode_rgb8(width: Int, height: Int, rgb: List[UInt8]) raises -> List[UInt8]:
    return encode_rgb8_with_options(width, height, rgb, EncodeOptions())


def encode_rgb8_with_options(
    width: Int, height: Int, rgb: List[UInt8], opts: EncodeOptions
) raises -> List[UInt8]:
    return encode_raw(width, height, ColorType.Rgb, BitDepth.Eight, rgb, None, None, opts)


def encode_gray8(width: Int, height: Int, gray: List[UInt8]) raises -> List[UInt8]:
    return encode_gray8_with_options(width, height, gray, EncodeOptions())


def encode_gray8_with_options(
    width: Int, height: Int, gray: List[UInt8], opts: EncodeOptions
) raises -> List[UInt8]:
    return encode_raw(width, height, ColorType.Grayscale, BitDepth.Eight, gray, None, None, opts)


def _push_be32(mut out: List[UInt8], v: Int):
    out.append(UInt8((v >> 24) & 255))
    out.append(UInt8((v >> 16) & 255))
    out.append(UInt8((v >> 8) & 255))
    out.append(UInt8(v & 255))


def _write_chunk(mut out: List[UInt8], kind: String, data: List[UInt8]) raises:
    if len(data) > MAX_PNG_U31:
        raise Error("InvalidEncodeOptions")
    _push_be32(out, len(data))
    var start = len(out)
    for b in kind.as_bytes():
        out.append(b)
    for b in data:
        out.append(b)
    var c = crc32(out, start, len(out))
    _push_be32(out, Int(c))


def _write_latin1_keyword(name: String, mut out: List[UInt8]) raises:
    """Validates and appends a Latin-1 keyword (1..=79 printable bytes, no leading, trailing or
    consecutive spaces)."""
    var prev_space = False
    for ch in name.codepoints():
        var cp = Int(ch.to_u32())
        var ok = (cp >= 0x20 and cp <= 0x7E) or (cp >= 0xA1 and cp <= 0xFF)
        if (not ok) or len(out) >= 79:
            raise Error("InvalidEncodeOptions")
        if cp == 32:
            if len(out) == 0 or prev_space:
                raise Error("InvalidEncodeOptions")
            prev_space = True
        else:
            prev_space = False
        out.append(UInt8(cp))
    if len(out) == 0 or prev_space:
        raise Error("InvalidEncodeOptions")


def _begin_idat(mut out: List[UInt8]) -> Int:
    var header = len(out)
    out.append(0)
    out.append(0)
    out.append(0)
    out.append(0)
    out.append(UInt8(ord("I")))
    out.append(UInt8(ord("D")))
    out.append(UInt8(ord("A")))
    out.append(UInt8(ord("T")))
    return header


def _split_overflow_idats(mut out: List[UInt8], mut idat_header: Int):
    while True:
        var header = idat_header
        var data_start = header + 8
        if len(out) - data_start <= MAX_IDAT_CHUNK:
            return
        var split = data_start + MAX_IDAT_CHUNK
        var tail_len = len(out) - split
        out[header] = UInt8((MAX_IDAT_CHUNK >> 24) & 255)
        out[header + 1] = UInt8((MAX_IDAT_CHUNK >> 16) & 255)
        out[header + 2] = UInt8((MAX_IDAT_CHUNK >> 8) & 255)
        out[header + 3] = UInt8(MAX_IDAT_CHUNK & 255)
        var crc = crc32(out, header + 4, split)
        out.resize(len(out) + 12, 0)
        var i = tail_len - 1
        while i >= 0:
            out[split + 12 + i] = out[split + i]
            i -= 1
        out[split] = UInt8((crc >> 24) & 255)
        out[split + 1] = UInt8((crc >> 16) & 255)
        out[split + 2] = UInt8((crc >> 8) & 255)
        out[split + 3] = UInt8(crc & 255)
        out[split + 4] = 0
        out[split + 5] = 0
        out[split + 6] = 0
        out[split + 7] = 0
        out[split + 8] = UInt8(ord("I"))
        out[split + 9] = UInt8(ord("D"))
        out[split + 10] = UInt8(ord("A"))
        out[split + 11] = UInt8(ord("T"))
        idat_header = split + 4


def _finish_idat(mut out: List[UInt8], mut idat_header: Int):
    _split_overflow_idats(out, idat_header)
    var header = idat_header
    var data_len = len(out) - (header + 8)
    out[header] = UInt8((data_len >> 24) & 255)
    out[header + 1] = UInt8((data_len >> 16) & 255)
    out[header + 2] = UInt8((data_len >> 8) & 255)
    out[header + 3] = UInt8(data_len & 255)
    var c = crc32(out, header + 4, len(out))
    _push_be32(out, Int(c))


def encode_raw(
    width: Int,
    height: Int,
    color_type: ColorType,
    bit_depth: BitDepth,
    data: List[UInt8],
    palette: Optional[List[UInt8]],
    trns: Optional[List[UInt8]],
    opts: EncodeOptions,
) raises -> List[UInt8]:
    """Encodes native PNG scanlines for any valid `(color_type, bit_depth)`; `palette` is a flat
    list of RGB triplets."""
    if width == 0 or height == 0 or width > MAX_PNG_U31 or height > MAX_PNG_U31:
        raise Error("InvalidDimensions")
    if not color_type.valid_bit_depth(bit_depth):
        raise Error("UnsupportedFormat")
    if palette:
        var pal_n = len(palette.value()) // 3
        if (
            color_type == ColorType.Grayscale
            or color_type == ColorType.GrayscaleAlpha
            or pal_n == 0
            or pal_n > 256
        ):
            raise Error("InvalidPalette")
        if color_type == ColorType.Indexed and pal_n > (1 << bit_depth.bits()):
            raise Error("InvalidPalette")
    elif color_type == ColorType.Indexed:
        raise Error("InvalidPalette")
    if trns:
        var tl = len(trns.value())
        var ok = False
        if color_type == ColorType.Grayscale:
            ok = tl == 2
        elif color_type == ColorType.Rgb:
            ok = tl == 6
        elif color_type == ColorType.Indexed:
            ok = Bool(palette) and tl <= len(palette.value()) // 3
        if not ok:
            raise Error("InvalidTransparency")

    var row_bits = checked_mul(checked_mul(width, color_type.channels()), bit_depth.bits())
    if row_bits < 0:
        raise Error("InvalidDimensions")
    var row_bytes = (row_bits + 7) // 8
    var expected = checked_mul(row_bytes, height)
    if expected < 0:
        raise Error("InvalidDimensions")
    if len(data) != expected:
        raise Error(
            "InvalidBufferLength { expected: " + String(expected) + ", actual: " + String(len(data)) + " }"
        )

    var out = List[UInt8](capacity=64 + expected // 2)
    for b in png_signature():
        out.append(b)

    var ihdr = List[UInt8]()
    _push_be32(ihdr, width)
    _push_be32(ihdr, height)
    ihdr.append(UInt8(bit_depth.bits()))
    ihdr.append(UInt8(color_type.code()))
    ihdr.append(0)
    ihdr.append(0)
    ihdr.append(0)
    _write_chunk(out, "IHDR", ihdr)

    var level = min(opts.compression, 9)

    if opts.cicp:
        var c = opts.cicp.value()
        if c.matrix_coefficients != 0:
            raise Error("InvalidEncodeOptions")
        var payload = List[UInt8]()
        payload.append(UInt8(c.color_primaries))
        payload.append(UInt8(c.transfer_characteristics))
        payload.append(UInt8(c.matrix_coefficients))
        payload.append(UInt8(1) if c.video_full_range else UInt8(0))
        _write_chunk(out, "cICP", payload)
    if opts.iccp_name:
        if len(opts.iccp_data) > MAX_PNG_U31:
            raise Error("InvalidEncodeOptions")
        var payload = List[UInt8]()
        _write_latin1_keyword(opts.iccp_name.value(), payload)
        payload.append(0)
        payload.append(0)
        var z = compress_zlib(opts.iccp_data, level)
        for b in z:
            payload.append(b)
        _write_chunk(out, "iCCP", payload)
    if opts.srgb:
        var payload = List[UInt8]()
        payload.append(UInt8(opts.srgb.value().code()))
        _write_chunk(out, "sRGB", payload)
    if opts.gamma:
        var payload = List[UInt8]()
        _push_be32(payload, opts.gamma.value())
        _write_chunk(out, "gAMA", payload)
    if opts.chrm:
        var c = opts.chrm.value()
        var payload = List[UInt8]()
        _push_be32(payload, c.white_x)
        _push_be32(payload, c.white_y)
        _push_be32(payload, c.red_x)
        _push_be32(payload, c.red_y)
        _push_be32(payload, c.green_x)
        _push_be32(payload, c.green_y)
        _push_be32(payload, c.blue_x)
        _push_be32(payload, c.blue_y)
        _write_chunk(out, "cHRM", payload)
    if palette:
        _write_chunk(out, "PLTE", palette.value())
    if trns:
        _write_chunk(out, "tRNS", trns.value())
    if opts.phys:
        var p = opts.phys.value()
        var payload = List[UInt8]()
        _push_be32(payload, p.x_per_unit)
        _push_be32(payload, p.y_per_unit)
        payload.append(UInt8(p.unit.code()))
        _write_chunk(out, "pHYs", payload)
    if opts.exif:
        _write_chunk(out, "eXIf", opts.exif.value())

    var bpp = (color_type.channels() * bit_depth.bits() + 7) // 8
    var best = List[UInt8]()
    var candidate = List[UInt8]()
    if opts.filter == FilterStrategy.Adaptive:
        best = List[UInt8](length=row_bytes, fill=0)
    if opts.filter != FilterStrategy.None_:
        candidate = List[UInt8](length=row_bytes, fill=0)

    var idat_header = _begin_idat(out)
    var deflater = ZlibDeflater(level)
    var fbyte = List[UInt8](length=1, fill=0)
    var dp = rptr(data)
    for y in range(height):
        var off = y * row_bytes
        var src = dp.unsafe_offset(off)
        var has_prev = y > 0
        var prev = dp.unsafe_offset(off - row_bytes) if has_prev else dp
        var chosen = F_NONE
        var use_best = False
        var use_cand = False
        if opts.filter == FilterStrategy.Adaptive:
            chosen = filter_row_adaptive(bpp, prev, has_prev, src, best, candidate, row_bytes)
            use_best = chosen != F_NONE
        elif opts.filter == FilterStrategy.None_:
            chosen = F_NONE
        else:
            if opts.filter == FilterStrategy.Sub:
                chosen = F_SUB
            elif opts.filter == FilterStrategy.Up:
                chosen = F_UP
            elif opts.filter == FilterStrategy.Average:
                chosen = F_AVERAGE
            else:
                chosen = F_PAETH
            filter_row(chosen, bpp, prev, has_prev, src, rptr(candidate), row_bytes)
            use_cand = True
        fbyte[0] = UInt8(chosen)
        deflater.write(fbyte, 0, 1, out)
        if use_best:
            deflater.write(best, 0, row_bytes, out)
        elif use_cand:
            deflater.write(candidate, 0, row_bytes, out)
        else:
            deflater.write(data, off, off + row_bytes, out)
        _split_overflow_idats(out, idat_header)

    deflater.finish(out)
    _finish_idat(out, idat_header)
    _write_chunk(out, "IEND", List[UInt8]())
    return out^
