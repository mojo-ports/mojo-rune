# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/header/ktx2_probe.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded 80-byte KTX2 header sniffing and dimension validation (no pixel levels are touched).

`probe_raster` validates KTX2 headers even though KTX2 decoding (`ktx2/`, step 73) is not ported.
"""

from rune_image.lib import ImageError, MAX_SIDE
from rune_image.limits import ImageLimits
from rune_image.header.common import le_u32

comptime HEADER_BYTES: Int = 80
comptime MAX_METADATA_BYTES: Int = 1024 * 1024


def ktx2_identifier() -> List[UInt8]:
    """12-byte KTX2 file identifier (`«KTX 20»\\r\\n\\x1A\\n`)."""
    var id: List[UInt8] = [0xAB, 0x4B, 0x54, 0x58, 0x20, 0x32, 0x30, 0xBB, 0x0D, 0x0A, 0x1A, 0x0A]
    return id^


def is_ktx2(bytes: List[UInt8]) -> Bool:
    """Rust `is_ktx2`: `bytes` starts with the file identifier."""
    if len(bytes) < 12:
        return False
    var id = ktx2_identifier()
    for i in range(12):
        if bytes[i] != id[i]:
            return False
    return True


@fieldwise_init
struct RawKtx2Header(Copyable, ImplicitlyCopyable):
    """Validated raw fields of an 80-byte KTX2 header (Rust `RawKtx2Header`)."""

    var vk_format: Int
    var width: Int
    var height: Int
    var level_count: Int
    var supercompression: Int
    var dfd_offset: Int
    var dfd_length: Int
    var kvd_offset: Int
    var kvd_length: Int


def _is_supported_vk_format(vk_format: Int) -> Bool:
    return vk_format == 145 or vk_format == 146 or (vk_format >= 157 and vk_format <= 184)


def _field(hdr: List[UInt8], off: Int) -> Int:
    var v = le_u32(hdr, off)
    return v.value() if v else 0


def _bit_length(v: Int) -> Int:
    """Rust `32 - v.leading_zeros()` for a u32 value."""
    var n = 0
    var x = v
    while x > 0:
        n += 1
        x = x // 2
    return n


def parse_raw_header(hdr: List[UInt8]) raises -> RawKtx2Header:
    """Rust `parse_raw_header`: validates an 80-byte header without allocating."""
    if len(hdr) != HEADER_BYTES or not is_ktx2(hdr):
        raise Error("ImageError(\"invalid KTX2 identifier\")")
    var vk_format = _field(hdr, 12)
    if not _is_supported_vk_format(vk_format):
        raise Error("ImageError(\"unsupported KTX2 vkFormat " + String(vk_format) + " (expected ASTC LDR or BC7)\")")
    var type_size = _field(hdr, 16)
    if type_size != 1:
        raise Error("ImageError(\"invalid KTX2 typeSize " + String(type_size) + " for block format\")")
    var width = _field(hdr, 20)
    var height = _field(hdr, 24)
    var depth = _field(hdr, 28)
    var layers = _field(hdr, 32)
    var faces = _field(hdr, 36)
    var level_count_raw = _field(hdr, 40)
    var supercompression = _field(hdr, 44)
    var dfd_offset = _field(hdr, 48)
    var dfd_length = _field(hdr, 52)
    var kvd_offset = _field(hdr, 56)
    var kvd_length = _field(hdr, 60)
    if width == 0 or height == 0:
        raise Error("ImageError(\"KTX2 image has zero dimension\")")
    if depth != 0 or layers != 0 or faces != 1:
        raise Error("ImageError(\"unsupported KTX2 dimensionality (depth=" + String(depth) + ", layers=" + String(layers) + ", faces=" + String(faces) + "; 2D single-face only)\")")
    if supercompression != 0 and supercompression != 2:
        raise Error("ImageError(\"unsupported KTX2 supercompressionScheme " + String(supercompression) + " (expected 0=none or 2=zstd)\")")
    var level_count = 1 if level_count_raw == 0 else level_count_raw
    var max_mips = _bit_length(max(width, height))
    if level_count > max_mips:
        raise Error("ImageError(\"KTX2 levelCount " + String(level_count) + " exceeds maximum " + String(max_mips) + " for " + String(width) + "x" + String(height) + "\")")
    if dfd_length > MAX_METADATA_BYTES or kvd_length > MAX_METADATA_BYTES:
        raise Error("ImageError(\"KTX2 metadata section exceeds size limit\")")
    return RawKtx2Header(vk_format, width, height, level_count, supercompression, dfd_offset, dfd_length, kvd_offset, kvd_length)


def probe_ktx2_dimensions(bytes: List[UInt8], limits: ImageLimits) raises -> Tuple[Int, Int]:
    """Rust `probe_ktx2_dimensions`: header of `bytes` checked against `limits`."""
    if len(bytes) < HEADER_BYTES:
        raise Error("ImageError(\"truncated KTX2 header\")")
    var hdr = List[UInt8](capacity=HEADER_BYTES)
    for i in range(HEADER_BYTES):
        hdr.append(bytes[i])
    var h = parse_raw_header(hdr)
    var max_side = limits.max_side if limits.max_side < MAX_SIDE else MAX_SIDE
    if h.width > max_side or h.height > max_side or h.width * h.height > limits.max_pixels:
        raise Error("ImageError(\"image exceeds pixel budget\")")
    return (h.width, h.height)
