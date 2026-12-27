# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-codecs/src/gif/{decode,lzw}_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared helpers for the GIF fast-path unit tests (LZW encoder, GIF builders, references)."""

from std.testing import assert_equal


def prng33(seed: UInt64, n: Int) -> List[UInt8]:
    var s = seed
    var out = List[UInt8](capacity=n)
    for _ in range(n):
        s = s * UInt64(6364136223846793005) + UInt64(1442695040888963407)
        out.append(UInt8((s >> 33) & 255))
    return out^


struct LsbWriter(Movable):
    var bytes: List[UInt8]
    var buf: Int
    var bits: Int

    def __init__(out self):
        self.bytes = List[UInt8]()
        self.buf = 0
        self.bits = 0

    def write(mut self, code: Int, width: Int):
        self.buf |= code << self.bits
        self.bits += width
        while self.bits >= 8:
            self.bytes.append(UInt8(self.buf & 0xFF))
            self.buf >>= 8
            self.bits -= 8

    def finish(mut self) -> List[UInt8]:
        if self.bits > 0:
            self.bytes.append(UInt8(self.buf & 0xFF))
            self.bits = 0
            self.buf = 0
        return self.bytes.copy()


def lzw_encode_gif(
    indices: List[UInt8],
    min_code_size: Int,
    emit_initial_clear: Bool,
    defer_clear: Bool,
    delayed_clear_after: Int,
    emit_eoi: Bool,
) -> List[UInt8]:
    """`delayed_clear_after < 0` is Rust's `None`."""
    var clear = 1 << min_code_size
    var eoi = clear + 1
    var code_size = min_code_size + 1
    var next_code = eoi + 1
    var dict = Dict[Int, Int]()
    var w = LsbWriter()
    if emit_initial_clear:
        w.write(clear, code_size)
    if len(indices) == 0:
        if emit_eoi:
            w.write(eoi, code_size)
        return w.finish()
    var prefix = Int(indices[0])
    var full_codes = 0
    var cleared_once = False
    for i in range(1, len(indices)):
        var k = Int(indices[i])
        var key = (prefix << 8) | k
        var hit = dict.get(key)
        if hit:
            prefix = hit.value()
        else:
            w.write(prefix, code_size)
            if next_code < 4096:
                dict[key] = next_code
                if next_code == (1 << code_size) and code_size < 12:
                    code_size += 1
                next_code += 1
            elif delayed_clear_after >= 0 and not cleared_once:
                full_codes += 1
                if full_codes >= delayed_clear_after:
                    w.write(clear, code_size)
                    dict.clear()
                    code_size = min_code_size + 1
                    next_code = eoi + 1
                    cleared_once = True
            elif not defer_clear:
                w.write(clear, code_size)
                dict.clear()
                code_size = min_code_size + 1
                next_code = eoi + 1
            prefix = k
    w.write(prefix, code_size)
    if emit_eoi:
        w.write(eoi, code_size)
    return w.finish()


def encode_raw_codes(min_code_size: Int, codes: List[Int]) -> List[UInt8]:
    var clear = 1 << min_code_size
    var eoi = clear + 1
    var cs = min_code_size + 1
    var nxt = eoi + 1
    var has_prev = False
    var w = LsbWriter()
    for i in range(len(codes)):
        var code = codes[i]
        w.write(code, cs)
        if code == clear:
            cs = min_code_size + 1
            nxt = eoi + 1
            has_prev = False
        elif code == eoi:
            break
        elif has_prev and nxt < 4096:
            nxt += 1
            if nxt == (1 << cs) and cs < 12:
                cs += 1
        else:
            has_prev = True
    return w.finish()


def push_sub_blocks_pattern(mut out: List[UInt8], data: List[UInt8], pattern: List[Int]):
    var i = 0
    var pi = 0
    while i < len(data):
        var step = min(max(pattern[pi % len(pattern)], 1), 255)
        pi += 1
        var end = min(i + step, len(data))
        out.append(UInt8(end - i))
        for j in range(i, end):
            out.append(data[j])
        i = end
    out.append(0)


def wrap_sub_blocks(data: List[UInt8], pattern: List[Int]) -> List[UInt8]:
    var out = List[UInt8]()
    push_sub_blocks_pattern(out, data, pattern)
    return out^


def interlace_indices(w: Int, h: Int, linear: List[UInt8]) -> List[UInt8]:
    var out = List[UInt8](capacity=len(linear))
    var starts = [0, 4, 2, 1]
    var steps = [8, 8, 4, 2]
    for k in range(4):
        var y = starts[k]
        while y < h:
            for x in range(w):
                out.append(linear[y * w + x])
            y += steps[k]
    return out^


def le16(mut out: List[UInt8], v: Int):
    out.append(UInt8(v & 255))
    out.append(UInt8((v >> 8) & 255))


def trailing_zeros(n: Int) -> Int:
    var c = 0
    var v = n
    while v > 0 and (v & 1) == 0:
        c += 1
        v >>= 1
    return c


def push_header(mut out: List[UInt8], w: Int, h: Int, gct: List[UInt8]):
    """`gct` is flat RGB."""
    for b in "GIF89a".as_bytes():
        out.append(b)
    le16(out, w)
    le16(out, h)
    var bits = trailing_zeros(len(gct) // 3) - 1
    out.append(UInt8(0x80 | bits))
    out.append(0)
    out.append(0)
    out.extend(gct.copy())


def push_gce(mut out: List[UInt8], dispose: Int, delay: Int, transparent: Int):
    var packed = (dispose << 2) | (1 if transparent >= 0 else 0)
    out.append(0x21)
    out.append(0xF9)
    out.append(0x04)
    out.append(UInt8(packed))
    le16(out, delay)
    out.append(UInt8(transparent if transparent >= 0 else 0))
    out.append(0)


def push_frame_pattern(
    mut out: List[UInt8],
    w: Int,
    h: Int,
    interlaced: Bool,
    lct: Optional[List[UInt8]],
    min_code_size: Int,
    encoded: List[UInt8],
    pattern: List[Int],
):
    out.append(0x2C)
    out.extend([UInt8(0), 0, 0, 0])
    le16(out, w)
    le16(out, h)
    var packed = 0x40 if interlaced else 0
    if lct:
        packed |= 0x80 | (trailing_zeros(len(lct.value()) // 3) - 1)
    out.append(UInt8(packed))
    if lct:
        out.extend(lct.value().copy())
    out.append(UInt8(min_code_size))
    push_sub_blocks_pattern(out, encoded, pattern)


def palette_256() -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(256):
        out.append(UInt8(i))
        out.append(UInt8((i * 37) & 255))
        out.append(UInt8(255 - i))
    return out^


def expand_rgba(indices: List[UInt8], pal: List[UInt8], transparent: Int) -> List[UInt8]:
    var out = List[UInt8](capacity=len(indices) * 4)
    var n = len(pal) // 3
    for k in range(len(indices)):
        var idx = Int(indices[k])
        if transparent == idx:
            out.extend([UInt8(0), 0, 0, 0])
        elif idx < n:
            out.extend([pal[idx * 3], pal[idx * 3 + 1], pal[idx * 3 + 2], UInt8(255)])
        else:
            out.extend([UInt8(0), 0, 0, 255])
    return out^


