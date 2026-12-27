# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-webp/tests/conformance.rs (test helpers)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared helpers for the ported conformance/regression/unit tests: BitWriter, RIFF builders, assertions."""

from std.testing import assert_equal, assert_true
from rune_webp.webp import decode_info, decode_rgba8
from rune_webp.webp_error import DecodeLimits


def bs(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def u8s(v: List[Int]) -> List[UInt8]:
    var out = List[UInt8]()
    for x in v:
        out.append(UInt8(x & 0xFF))
    return out^


def repeat_px(px: List[Int], n: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for _ in range(n):
        for x in px:
            out.append(UInt8(x & 0xFF))
    return out^


def le32(v: Int) -> List[UInt8]:
    return [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)]


def extend(mut a: List[UInt8], b: List[UInt8]):
    for x in b:
        a.append(x)


def slice_of(a: List[UInt8], start: Int, end: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(start, end):
        out.append(a[i])
    return out^


@fieldwise_init
struct Ch(Copyable):
    var cc: String
    var data: List[UInt8]


def push_chunk(mut dst: List[UInt8], cc: String, payload: List[UInt8]):
    extend(dst, bs(cc))
    extend(dst, le32(len(payload)))
    extend(dst, payload)
    if len(payload) & 1 == 1:
        dst.append(0)


def wrap_riff(chunks: List[Ch]) -> List[UInt8]:
    var body = bs("WEBP")
    for c in chunks:
        push_chunk(body, c.cc, c.data)
    var out = bs("RIFF")
    extend(out, le32(len(body)))
    extend(out, body)
    return out^


def make_vp8x(flags: Int, w: Int, h: Int) -> List[UInt8]:
    var out = List[UInt8](length=10, fill=0)
    out[0] = UInt8(flags)
    var wm = w - 1
    var hm = h - 1
    for i in range(3):
        out[4 + i] = UInt8((wm >> (8 * i)) & 0xFF)
        out[7 + i] = UInt8((hm >> (8 * i)) & 0xFF)
    return out^


def make_anmf(
    x: Int, y: Int, w: Int, h: Int, dur: Int, blend_none: Bool, dispose_bg: Bool, subs: List[Ch]
) -> List[UInt8]:
    var out = List[UInt8]()
    for v in [x // 2, y // 2, w - 1, h - 1, dur]:
        for i in range(3):
            out.append(UInt8((v >> (8 * i)) & 0xFF))
    out.append(UInt8(((1 if blend_none else 0) << 1) | (1 if dispose_bg else 0)))
    for c in subs:
        push_chunk(out, c.cc, c.data)
    return out^


def make_vp8l_chunk(w: Int, h: Int, has_alpha: Bool, payload: List[UInt8]) -> List[UInt8]:
    var out: List[UInt8] = [0x2F]
    var bits = (w - 1) | ((h - 1) << 14) | ((1 if has_alpha else 0) << 28)
    extend(out, le32(bits))
    extend(out, payload)
    return out^


def rev8(v: Int) -> Int:
    var r = 0
    var c = v
    for _ in range(8):
        r = (r << 1) | (c & 1)
        c >>= 1
    return r


struct BitWriter(Copyable):
    var bytes: List[UInt8]
    var buf: UInt64
    var bits: Int

    def __init__(out self):
        self.bytes = List[UInt8]()
        self.buf = 0
        self.bits = 0

    def write(mut self, val: Int, n: Int):
        if n == 0:
            return
        self.buf |= (UInt64(val) & ((UInt64(1) << UInt64(n)) - 1)) << UInt64(self.bits)
        self.bits += n
        while self.bits >= 8:
            self.bytes.append(UInt8(self.buf & 0xFF))
            self.buf >>= 8
            self.bits -= 8

    def write_bit(mut self, b: Bool):
        self.write(1 if b else 0, 1)

    def write_rev(mut self, code: Int, nbits: Int):
        var r = 0
        var c = code
        for _ in range(nbits):
            r = (r << 1) | (c & 1)
            c >>= 1
        self.write(r, nbits)

    def write_simple_1(mut self, sym: Int):
        self.write_bit(True)
        self.write_bit(False)
        if sym <= 1:
            self.write_bit(False)
            self.write(sym, 1)
        else:
            self.write_bit(True)
            self.write(sym, 8)

    def write_simple_2(mut self, s0: Int, s1: Int):
        self.write_bit(True)
        self.write_bit(True)
        if s0 <= 1:
            self.write_bit(False)
            self.write(s0, 1)
        else:
            self.write_bit(True)
            self.write(s0, 8)
        self.write(s1, 8)

    def write_normal_flat_256(mut self, alphabet_size: Int):
        self.write_bit(False)
        self.write(12 - 4, 4)
        for i in range(12):
            self.write(1 if i == 11 else 0, 3)
        if alphabet_size == 256:
            self.write_bit(False)
        else:
            self.write_bit(True)
            self.write(3, 3)
            self.write(254, 8)

    def write_flat_group(mut self, green_size: Int):
        self.write_normal_flat_256(green_size)
        self.write_normal_flat_256(256)
        self.write_normal_flat_256(256)
        self.write_normal_flat_256(256)
        self.write_simple_1(0)

    def write_rev_u8(mut self, sym: Int):
        self.write(rev8(sym), 8)

    def write_uniform_normal(mut self, alphabet_size: Int, syms: List[Int]):
        var k = 0
        var n = len(syms)
        while (1 << k) < n:
            k += 1
        self.write_bit(False)
        self.write(7 - 4, 4)
        self.write(0, 3)
        self.write(2, 3)
        self.write(1, 3)
        for len_sym in range(1, 5):
            self.write(2 if len_sym == k else 0, 3)
        self.write_bit(False)
        var cur = 0
        for s in syms:
            self.write_cl_zeros(s - cur)
            self.write(0b01, 2)
            cur = s + 1
        self.write_cl_zeros(alphabet_size - cur)

    def write_cl_zeros(mut self, count_in: Int):
        var count = count_in
        while count >= 11:
            var run = count if count < 138 else 138
            self.write(0b11, 2)
            self.write(run - 11, 7)
            count -= run
        for _ in range(count):
            self.write(0, 1)

    def finish(mut self) -> List[UInt8]:
        if self.bits > 0:
            self.bytes.append(UInt8(self.buf & 0xFF))
        return self.bytes.copy()


def write_rgba_px(mut bw: BitWriter, px: List[UInt8], i: Int):
    bw.write_rev_u8(Int(px[i * 4 + 1]))
    bw.write_rev_u8(Int(px[i * 4]))
    bw.write_rev_u8(Int(px[i * 4 + 2]))
    bw.write_rev_u8(Int(px[i * 4 + 3]))


def encode_vp8l_solid_payload(r: Int, g: Int, b: Int, a: Int) -> List[UInt8]:
    var bw = BitWriter()
    bw.write_bit(False)
    bw.write_bit(False)
    bw.write_bit(False)
    bw.write_simple_1(g)
    bw.write_simple_1(r)
    bw.write_simple_1(b)
    bw.write_simple_1(a)
    bw.write_simple_1(0)
    return bw.finish()


def make_vp8l_flat_payload_from_rgba(rgba: List[UInt8]) -> List[UInt8]:
    var bw = BitWriter()
    bw.write_bit(False)
    bw.write_bit(False)
    bw.write_bit(False)
    bw.write_flat_group(280)
    for i in range(len(rgba) // 4):
        write_rgba_px(bw, rgba, i)
    return bw.finish()


def encode_vp8l_flat_rgba(w: Int, h: Int, rgba: List[UInt8]) -> List[UInt8]:
    var chunk = make_vp8l_chunk(w, h, True, make_vp8l_flat_payload_from_rgba(rgba))
    return wrap_riff([Ch("VP8L", chunk^)])


def write_subimage_single(mut bw: BitWriter, r: Int, g: Int, b: Int, a: Int):
    bw.write_bit(False)
    bw.write_simple_1(g)
    bw.write_simple_1(r)
    bw.write_simple_1(b)
    bw.write_simple_1(a)
    bw.write_simple_1(0)


def write_subimage_flat(mut bw: BitWriter, rgba: List[UInt8]):
    bw.write_bit(False)
    bw.write_flat_group(280)
    for i in range(len(rgba) // 4):
        write_rgba_px(bw, rgba, i)


def vp8_payload_of(riff: List[UInt8]) -> List[UInt8]:
    var n = Int(riff[16]) | (Int(riff[17]) << 8) | (Int(riff[18]) << 16) | (Int(riff[19]) << 24)
    return slice_of(riff, 20, 20 + n)


def dec_err(bytes: List[UInt8], limits: DecodeLimits) -> String:
    """Message of the error from decode_rgba8, or "OK"."""
    try:
        _ = decode_rgba8(bytes, limits)
    except e:
        return String(e)
    return String("OK")


def info_err(bytes: List[UInt8], limits: DecodeLimits) -> String:
    try:
        _ = decode_info(bytes, limits)
    except e:
        return String(e)
    return String("OK")
