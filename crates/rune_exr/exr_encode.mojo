# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-exr/src/encode.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Single-part scanline OpenEXR encoder (NONE, RLE, ZIPS, ZIP).

Deviation: `pack_row` closures are replaced by a flag selecting the f32 or f16 sample list. Errors are
`Error("<ExrError variant>")`.
"""

from std.math import isfinite
from rune_exr.exr_error import ExrLimits
from rune_exr.exr_types import Box2i, Chromaticities, Compression, LineOrder, PixelType
from rune_exr.exr_compress import compress_chunk
from rune_exr.exr_f16 import f32_to_bits

comptime DEFAULT_LEVEL: Int = 6
comptime SPEC_RGBA: Int = 0
comptime SPEC_RGB: Int = 1
comptime SPEC_GRAY: Int = 2


struct EncodeOptions(Copyable):
    var compression: Compression
    var zlib_level: Int
    var line_order: LineOrder
    var data_window_origin_x: Int
    var data_window_origin_y: Int
    var has_display_window: Bool
    var display_window: Box2i
    var pixel_aspect_ratio: Float32
    var screen_window_center_x: Float32
    var screen_window_center_y: Float32
    var screen_window_width: Float32
    var has_chromaticities: Bool
    var chromaticities: Chromaticities
    var has_adopted_neutral: Bool
    var adopted_neutral_x: Float32
    var adopted_neutral_y: Float32
    var has_white_luminance: Bool
    var white_luminance: Float32

    def __init__(out self):
        self.compression = Compression.Zip
        self.zlib_level = DEFAULT_LEVEL
        self.line_order = LineOrder.IncreasingY
        self.data_window_origin_x = 0
        self.data_window_origin_y = 0
        self.has_display_window = False
        self.display_window = Box2i(0, 0, 0, 0)
        self.pixel_aspect_ratio = 1.0
        self.screen_window_center_x = 0.0
        self.screen_window_center_y = 0.0
        self.screen_window_width = 1.0
        self.has_chromaticities = False
        self.chromaticities = Chromaticities.rec709()
        self.has_adopted_neutral = False
        self.adopted_neutral_x = 0.0
        self.adopted_neutral_y = 0.0
        self.has_white_luminance = False
        self.white_luminance = 0.0


def _spec_count(spec: Int) -> Int:
    if spec == SPEC_RGBA:
        return 4
    if spec == SPEC_RGB:
        return 3
    return 1


def _wire_names(spec: Int) -> List[String]:
    var v = List[String]()
    if spec == SPEC_RGBA:
        v.append("A")
        v.append("B")
        v.append("G")
        v.append("R")
    elif spec == SPEC_RGB:
        v.append("B")
        v.append("G")
        v.append("R")
    else:
        v.append("Y")
    return v^


def _wire_idx(spec: Int) -> List[Int]:
    var v = List[Int]()
    if spec == SPEC_RGBA:
        v.append(3)
        v.append(2)
        v.append(1)
        v.append(0)
    elif spec == SPEC_RGB:
        v.append(2)
        v.append(1)
        v.append(0)
    else:
        v.append(0)
    return v^


def _push_str(mut out: List[UInt8], s: String):
    var b = s.as_bytes()
    for i in range(len(b)):
        out.append(b[i])


def _push_le32(mut out: List[UInt8], v: Int):
    var u = v & 0xFFFFFFFF
    out.append(UInt8(u & 0xFF))
    out.append(UInt8((u >> 8) & 0xFF))
    out.append(UInt8((u >> 16) & 0xFF))
    out.append(UInt8((u >> 24) & 0xFF))


def _push_f32(mut out: List[UInt8], v: Float32):
    _push_le32(out, Int(f32_to_bits(v)))


def _push_attr(mut out: List[UInt8], name: String, kind: String, value: List[UInt8]):
    _push_str(out, name)
    out.append(0)
    _push_str(out, kind)
    out.append(0)
    _push_le32(out, len(value))
    for i in range(len(value)):
        out.append(value[i])


def _push_box2i(mut out: List[UInt8], name: String, bx: Box2i):
    var v = List[UInt8]()
    _push_le32(v, bx.x_min)
    _push_le32(v, bx.y_min)
    _push_le32(v, bx.x_max)
    _push_le32(v, bx.y_max)
    _push_attr(out, name, "box2i", v)


def _push_v2f(mut out: List[UInt8], name: String, x: Float32, y: Float32):
    var v = List[UInt8]()
    _push_f32(v, x)
    _push_f32(v, y)
    _push_attr(out, name, "v2f", v)


def _push_float_attr(mut out: List[UInt8], name: String, x: Float32):
    var v = List[UInt8]()
    _push_f32(v, x)
    _push_attr(out, name, "float", v)


def validate_options(width: Int, height: Int, options: EncodeOptions) raises -> Tuple[Box2i, Box2i]:
    var c = options.compression
    if not (
        c == Compression.Uncompressed or c == Compression.Rle or c == Compression.Zips or c == Compression.Zip
    ):
        raise Error("UnsupportedCompression(" + String(c.to_byte()) + ")")
    if options.line_order == LineOrder.RandomY:
        raise Error("InvalidEncodeOptions")
    if not isfinite(options.pixel_aspect_ratio) or options.pixel_aspect_ratio <= 0.0:
        raise Error("InvalidEncodeOptions")
    if not isfinite(options.screen_window_center_x) or not isfinite(options.screen_window_center_y):
        raise Error("InvalidEncodeOptions")
    if not isfinite(options.screen_window_width) or options.screen_window_width < 0.0:
        raise Error("InvalidEncodeOptions")
    if options.has_chromaticities and not options.chromaticities.is_finite():
        raise Error("InvalidEncodeOptions")
    if options.has_adopted_neutral:
        if not isfinite(options.adopted_neutral_x) or not isfinite(options.adopted_neutral_y):
            raise Error("InvalidEncodeOptions")
    if options.has_white_luminance and not isfinite(options.white_luminance):
        raise Error("InvalidEncodeOptions")
    var data_window = Box2i.from_origin_and_size(
        options.data_window_origin_x, options.data_window_origin_y, width, height
    )
    var display_window = data_window
    if options.has_display_window:
        _ = options.display_window.dimensions()
        display_window = options.display_window
    return (data_window, display_window)


def encode_scanline_exr(
    width: Int,
    height: Int,
    sample_count: Int,
    spec: Int,
    pixel_type: PixelType,
    options: EncodeOptions,
    use_f32: Bool,
    samples32: List[Float32],
    samples16: List[UInt16],
) raises -> List[UInt8]:
    var wd = validate_options(width, height, options)
    var data_window = wd[0]
    var display_window = wd[1]
    var w = width
    var h = height
    var stride = _spec_count(spec)
    var expected = w * h * stride
    if sample_count != expected:
        raise Error("InvalidBufferLength(" + String(expected) + "," + String(sample_count) + ")")
    var row_bytes = w * stride * pixel_type.byte_size()
    var lines_per_block = options.compression.scanlines_per_block()
    var max_chunk_bytes = row_bytes * min(lines_per_block, h)
    if max_chunk_bytes > 2147483647:
        raise Error("InvalidDimensions")
    var num_chunks = (h + lines_per_block - 1) // lines_per_block
    var table_bytes = num_chunks * 8

    var out = List[UInt8]()
    out.append(0x76)
    out.append(0x2F)
    out.append(0x31)
    out.append(0x01)
    _push_le32(out, 2)
    if options.has_adopted_neutral:
        _push_v2f(out, "adoptedNeutral", options.adopted_neutral_x, options.adopted_neutral_y)
    var names = _wire_names(spec)
    var idxs = _wire_idx(spec)
    var chlist = List[UInt8]()
    for i in range(len(names)):
        _push_str(chlist, names[i])
        chlist.append(0)
        _push_le32(chlist, pixel_type.to_i32())
        _push_le32(chlist, 0)
        _push_le32(chlist, 1)
        _push_le32(chlist, 1)
    chlist.append(0)
    _push_attr(out, "channels", "chlist", chlist)
    if options.has_chromaticities:
        var c = options.chromaticities
        var v = List[UInt8]()
        _push_f32(v, c.red_x)
        _push_f32(v, c.red_y)
        _push_f32(v, c.green_x)
        _push_f32(v, c.green_y)
        _push_f32(v, c.blue_x)
        _push_f32(v, c.blue_y)
        _push_f32(v, c.white_x)
        _push_f32(v, c.white_y)
        _push_attr(out, "chromaticities", "chromaticities", v)
    var cb = List[UInt8]()
    cb.append(UInt8(options.compression.to_byte()))
    _push_attr(out, "compression", "compression", cb)
    _push_box2i(out, "dataWindow", data_window)
    _push_box2i(out, "displayWindow", display_window)
    var lb = List[UInt8]()
    lb.append(UInt8(options.line_order.to_byte()))
    _push_attr(out, "lineOrder", "lineOrder", lb)
    _push_float_attr(out, "pixelAspectRatio", options.pixel_aspect_ratio)
    _push_v2f(out, "screenWindowCenter", options.screen_window_center_x, options.screen_window_center_y)
    _push_float_attr(out, "screenWindowWidth", options.screen_window_width)
    if options.has_white_luminance:
        _push_float_attr(out, "whiteLuminance", options.white_luminance)
    out.append(0)

    var table_pos = len(out)
    for _ in range(table_bytes):
        out.append(0)

    var raw = List[UInt8]()
    var tmp = List[UInt8]()
    var compressed = List[UInt8]()
    for step in range(num_chunks):
        var chunk_idx: Int
        if options.line_order == LineOrder.IncreasingY:
            chunk_idx = step
        elif options.line_order == LineOrder.DecreasingY:
            chunk_idx = num_chunks - 1 - step
        else:
            raise Error("InvalidEncodeOptions")
        var first_row = chunk_idx * lines_per_block
        var lines_in_chunk = min(lines_per_block, h - first_row)
        raw.clear()
        for rel_y in range(lines_in_chunk):
            var y = first_row + rel_y
            for k in range(len(idxs)):
                var ch_idx = idxs[k]
                for x in range(w):
                    var si = (y * w + x) * stride + ch_idx
                    if use_f32:
                        var u = Int(f32_to_bits(samples32[si]))
                        raw.append(UInt8(u & 0xFF))
                        raw.append(UInt8((u >> 8) & 0xFF))
                        raw.append(UInt8((u >> 16) & 0xFF))
                        raw.append(UInt8((u >> 24) & 0xFF))
                    else:
                        var u = Int(samples16[si])
                        raw.append(UInt8(u & 0xFF))
                        raw.append(UInt8((u >> 8) & 0xFF))
        var used_compressed = compress_chunk(options.compression, options.zlib_level, raw, tmp, compressed)
        var chunk_offset = len(out)
        var entry_pos = table_pos + chunk_idx * 8
        for b in range(8):
            out[entry_pos + b] = UInt8((chunk_offset >> (8 * b)) & 0xFF)
        var chunk_y = data_window.y_min + first_row
        _push_le32(out, chunk_y)
        var plen = len(compressed) if used_compressed else len(raw)
        _push_le32(out, plen)
        if used_compressed:
            for i in range(len(compressed)):
                out.append(compressed[i])
        else:
            for i in range(len(raw)):
                out.append(raw[i])
    return out^


def _encode_f32(
    width: Int, height: Int, samples: List[Float32], spec: Int, options: EncodeOptions
) raises -> List[UInt8]:
    return encode_scanline_exr(
        width, height, len(samples), spec, PixelType.Float, options, True, samples, List[UInt16]()
    )


def _encode_f16(
    width: Int, height: Int, samples: List[UInt16], spec: Int, options: EncodeOptions
) raises -> List[UInt8]:
    return encode_scanline_exr(
        width, height, len(samples), spec, PixelType.Half, options, False, List[Float32](), samples
    )


def encode_rgba_f32(width: Int, height: Int, rgba: List[Float32], compression: Compression) raises -> List[UInt8]:
    var o = EncodeOptions()
    o.compression = compression
    return _encode_f32(width, height, rgba, SPEC_RGBA, o)


def encode_rgba_f32_with_options(
    width: Int, height: Int, rgba: List[Float32], options: EncodeOptions
) raises -> List[UInt8]:
    return _encode_f32(width, height, rgba, SPEC_RGBA, options)


def encode_rgba_f16(width: Int, height: Int, rgba: List[UInt16], compression: Compression) raises -> List[UInt8]:
    var o = EncodeOptions()
    o.compression = compression
    return _encode_f16(width, height, rgba, SPEC_RGBA, o)


def encode_rgba_f16_with_options(
    width: Int, height: Int, rgba: List[UInt16], options: EncodeOptions
) raises -> List[UInt8]:
    return _encode_f16(width, height, rgba, SPEC_RGBA, options)


def encode_rgb_f32_with_options(
    width: Int, height: Int, rgb: List[Float32], options: EncodeOptions
) raises -> List[UInt8]:
    return _encode_f32(width, height, rgb, SPEC_RGB, options)


def encode_rgb_f16_with_options(
    width: Int, height: Int, rgb: List[UInt16], options: EncodeOptions
) raises -> List[UInt8]:
    return _encode_f16(width, height, rgb, SPEC_RGB, options)


def encode_gray_f32_with_options(
    width: Int, height: Int, gray: List[Float32], options: EncodeOptions
) raises -> List[UInt8]:
    return _encode_f32(width, height, gray, SPEC_GRAY, options)


def encode_gray_f16_with_options(
    width: Int, height: Int, gray: List[UInt16], options: EncodeOptions
) raises -> List[UInt8]:
    return _encode_f16(width, height, gray, SPEC_GRAY, options)
