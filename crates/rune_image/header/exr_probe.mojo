# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/header/exr_probe.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded OpenEXR header parser: magic, version and flags, attribute scan, and window limits.

Only the display and data windows, the channel list and the part type are read; no pixel data.
"""

from rune_image.lib import ImageError
from rune_image.limits import ImageLimits, fits

comptime MAX_EXR_PARTS: Int = 64
comptime MAX_EXR_ATTRIBUTES: Int = 1024
comptime MAX_EXR_CHANNELS: Int = 256
comptime MAX_EXR_HEADER_BYTES: Int = 2 * 1024 * 1024


def exr_magic() -> List[UInt8]:
    var m: List[UInt8] = [0x76, 0x2F, 0x31, 0x01]
    return m^


def is_exr(bytes: List[UInt8]) -> Bool:
    if len(bytes) < 4:
        return False
    var m = exr_magic()
    for i in range(4):
        if bytes[i] != m[i]:
            return False
    return True


def invalid(msg: String) -> Error:
    return Error("ImageError(\"OpenEXR: " + msg + "\")")


def over_budget() -> Error:
    return Error("ImageError(\"OpenEXR image exceeds pixel budget\")")


def _read_u32(bytes: List[UInt8], mut pos: Int) raises -> Int:
    if pos < 0 or pos + 4 > len(bytes):
        raise invalid("truncated header")
    var v = Int(bytes[pos]) | (Int(bytes[pos + 1]) << 8) | (Int(bytes[pos + 2]) << 16) | (Int(bytes[pos + 3]) << 24)
    pos += 4
    return v


def _read_i32(bytes: List[UInt8], mut pos: Int) raises -> Int:
    var u = _read_u32(bytes, pos)
    if u >= 2147483648:
        return u - 4294967296
    return u


def _read_cstr(bytes: List[UInt8], mut pos: Int, max_len: Int) raises -> List[UInt8]:
    """Rust `read_cstr`: a non-empty NUL-terminated name of at most `max_len` bytes."""
    var start = pos
    if start > len(bytes):
        raise invalid("truncated header")
    var limit = min(start + max_len + 1, len(bytes))
    var rel = -1
    for i in range(start, limit):
        if bytes[i] == 0:
            rel = i - start
            break
    if rel < 0:
        raise invalid("unterminated or overlong header string")
    if rel == 0:
        raise invalid("empty header string")
    var out = List[UInt8](capacity=rel)
    for i in range(rel):
        out.append(bytes[start + i])
    pos = start + rel + 1
    return out^


def _eq(name: List[UInt8], lit: String) -> Bool:
    var b = lit.as_bytes()
    if len(name) != len(b):
        return False
    for i in range(len(name)):
        if name[i] != b[i]:
            return False
    return True


def _i32_at(val: List[UInt8], at: Int) -> Int:
    var v = Int(val[at]) | (Int(val[at + 1]) << 8) | (Int(val[at + 2]) << 16) | (Int(val[at + 3]) << 24)
    if v >= 2147483648:
        return v - 4294967296
    return v


def parse_box2i(val: List[UInt8]) raises -> Tuple[Int, Int]:
    if len(val) != 16:
        raise invalid("invalid box2i attribute length")
    var x_min = _i32_at(val, 0)
    var y_min = _i32_at(val, 4)
    var x_max = _i32_at(val, 8)
    var y_max = _i32_at(val, 12)
    if x_max < x_min or y_max < y_min:
        raise invalid("inverted box2i bounds")
    var w = x_max - x_min + 1
    var h = y_max - y_min + 1
    if w > 4294967295 or h > 4294967295:
        raise over_budget()
    return (w, h)


@fieldwise_init
struct ExrChannels(Copyable, ImplicitlyCopyable):
    var has_r: Bool
    var has_g: Bool
    var has_b: Bool
    var has_a: Bool

    def has_rgb(self) -> Bool:
        return self.has_r and self.has_g and self.has_b

    def decoded_bpp(self) -> Int:
        return 16 if self.has_a else 12


def parse_chlist(val: List[UInt8], max_name_len: Int) raises -> ExrChannels:
    var pos = 0
    var count = 0
    var out = ExrChannels(False, False, False, False)
    while pos < len(val):
        if val[pos] == 0:
            pos += 1
            if count == 0 or pos != len(val):
                raise invalid("malformed channel list")
            return out
        if count >= MAX_EXR_CHANNELS:
            raise invalid("channel list exceeds limit")
        var name = _read_cstr(val, pos, max_name_len)
        var desc_end = pos + 16
        if desc_end > len(val):
            raise invalid("truncated channel entry")
        var pixel_type = _i32_at(val, pos)
        if not (pixel_type >= 0 and pixel_type <= 2):
            raise invalid("unsupported channel pixel type")
        # Channel descriptor layout: pixel type (4), pLinear+reserved (4), xSampling (4), ySampling (4).
        var x_sampling = _i32_at(val, pos + 8)
        var y_sampling = _i32_at(val, pos + 12)
        if x_sampling <= 0 or y_sampling <= 0:
            raise invalid("invalid channel sampling")
        if _eq(name, "R"):
            out.has_r = True
        elif _eq(name, "G"):
            out.has_g = True
        elif _eq(name, "B"):
            out.has_b = True
        elif _eq(name, "A"):
            out.has_a = True
        pos = desc_end
        count += 1
    raise invalid("unterminated channel list")


@fieldwise_init
struct ParsedPart(Copyable, ImplicitlyCopyable):
    var display_w: Int
    var display_h: Int
    var data_w: Int
    var data_h: Int
    var channels: ExrChannels
    var is_deep: Bool


def parse_part(bytes: List[UInt8], mut pos: Int, max_name_len: Int, file_deep_flag: Bool) raises -> ParsedPart:
    var has_display = False
    var display = (0, 0)
    var has_data = False
    var data = (0, 0)
    var has_channels = False
    var channels = ExrChannels(False, False, False, False)
    var is_deep = file_deep_flag
    for _ in range(MAX_EXR_ATTRIBUTES):
        if pos >= len(bytes):
            raise invalid("truncated header")
        if pos > MAX_EXR_HEADER_BYTES:
            raise invalid("header exceeds scan limit")
        if bytes[pos] == 0:
            pos += 1
            if not has_display:
                raise invalid("missing displayWindow attribute")
            if not has_data:
                raise invalid("missing dataWindow attribute")
            if not has_channels:
                raise invalid("missing channels attribute")
            return ParsedPart(display[0], display[1], data[0], data[1], channels, is_deep)
        var name = _read_cstr(bytes, pos, max_name_len)
        var kind = _read_cstr(bytes, pos, max_name_len)
        var size = _read_i32(bytes, pos)
        if size < 0:
            raise invalid("negative attribute size")
        var val_end = pos + size
        if val_end > len(bytes) or val_end > MAX_EXR_HEADER_BYTES:
            raise invalid("truncated or oversized attribute value")
        var val = List[UInt8](capacity=size)
        for i in range(size):
            val.append(bytes[pos + i])
        pos = val_end
        if _eq(name, "displayWindow") and _eq(kind, "box2i"):
            display = parse_box2i(val)
            has_display = True
        elif _eq(name, "dataWindow") and _eq(kind, "box2i"):
            data = parse_box2i(val)
            has_data = True
        elif _eq(name, "channels") and _eq(kind, "chlist"):
            channels = parse_chlist(val, max_name_len)
            has_channels = True
        elif _eq(name, "type") and _eq(kind, "string"):
            is_deep = _eq(val, "deepscanline") or _eq(val, "deeptile")
    raise invalid("header exceeds attribute limit")


def check_part_limits(part: ParsedPart, limits: ImageLimits) raises:
    var bpp = part.channels.decoded_bpp()
    if not fits(limits, part.display_w, part.display_h, bpp) or not fits(limits, part.data_w, part.data_h, bpp):
        raise over_budget()


def dimensions_with_limits(bytes: List[UInt8], limits: ImageLimits) raises -> Tuple[Int, Int]:
    """Rust `dimensions_with_limits`: the display window of the selected part."""
    if not is_exr(bytes):
        raise invalid("missing OpenEXR magic")
    var pos = 4
    var flags = _read_u32(bytes, pos)
    var version = flags & 0xFF
    if version != 2:
        raise invalid("unsupported OpenEXR version")
    if (flags & 0x0100) != 0 or (flags >> 13) != 0:
        raise invalid("unsupported OpenEXR feature flags")
    var is_single_tile = (flags & 0x0200) != 0
    var has_long_names = (flags & 0x0400) != 0
    var has_deep_data = (flags & 0x0800) != 0
    var has_multiple_layers = (flags & 0x1000) != 0
    if is_single_tile and (has_deep_data or has_multiple_layers):
        raise invalid("conflicting OpenEXR header flags")
    var max_name_len = 255 if has_long_names else 31
    if not has_multiple_layers:
        var part = parse_part(bytes, pos, max_name_len, has_deep_data)
        check_part_limits(part, limits)
        return (part.display_w, part.display_h)
    var has_first = False
    var first = (0, 0)
    var has_selected = False
    var selected = (0, 0)
    for _ in range(MAX_EXR_PARTS):
        if pos >= len(bytes):
            raise invalid("truncated multipart header")
        if bytes[pos] == 0:
            if has_selected:
                return selected
            if has_first:
                return first
            raise invalid("empty multipart header")
        var part = parse_part(bytes, pos, max_name_len, False)
        check_part_limits(part, limits)
        if not has_first:
            has_first = True
            first = (part.display_w, part.display_h)
        if not has_selected and not part.is_deep and part.channels.has_rgb():
            has_selected = True
            selected = (part.display_w, part.display_h)
    raise invalid("multipart header exceeds part limit")
