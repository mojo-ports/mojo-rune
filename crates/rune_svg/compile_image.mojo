# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/compile/image.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Sandboxed `data:` URL decoding for `<image>` and `<feImage>` elements.

Security policy (as in Rust):
- Only `data:` URLs are accepted (no filesystem, HTTP, FIFO, device or UNC access).
- `data:image/{png,jpeg,gif,webp}` always runs the header probe (even when decoding is off).
- `data:text/plain` sniffs PNG/JPEG/GIF/WebP magic bytes only and refuses SVG fall-through.
- `data:image/svg+xml` enforces MAX_SUB_SVG_DEPTH, MAX_SUB_SVG_COUNT and MAX_SUB_SVG_BYTES.

Deviation: the Rust `raster_decode` callback is the `SvgOptions.decode_rasters` flag. When set, the
bridge calls rune_image's still decoders (PNG, JPEG, WebP, first GIF frame; Rust uses the GIF decoder
directly). When unset (default, as Rust None), a validated raster yields IMG_SKIPPED_RASTER.
"""

from rune_image.decode.raster import decode_still_raster
from rune_image.limits import limits_new
from rune_svg.blit.pixmap import Pixmap
from rune_svg.limits import (
    CompileBudget,
    MAX_SUB_SVG_BYTES,
    MAX_SUB_SVG_COUNT,
    MAX_SUB_SVG_DEPTH,
    SvgOptions,
)
from rune_svg.svg_bytes import eq_ignore_ascii_case, trim

comptime IMG_SUB_SVG: Int = 1
comptime IMG_SKIPPED_RASTER: Int = 2
comptime IMG_RASTER: Int = 3


@fieldwise_init
struct ResolvedImage(Copyable, Movable):
    """kind is IMG_SUB_SVG (bytes hold the embedded SVG), IMG_SKIPPED_RASTER, or IMG_RASTER (pixmap set)."""

    var kind: Int
    var bytes: List[UInt8]
    var pixmap: Optional[Pixmap]


def _ascii_ci_eq(bytes: List[UInt8], start: Int, pat: String) -> Bool:
    var p = pat.as_bytes()
    if start + len(p) > len(bytes):
        return False
    for i in range(len(p)):
        var a = bytes[start + i]
        var b = p[i]
        if 65 <= a <= 90:
            a = a + 32
        if 65 <= b <= 90:
            b = b + 32
        if a != b:
            return False
    return True


def _starts_with(bytes: List[UInt8], pat: List[UInt8]) -> Bool:
    if len(bytes) < len(pat):
        return False
    for i in range(len(pat)):
        if bytes[i] != pat[i]:
            return False
    return True


def _bytes_of(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _is_png_sig(bytes: List[UInt8]) -> Bool:
    return _starts_with(bytes, [137, 80, 78, 71, 13, 10, 26, 10])


def _is_gif(bytes: List[UInt8]) -> Bool:
    return _starts_with(bytes, _bytes_of("GIF87a")) or _starts_with(bytes, _bytes_of("GIF89a"))


def _is_jpeg(bytes: List[UInt8]) -> Bool:
    return _starts_with(bytes, [255, 216, 255])


def _is_webp(bytes: List[UInt8]) -> Bool:
    return len(bytes) >= 12 and bytes[0] == 82 and bytes[1] == 73 and bytes[2] == 70 and bytes[3] == 70 and bytes[8] == 87 and bytes[9] == 69 and bytes[10] == 66 and bytes[11] == 80


def resolve_image_href(
    href: String,
    sub_depth: Int,
    options: SvgOptions,
    mut budget: CompileBudget,
) raises -> Optional[ResolvedImage]:
    """Parses and validates an <image> href under the data: sandbox. None for anything not accepted."""
    var trimmed = trim(href)
    var tb = _bytes_of(trimmed)
    if len(tb) < 5 or not _ascii_ci_eq(tb, 0, "data:"):
        return None
    var rest = String(unsafe_from_utf8=tb[5:])
    var comma = -1
    var rb = rest.as_bytes()
    for i in range(len(rb)):
        if rb[i] == 44:
            comma = i
            break
    if comma < 0:
        return None
    var meta = String(unsafe_from_utf8=rb[:comma])
    var payload = String(unsafe_from_utf8=rb[comma + 1 :])

    var is_base64 = False
    var mime = String("text/plain")
    var parts = meta.split(";")
    for idx in range(len(parts)):
        var p = trim(String(parts[idx]))
        if idx == 0 and p.byte_length() > 0 and not eq_ignore_ascii_case(p, "base64"):
            mime = p
        elif eq_ignore_ascii_case(p, "base64"):
            is_base64 = True

    var is_svg = eq_ignore_ascii_case(mime, "image/svg+xml")
    var max_decode = budget.max_bytes
    if is_svg:
        max_decode = min(MAX_SUB_SVG_BYTES, budget.max_bytes)

    var bytes: List[UInt8]
    if is_base64:
        bytes = decode_base64_bounded(payload, max_decode)
    else:
        bytes = decode_percent_bounded(payload, max_decode)

    if is_svg:
        if sub_depth >= min(MAX_SUB_SVG_DEPTH, budget.max_sub_svg_depth):
            return None
        budget.sub_svg_count_used += 1
        var cap = min(MAX_SUB_SVG_COUNT, budget.max_sub_svg_count)
        if budget.sub_svg_count_used > cap:
            raise Error("SVG exceeds maximum embedded SVG count of " + String(cap))
        if len(bytes) > MAX_SUB_SVG_BYTES:
            raise Error("SVG is too large")
        return Optional(ResolvedImage(IMG_SUB_SVG, bytes^, Optional[Pixmap]()))

    var effective: String
    if eq_ignore_ascii_case(mime, "image/png"):
        effective = "image/png"
    elif eq_ignore_ascii_case(mime, "image/jpeg") or eq_ignore_ascii_case(mime, "image/jpg"):
        effective = "image/jpeg"
    elif eq_ignore_ascii_case(mime, "image/gif"):
        effective = "image/gif"
    elif eq_ignore_ascii_case(mime, "image/webp"):
        effective = "image/webp"
    elif eq_ignore_ascii_case(mime, "text/plain"):
        if _is_png_sig(bytes):
            effective = "image/png"
        elif _is_jpeg(bytes):
            effective = "image/jpeg"
        elif _is_gif(bytes):
            effective = "image/gif"
        elif _is_webp(bytes):
            effective = "image/webp"
        else:
            return None
    else:
        return None

    var dims = probe_basic_raster_header(effective, bytes)
    var rw = dims[0]
    var rh = dims[1]
    if rw > budget.max_side or rh > budget.max_side:
        raise Error("SVG embedded image is too large")
    var probed_bytes = budget.charge_pixmap(rw, rh)
    if options.decode_rasters:
        # Rust decode_svg_embedded_raster; a decoder error maps to None (Rust `Ok(None)`), i.e. skipped.
        try:
            var dec = decode_still_raster(bytes, limits_new())
            if not budget.fits_surface(UInt32(dec.width), UInt32(dec.height)):
                raise Error("SVG exceeds decoded pixel budget")
            var decoded_bytes = UInt64(dec.width) * UInt64(dec.height) * 4
            if decoded_bytes > probed_bytes:
                budget.charge_bytes(decoded_bytes - probed_bytes)
            var pm = Pixmap.from_straight_rgba(UInt32(dec.width), UInt32(dec.height), dec.rgba)
            if pm:
                return Optional(ResolvedImage(IMG_RASTER, List[UInt8](), pm^))
        except err:
            if "decoded pixel budget" in String(err):
                raise err^
    return Optional(ResolvedImage(IMG_SKIPPED_RASTER, List[UInt8](), Optional[Pixmap]()))


def _be32(b: List[UInt8], i: Int) -> UInt32:
    return (UInt32(b[i]) << 24) | (UInt32(b[i + 1]) << 16) | (UInt32(b[i + 2]) << 8) | UInt32(b[i + 3])


def _le16(b: List[UInt8], i: Int) -> UInt32:
    return UInt32(b[i]) | (UInt32(b[i + 1]) << 8)


def _le32(b: List[UInt8], i: Int) -> UInt32:
    return UInt32(b[i]) | (UInt32(b[i + 1]) << 8) | (UInt32(b[i + 2]) << 16) | (UInt32(b[i + 3]) << 24)


def probe_basic_raster_header(mime: String, bytes: List[UInt8]) raises -> SIMD[DType.uint32, 2]:
    """Width and height from a PNG, GIF, JPEG or WebP header (Rust probe_basic_raster_header)."""
    if mime == "image/png" and len(bytes) >= 24 and _is_png_sig(bytes):
        var w = _be32(bytes, 16)
        var h = _be32(bytes, 20)
        if w == 0 or h == 0:
            raise Error("SVG embedded PNG has zero dimensions")
        return SIMD[DType.uint32, 2](w, h)
    if mime == "image/gif" and len(bytes) >= 10 and _is_gif(bytes):
        var w = _le16(bytes, 6)
        var h = _le16(bytes, 8)
        if w == 0 or h == 0:
            raise Error("SVG embedded GIF has zero dimensions")
        return SIMD[DType.uint32, 2](w, h)
    if mime == "image/jpeg":
        return probe_jpeg_dimensions(bytes)
    if mime == "image/webp":
        return probe_webp_dimensions(bytes)
    raise Error("SVG embedded raster header is malformed")


def probe_jpeg_dimensions(bytes: List[UInt8]) raises -> SIMD[DType.uint32, 2]:
    if len(bytes) < 4 or bytes[0] != 255 or bytes[1] != 216:
        raise Error("SVG embedded JPEG header is malformed")
    var i = 2
    var n = len(bytes)
    while i < n:
        while i < n and bytes[i] != 255:
            i += 1
        while i < n and bytes[i] == 255:
            i += 1
        if i >= n:
            break
        var marker = bytes[i]
        i += 1
        if marker == 0 or marker == 1 or (208 <= marker and marker <= 217):
            if marker == 217:
                break
            continue
        if i + 2 > n:
            raise Error("SVG embedded JPEG header is truncated")
        var seg_len = Int(bytes[i]) * 256 + Int(bytes[i + 1])
        if seg_len < 2 or i + seg_len > n:
            raise Error("SVG embedded JPEG segment is malformed")
        var is_sof = (192 <= marker and marker <= 195) or (197 <= marker and marker <= 199) or (201 <= marker and marker <= 203) or (205 <= marker and marker <= 207)
        if is_sof:
            if seg_len < 7 or i + 7 > n:
                raise Error("SVG embedded JPEG SOF marker is truncated")
            var h = UInt32(Int(bytes[i + 3]) * 256 + Int(bytes[i + 4]))
            var w = UInt32(Int(bytes[i + 5]) * 256 + Int(bytes[i + 6]))
            if w == 0 or h == 0:
                raise Error("SVG embedded JPEG has zero dimensions")
            return SIMD[DType.uint32, 2](w, h)
        i += seg_len
    raise Error("SVG embedded JPEG missing SOF dimensions")


def probe_webp_dimensions(bytes: List[UInt8]) raises -> SIMD[DType.uint32, 2]:
    if len(bytes) < 20 or not (bytes[0] == 82 and bytes[1] == 73 and bytes[2] == 70 and bytes[3] == 70) or not (bytes[8] == 87 and bytes[9] == 69 and bytes[10] == 66 and bytes[11] == 80):
        raise Error("SVG embedded WebP header is malformed")
    var c0 = bytes[12]
    var c1 = bytes[13]
    var c2 = bytes[14]
    var c3 = bytes[15]
    var chunk_size = Int(_le32(bytes, 16))
    var payload_start = 20
    var payload_end = payload_start + chunk_size
    if payload_end > len(bytes) or payload_end < payload_start:
        raise Error("SVG embedded WebP chunk is truncated")
    var payload = List[UInt8]()
    for k in range(payload_start, payload_end):
        payload.append(bytes[k])
    var chunk = String(unsafe_from_utf8=[c0, c1, c2, c3])
    if chunk == "VP8 ":
        if len(payload) < 10 or not (payload[3] == 157 and payload[4] == 1 and payload[5] == 42):
            raise Error("SVG embedded WebP VP8 header is malformed")
        var w = UInt32(_le16(payload, 6) & 0x3FFF)
        var h = UInt32(_le16(payload, 8) & 0x3FFF)
        if w == 0 or h == 0:
            raise Error("SVG embedded WebP has zero dimensions")
        return SIMD[DType.uint32, 2](w, h)
    if chunk == "VP8L":
        if len(payload) < 5 or payload[0] != 47:
            raise Error("SVG embedded WebP VP8L header is malformed")
        var bits = _le32(payload, 1)
        var w = (bits & 0x3FFF) + 1
        var h = ((bits >> 14) & 0x3FFF) + 1
        return SIMD[DType.uint32, 2](w, h)
    if chunk == "VP8X":
        if len(payload) < 10:
            raise Error("SVG embedded WebP VP8X header is truncated")
        var w = (UInt32(payload[4]) | (UInt32(payload[5]) << 8) | (UInt32(payload[6]) << 16)) + 1
        var h = (UInt32(payload[7]) | (UInt32(payload[8]) << 8) | (UInt32(payload[9]) << 16)) + 1
        return SIMD[DType.uint32, 2](w, h)
    raise Error("SVG embedded WebP chunk is unsupported")


def _b64_val(b: UInt8) raises -> UInt8:
    if 65 <= b <= 90:
        return b - 65
    if 97 <= b <= 122:
        return b - 97 + 26
    if 48 <= b <= 57:
        return b - 48 + 52
    if b == 43 or b == 45:
        return 62
    if b == 47 or b == 95:
        return 63
    raise Error("SVG: malformed base64 data URL")


def decode_base64_bounded(input: String, max_bytes: Int) raises -> List[UInt8]:
    """Base64 decode with the Rust quirks: whitespace skipped, '=' padding counted per group."""
    var out = List[UInt8]()
    var buf = List[UInt8]()
    buf.append(0)
    buf.append(0)
    buf.append(0)
    buf.append(0)
    var n = 0
    var pad = 0
    for b in input.as_bytes():
        if b == 32 or b == 9 or b == 10 or b == 12 or b == 13:
            continue
        if b == 61:
            pad += 1
            buf[n] = 0
            n += 1
        else:
            if pad > 0:
                raise Error("SVG: malformed base64 data URL")
            buf[n] = _b64_val(b)
            n += 1
        if n == 4:
            var emit = 3 - pad
            if emit < 0:
                emit = 0
            if len(out) + emit > max_bytes:
                raise Error("SVG is too large")
            var v = (UInt32(buf[0]) << 18) | (UInt32(buf[1]) << 12) | (UInt32(buf[2]) << 6) | UInt32(buf[3])
            if emit >= 1:
                out.append(UInt8((v >> 16) & 0xFF))
            if emit >= 2:
                out.append(UInt8((v >> 8) & 0xFF))
            if emit >= 3:
                out.append(UInt8(v & 0xFF))
            n = 0
            pad = 0
    if n >= 2:
        var v = (UInt32(buf[0]) << 18) | (UInt32(buf[1]) << 12) | (UInt32(buf[2]) << 6)
        var emit = 1 if n == 2 else 2
        if len(out) + emit > max_bytes:
            raise Error("SVG is too large")
        out.append(UInt8((v >> 16) & 0xFF))
        if emit >= 2:
            out.append(UInt8((v >> 8) & 0xFF))
    return out^


def _hex(c: UInt8) -> Int:
    if 48 <= c <= 57:
        return Int(c) - 48
    if 97 <= c <= 102:
        return Int(c) - 97 + 10
    if 65 <= c <= 70:
        return Int(c) - 65 + 10
    return -1


def decode_percent_bounded(input: String, max_bytes: Int) raises -> List[UInt8]:
    var bytes = input.as_bytes()
    var n = len(bytes)
    var out = List[UInt8]()
    var i = 0
    while i < n:
        if len(out) >= max_bytes:
            raise Error("SVG is too large")
        if bytes[i] == 37 and i + 2 < n and _hex(bytes[i + 1]) >= 0 and _hex(bytes[i + 2]) >= 0:
            out.append(UInt8((_hex(bytes[i + 1]) << 4) | _hex(bytes[i + 2])))
            i += 3
        else:
            out.append(bytes[i])
            i += 1
    return out^
