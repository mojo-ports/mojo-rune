# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cpu-boot (output side; PNG encoder is new)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""A dependency-free PNG encoder: 8-bit RGBA, filter 0, zlib with stored (uncompressed) deflate
blocks, CRC32 and Adler32 computed here. New code (upstream uses rune-image / rune-deflate)."""


def crc32_table() -> List[UInt32]:
    var table = List[UInt32](length=256, fill=0)
    for n in range(256):
        var c = UInt32(n)
        for _ in range(8):
            if (c & 1) != 0:
                c = 0xEDB88320 ^ (c >> 1)
            else:
                c = c >> 1
        table[n] = c
    return table^


def crc32_update(crc: UInt32, data: List[UInt8], table: List[UInt32]) -> UInt32:
    """Running CRC-32 (IEEE) over `data`; start from `0xFFFFFFFF` and xor the end with it."""
    var c = crc
    for k in range(len(data)):
        c = table[Int((c ^ UInt32(data[k])) & 0xFF)] ^ (c >> 8)
    return c


def crc32(data: List[UInt8]) -> UInt32:
    return crc32_update(0xFFFFFFFF, data, crc32_table()) ^ 0xFFFFFFFF


def adler32(data: List[UInt8]) -> UInt32:
    var a = UInt32(1)
    var b = UInt32(0)
    for k in range(len(data)):
        a = (a + UInt32(data[k])) % 65521
        b = (b + a) % 65521
    return (b << 16) | a


def _push_be32(mut out: List[UInt8], v: UInt32):
    out.append(UInt8((v >> 24) & 0xFF))
    out.append(UInt8((v >> 16) & 0xFF))
    out.append(UInt8((v >> 8) & 0xFF))
    out.append(UInt8(v & 0xFF))


def _chunk(mut out: List[UInt8], kind: String, data: List[UInt8], table: List[UInt32]):
    _push_be32(out, UInt32(len(data)))
    var body = List[UInt8]()
    for b in kind.as_bytes():
        body.append(b)
    for k in range(len(data)):
        body.append(data[k])
    for k in range(len(body)):
        out.append(body[k])
    _push_be32(out, crc32_update(0xFFFFFFFF, body, table) ^ 0xFFFFFFFF)


def zlib_stored(raw: List[UInt8]) -> List[UInt8]:
    """zlib stream (RFC 1950) holding `raw` in stored deflate blocks of at most 65535 bytes."""
    var out = List[UInt8]()
    out.append(0x78)
    out.append(0x01)
    var n = len(raw)
    var pos = 0
    if n == 0:
        out.append(1)
        out.append(0)
        out.append(0)
        out.append(0xFF)
        out.append(0xFF)
    while pos < n:
        var take = min(65535, n - pos)
        var last = pos + take >= n
        out.append(UInt8(1) if last else UInt8(0))
        out.append(UInt8(take & 0xFF))
        out.append(UInt8((take >> 8) & 0xFF))
        out.append(UInt8((~take) & 0xFF))
        out.append(UInt8(((~take) >> 8) & 0xFF))
        for k in range(pos, pos + take):
            out.append(raw[k])
        pos += take
    _push_be32(out, adler32(raw))
    return out^


def encode_png_rgba(rgba: List[UInt8], width: Int, height: Int) -> List[UInt8]:
    """Encodes tightly packed R, G, B, A bytes (row 0 at the top) as a PNG file's bytes."""
    var table = crc32_table()
    var out = List[UInt8]()
    var sig: List[UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    for b in sig:
        out.append(b)
    var ihdr = List[UInt8]()
    _push_be32(ihdr, UInt32(width))
    _push_be32(ihdr, UInt32(height))
    ihdr.append(8)  # bit depth
    ihdr.append(6)  # colour type: RGBA
    ihdr.append(0)  # deflate
    ihdr.append(0)  # filter method 0
    ihdr.append(0)  # no interlace
    _chunk(out, "IHDR", ihdr, table)
    var raw = List[UInt8](capacity=(width * 4 + 1) * height)
    for y in range(height):
        raw.append(0)  # filter type: none
        for k in range(width * 4):
            raw.append(rgba[y * width * 4 + k])
    _chunk(out, "IDAT", zlib_stored(raw), table)
    _chunk(out, "IEND", List[UInt8](), table)
    return out^


def bgra_to_rgba(bgra: List[UInt8]) -> List[UInt8]:
    var out = List[UInt8](length=len(bgra), fill=0)
    for k in range(len(bgra) // 4):
        out[k * 4] = bgra[k * 4 + 2]
        out[k * 4 + 1] = bgra[k * 4 + 1]
        out[k * 4 + 2] = bgra[k * 4]
        out[k * 4 + 3] = bgra[k * 4 + 3]
    return out^


def write_bytes(path: String, data: List[UInt8]) raises:
    with open(path, "w") as f:
        f.write_bytes(data)


def write_png_bgra(path: String, bgra: List[UInt8], width: Int, height: Int) raises:
    """Writes a premultiplied Bgra8 buffer as a PNG. The alpha is kept as premultiplied bytes
    un-premultiplied for display (straight alpha in the file)."""
    var rgba = bgra_to_rgba(bgra)
    for k in range(len(rgba) // 4):
        var a = Int(rgba[k * 4 + 3])
        if a != 0 and a != 255:
            for c in range(3):
                rgba[k * 4 + c] = UInt8(min((Int(rgba[k * 4 + c]) * 255 + a // 2) // a, 255))
    write_bytes(path, encode_png_rgba(rgba, width, height))
