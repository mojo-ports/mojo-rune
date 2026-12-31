# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/from_url/bitmap.rs (header probe)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Conservative header-only opacity probe for `from_url` (part 73.6): `header_proven_opaque`.

Returns True only when the encoded header proves every pixel is fully opaque, without decoding pixels:
JPEG (`FF D8`); PNG with colour type 0, 2 or 3 reaching IDAT within 4096 chunks and with no tRNS;
WebP simple lossy `VP8 ` (valid keyframe), or a clean `VP8X` with no alpha/animation flag and no
ALPH/ANIM/ANMF/VP8L chunk; uncompressed BI_RGB BMP with bpp in {1, 4, 8, 24}. Everything else is False.

Deviation: the Rust `WebBitmap` (the RAII `ImageBitmap` handle, `wasm32-unknown-unknown` with the
`web-browser` feature) is not ported: it exists only for the web target and Mojo 1.3 has no wasm target.
The probe is pure and single-threaded, so no thread rule applies.
"""

comptime MAX_HEADER_CHUNKS: Int = 4096
comptime PNG_MAX_CHUNK_LEN: Int = 0x7FFF_FFFF


def _ascii(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for c in s.as_bytes():
        out.append(c)
    return out^


def _tag(s: String) -> Int:
    """Four ASCII bytes packed big-endian, so a fourcc compares as one Int."""
    var sb = s.as_bytes()
    return (Int(sb[0]) << 24) | (Int(sb[1]) << 16) | (Int(sb[2]) << 8) | Int(sb[3])


def _eq_at(b: List[UInt8], at: Int, expect: List[UInt8]) -> Bool:
    if at < 0 or at + len(expect) > len(b):
        return False
    for i in range(len(expect)):
        if b[at + i] != expect[i]:
            return False
    return True


def _be32(b: List[UInt8], at: Int) -> Int:
    return (Int(b[at]) << 24) | (Int(b[at + 1]) << 16) | (Int(b[at + 2]) << 8) | Int(b[at + 3])


def _le32(b: List[UInt8], at: Int) -> Int:
    return Int(b[at]) | (Int(b[at + 1]) << 8) | (Int(b[at + 2]) << 16) | (Int(b[at + 3]) << 24)


def _le16(b: List[UInt8], at: Int) -> Int:
    return Int(b[at]) | (Int(b[at + 1]) << 8)


def _png_proven_opaque(b: List[UInt8]) -> Bool:
    var offset = 8
    for chunk_idx in range(MAX_HEADER_CHUNKS):
        var data_start = offset + 8
        if data_start > len(b):
            return False
        var length = _be32(b, offset)
        if length > PNG_MAX_CHUNK_LEN:
            return False
        var kind = _be32(b, offset + 4)
        var data_end = data_start + length
        var next = data_end + 4
        if next > len(b):
            return False
        if chunk_idx == 0:
            if kind != _tag("IHDR") or length != 13:
                return False
            var color_type = Int(b[data_start + 9])
            if color_type != 0 and color_type != 2 and color_type != 3:
                return False
        elif kind == _tag("IHDR") or kind == _tag("tRNS") or kind == _tag("IEND"):
            return False
        elif kind == _tag("IDAT"):
            return True
        offset = next
    return False


@fieldwise_init
struct _RiffChunk(Copyable, ImplicitlyCopyable):
    var tag: Int
    var start: Int
    var end: Int
    var next: Int


def _read_riff_chunk(b: List[UInt8], pos: Int, limit: Int) -> Optional[_RiffChunk]:
    """Rust `read_strict_riff_chunk`: a chunk must fit below `limit`, odd payloads are padded."""
    var data_start = pos + 8
    if data_start > limit:
        return Optional[_RiffChunk]()
    var tag = _be32(b, pos)
    var length = _le32(b, pos + 4)
    var padded = length + (length & 1)
    var data_end = data_start + length
    var next = data_start + padded
    if next > limit:
        return Optional[_RiffChunk]()
    return Optional[_RiffChunk](_RiffChunk(tag, data_start, data_end, next))


def _vp8_valid_keyframe(b: List[UInt8], start: Int, end: Int) -> Bool:
    if end - start < 10:
        return False
    return (Int(b[start]) & 1) == 0 and b[start + 3] == 0x9D and b[start + 4] == 0x01 and b[start + 5] == 0x2A


def _webp_proven_opaque(b: List[UInt8]) -> Bool:
    var riff_end = _le32(b, 4) + 8
    if riff_end < 12 or riff_end != len(b):
        return False
    var first_opt = _read_riff_chunk(b, 12, riff_end)
    if not first_opt:
        return False
    var first = first_opt.value()
    if first.tag == _tag("VP8 "):
        return first.next == riff_end and _vp8_valid_keyframe(b, first.start, first.end)
    if first.tag != _tag("VP8X"):
        return False
    if first.end - first.start != 10:
        return False
    var flags = Int(b[first.start])
    # Bit 4 (0x10): Alpha, bit 1 (0x02): Animation.
    if (flags & 0x12) != 0:
        return False
    var has_vp8 = False
    var pos = first.next
    var chunks = 0
    while pos < riff_end:
        if chunks >= MAX_HEADER_CHUNKS:
            return False
        chunks += 1
        var c_opt = _read_riff_chunk(b, pos, riff_end)
        if not c_opt:
            return False
        var c = c_opt.value()
        if c.tag == _tag("ALPH") or c.tag == _tag("ANIM") or c.tag == _tag("ANMF"):
            return False
        if c.tag == _tag("VP8L") or c.tag == _tag("VP8X"):
            return False
        if c.tag == _tag("VP8 "):
            if not _vp8_valid_keyframe(b, c.start, c.end):
                return False
            has_vp8 = True
        pos = c.next
    return pos == riff_end and has_vp8


def _bmp_proven_opaque(b: List[UInt8]) -> Bool:
    if len(b) < 54:
        return False
    var dib_size = _le32(b, 14)
    if dib_size < 40:
        return False
    if 14 + dib_size > len(b):
        return False
    var bpp = _le16(b, 28)
    var compression = _le32(b, 30)
    return compression == 0 and (bpp == 1 or bpp == 4 or bpp == 8 or bpp == 24)


def header_proven_opaque(b: List[UInt8]) -> Bool:
    """Rust `header_proven_opaque`: True only when the header proves full opacity."""
    if len(b) >= 2 and b[0] == 0xFF and b[1] == 0xD8:
        return True
    if _eq_at(b, 0, [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]):
        return _png_proven_opaque(b)
    if len(b) >= 12 and _eq_at(b, 0, _ascii("RIFF")) and _eq_at(b, 8, _ascii("WEBP")):
        return _webp_proven_opaque(b)
    if _eq_at(b, 0, _ascii("BM")):
        return _bmp_proven_opaque(b)
    return False
