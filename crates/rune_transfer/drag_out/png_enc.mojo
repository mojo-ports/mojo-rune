# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-transfer/src/drag_out/png_enc.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RGBA8 PNG encoding with both the stored fallback and the default Rune codec path.

`encode_png_stored` is the dependency-free uncompressed deflate writer. Upstream's default
`rune-transfer` feature enables `png`, so `encode_png` uses `rune_codecs` with the same adaptive
filtering, compression level and sRGB chunk as Rust.

Dimensions above 2^30 are rejected: the RGBA length check would already fail for any buffer a
Mojo `List` can hold, and the bound keeps `width * height * 4` from overflowing `Int`.
"""

from rune_codecs.codecs_png_encode import EncodeOptions, encode_rgba8_with_options
from rune_codecs.codecs_png_types import SrgbIntent

comptime MAX_DIM: Int = 1 << 30
comptime ADLER_MOD: UInt32 = 65521


def crc32(data: List[UInt8]) -> UInt32:
    """CRC-32 (IEEE, reflected, polynomial 0xedb88320) over `data`."""
    var crc = UInt32(0xFFFFFFFF)
    for i in range(len(data)):
        crc = _crc_step(crc, data[i])
    return ~crc


def _crc_step(crc: UInt32, b: UInt8) -> UInt32:
    var c = (crc ^ UInt32(b)) & 0xFF
    for _ in range(8):
        if c & 1 != 0:
            c = (c >> 1) ^ 0xEDB88320
        else:
            c = c >> 1
    return (crc >> 8) ^ c


def adler32(data: List[UInt8]) -> UInt32:
    """Adler-32 checksum (RFC 1950 section 8.2)."""
    var s1: UInt32 = 1
    var s2: UInt32 = 0
    for i in range(len(data)):
        s1 = (s1 + UInt32(data[i])) % ADLER_MOD
        s2 = (s2 + s1) % ADLER_MOD
    return (s2 << 16) | s1


def _push_be32(mut out: List[UInt8], v: UInt32):
    out.append(UInt8((v >> 24) & 0xFF))
    out.append(UInt8((v >> 16) & 0xFF))
    out.append(UInt8((v >> 8) & 0xFF))
    out.append(UInt8(v & 0xFF))


def _push_chunk(mut out: List[UInt8], kind: String, data: List[UInt8]):
    _push_be32(out, UInt32(len(data)))
    var body = List[UInt8]()
    body.extend(kind.as_bytes())
    body.extend(data.copy())
    out.extend(body.copy())
    _push_be32(out, crc32(body))


def encode_png_stored(width: Int, height: Int, rgba: List[UInt8]) -> Optional[List[UInt8]]:
    """Encodes straight-alpha RGBA8 pixels as a PNG. None if the sizes disagree or are invalid."""
    if width <= 0 or height <= 0 or width > MAX_DIM or height > MAX_DIM:
        return None
    var row_bytes = width * 4
    if len(rgba) != row_bytes * height:
        return None

    # Filtered scanlines: each row is a filter byte (0 = None) followed by its pixels.
    var filtered = List[UInt8](capacity=(row_bytes + 1) * height)
    for y in range(height):
        filtered.append(0)
        var start = y * row_bytes
        for k in range(row_bytes):
            filtered.append(rgba[start + k])

    # zlib stream: header, stored deflate blocks of at most 65535 bytes, Adler-32 trailer.
    var zlib = List[UInt8]()
    zlib.append(0x78)
    zlib.append(0x01)
    var off = 0
    var total = len(filtered)
    while off < total:
        var chunk = total - off
        if chunk > 65535:
            chunk = 65535
        var last: UInt8 = 1 if off + chunk == total else 0
        var n = UInt16(chunk)
        zlib.append(last)
        zlib.append(UInt8(n & 0xFF))
        zlib.append(UInt8(n >> 8))
        var nn = ~n
        zlib.append(UInt8(nn & 0xFF))
        zlib.append(UInt8(nn >> 8))
        for k in range(chunk):
            zlib.append(filtered[off + k])
        off += chunk
    _push_be32(zlib, adler32(filtered))

    var out = List[UInt8]()
    var sig: List[UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    out.extend(sig.copy())
    var ihdr = List[UInt8]()
    _push_be32(ihdr, UInt32(width))
    _push_be32(ihdr, UInt32(height))
    ihdr.append(8)  # bit depth
    ihdr.append(6)  # RGBA
    ihdr.append(0)  # compression
    ihdr.append(0)  # filter
    ihdr.append(0)  # interlace
    _push_chunk(out, "IHDR", ihdr)
    var srgb = List[UInt8]()
    srgb.append(0)  # Perceptual
    _push_chunk(out, "sRGB", srgb)
    _push_chunk(out, "IDAT", zlib)
    _push_chunk(out, "IEND", List[UInt8]())
    return out^


def encode_png(width: Int, height: Int, rgba: List[UInt8]) -> Optional[List[UInt8]]:
    """Encodes RGBA8 pixels with Rune's default PNG codec and sRGB Perceptual metadata.

    None if dimensions are zero, the byte count disagrees, or the codec rejects the image.
    """
    if width <= 0 or height <= 0:
        return None
    # Check the product by division first, so large dimensions cannot overflow Int.
    var byte_len = len(rgba)
    if width > byte_len // 4:
        return None
    var row_bytes = width * 4
    if height > byte_len // row_bytes or row_bytes * height != byte_len:
        return None
    var options = EncodeOptions()
    options.srgb = Optional[SrgbIntent](SrgbIntent.Perceptual)
    try:
        return Optional[List[UInt8]](encode_rgba8_with_options(width, height, rgba, options))
    except:
        return None
