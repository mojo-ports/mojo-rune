# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-jpeg/tests/conformance.rs, tests/regressions.rs, src/decode_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared stream builders for the ported tests (segment writers, bit writer, sequential JPEG builder)."""

from rune_jpeg.color import OutputFormat
from rune_jpeg.decode import DecodeOptions, decode, decode_info
from rune_jpeg.error import DecodeLimits
from rune_jpeg.idct import zz


def push_u16(mut out: List[UInt8], v: Int):
    out.append(UInt8((v >> 8) & 0xFF))
    out.append(UInt8(v & 0xFF))


def push_seg(mut out: List[UInt8], marker: Int, payload: List[UInt8]):
    out.append(0xFF)
    out.append(UInt8(marker))
    push_u16(out, len(payload) + 2)
    out.extend(payload.copy())


def push_dqt8(mut out: List[UInt8], id: Int, q_val: Int):
    var p: List[UInt8] = [UInt8(id)]
    for _ in range(64):
        p.append(UInt8(q_val))
    push_seg(out, 0xDB, p)


def push_dht(mut out: List[UInt8], class_id: Int, bits: List[UInt8], vals: List[UInt8]):
    var p: List[UInt8] = [UInt8(class_id)]
    p.extend(bits.copy())
    p.extend(vals.copy())
    push_seg(out, 0xC4, p)


def push_sof(mut out: List[UInt8], marker: Int, w: Int, h: Int, comps: List[List[Int]]):
    var p: List[UInt8] = [8]
    push_u16(p, h)
    push_u16(p, w)
    p.append(UInt8(len(comps)))
    for c in comps:
        p.append(UInt8(c[0]))
        p.append(UInt8((c[1] << 4) | c[2]))
        p.append(UInt8(c[3]))
    push_seg(out, marker, p)


def push_sos(mut out: List[UInt8], comps: List[List[Int]], ss: Int, se: Int, ah: Int, al: Int):
    var p: List[UInt8] = [UInt8(len(comps))]
    for c in comps:
        p.append(UInt8(c[0]))
        p.append(UInt8(c[1]))
    p.append(UInt8(ss))
    p.append(UInt8(se))
    p.append(UInt8((ah << 4) | al))
    push_seg(out, 0xDA, p)


def dc12_bits() -> List[UInt8]:
    return [0, 0, 0, 12, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]


def dc12_vals() -> List[UInt8]:
    var v = List[UInt8]()
    for i in range(12):
        v.append(UInt8(i))
    return v^


def ac256_bits() -> List[UInt8]:
    return [0, 0, 0, 0, 0, 0, 0, 255, 1, 0, 0, 0, 0, 0, 0, 0]


def ac256_vals() -> List[UInt8]:
    var v = List[UInt8]()
    for i in range(256):
        v.append(UInt8(i))
    return v^


def push_std_tables(mut out: List[UInt8]):
    push_dht(out, 0x00, dc12_bits(), dc12_vals())
    push_dht(out, 0x10, ac256_bits(), ac256_vals())


struct BitWriter(Copyable):
    var buf: List[UInt8]
    var acc: UInt64
    var bits: Int

    def __init__(out self):
        self.buf = List[UInt8]()
        self.acc = 0
        self.bits = 0

    def put(mut self, val: Int, n: Int):
        if n == 0:
            return
        self.acc = (self.acc << UInt64(n)) | UInt64(val & ((1 << n) - 1))
        self.bits += n
        while self.bits >= 8:
            self.bits -= 8
            var b = UInt8((self.acc >> UInt64(self.bits)) & 0xFF)
            self.buf.append(b)
            if b == 0xFF:
                self.buf.append(0)
        self.acc &= (UInt64(1) << UInt64(self.bits)) - 1

    def put_ac(mut self, sym: Int):
        if sym < 255:
            self.put(sym, 8)
        else:
            self.put(0x1FE, 9)

    def put_dc_diff(mut self, diff: Int):
        if diff == 0:
            self.put(0, 4)
            return
        var a = abs(diff)
        var cat = 0
        var t = a
        while t > 0:
            cat += 1
            t >>= 1
        var b = a if diff > 0 else ((1 << cat) - 1) - a
        self.put(cat, 4)
        self.put(b, cat)

    def put_dc_only(mut self, dc: Int, mut pred: Int):
        self.put_dc_diff(dc - pred)
        pred = dc
        self.put_ac(0x00)

    def finish(mut self) -> List[UInt8]:
        if self.bits > 0:
            var pad = 8 - self.bits
            self.put((1 << pad) - 1, pad)
        return self.buf.copy()


def soi() -> List[UInt8]:
    return [0xFF, 0xD8]


def eoi(mut s: List[UInt8]):
    s.append(0xFF)
    s.append(0xD9)


def info_result(data: List[UInt8], lim: DecodeLimits) -> String:
    try:
        _ = decode_info(data, lim)
        return "ok"
    except e:
        return String(e)


def raw_result(data: List[UInt8], lim: DecodeLimits) -> String:
    try:
        _ = decode(data, DecodeOptions.new(lim), OutputFormat.Raw)
        return "ok"
    except e:
        return String(e)


def rgba_result(data: List[UInt8], lim: DecodeLimits) -> String:
    try:
        _ = decode(data, DecodeOptions.new(lim), OutputFormat.Rgba8)
        return "ok"
    except e:
        return String(e)


def gray_comps() -> List[List[Int]]:
    return [[1, 1, 1, 0]]


def rgb_comps() -> List[List[Int]]:
    return [[1, 1, 1, 0], [2, 1, 1, 0], [3, 1, 1, 0]]


def valid_gray_8x8() -> List[UInt8]:
    var s = soi()
    push_dqt8(s, 0, 1)
    push_sof(s, 0xC0, 8, 8, gray_comps())
    push_std_tables(s)
    push_sos(s, [[1, 0x00]], 0, 63, 0, 0)
    var bw = BitWriter()
    var pred = 0
    bw.put_dc_only(0, pred)
    s.extend(bw.finish())
    eoi(s)
    return s^



def cat_bits(v: Int) -> Tuple[Int, Int]:
    if v == 0:
        return (0, 0)
    var a = abs(v)
    var cat = 0
    var t = a
    while t > 0:
        cat += 1
        t >>= 1
    var b = a if v > 0 else ((1 << cat) - 1) - a
    return (cat, b)


def put_seq_block(mut bw: BitWriter, block_nat: List[Int16], mut prev_dc: Int):
    var dc = Int(block_nat[0])
    bw.put_dc_diff(dc - prev_dc)
    prev_dc = dc
    var run = 0
    for k in range(1, 64):
        var v = Int(block_nat[zz(k)])
        if v == 0:
            run += 1
            continue
        while run >= 16:
            bw.put_ac(0xF0)
            run -= 16
        var cb = cat_bits(v)
        bw.put_ac((run << 4) | cb[0])
        bw.put(cb[1], cb[0])
        run = 0
    if run > 0:
        bw.put_ac(0x00)


def push_marker_raw(mut bw: BitWriter, marker: Int):
    if bw.bits > 0:
        var pad = 8 - bw.bits
        bw.put((1 << pad) - 1, pad)
    bw.buf.append(0xFF)
    bw.buf.append(UInt8(marker))


def make_dc_block(s: Int) -> List[Int16]:
    var b = List[Int16](length=64, fill=0)
    b[0] = Int16((s - 128) * 8)
    return b^


def zero_blocks(n: Int) -> List[List[Int16]]:
    var v = List[List[Int16]]()
    for _ in range(n):
        v.append(List[Int16](length=64, fill=0))
    return v^


def dc_blocks(s: Int, n: Int) -> List[List[Int16]]:
    var v = List[List[Int16]]()
    for _ in range(n):
        v.append(make_dc_block(s))
    return v^


def push_dqt16(mut out: List[UInt8], id: Int, q_natural: List[Int]):
    var p: List[UInt8] = [UInt8(0x10 | id)]
    for k in range(64):
        push_u16(p, q_natural[zz(k)])
    push_seg(out, 0xDB, p)


def push_dri(mut out: List[UInt8], interval: Int):
    var p = List[UInt8]()
    push_u16(p, interval)
    push_seg(out, 0xDD, p)


def bytes_of(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def push_app0_jfif(mut out: List[UInt8], units: Int, xd: Int, yd: Int):
    var p = bytes_of("JFIF\0")
    p.extend([1, 2, UInt8(units)])
    push_u16(p, xd)
    push_u16(p, yd)
    p.extend([0, 0])
    push_seg(out, 0xE0, p)


def push_app14_adobe(mut out: List[UInt8], transform: Int):
    var p = bytes_of("Adobe")
    p.extend([0, 100, 0, 0, 0, 0, UInt8(transform)])
    push_seg(out, 0xEE, p)


def build_seq_jpeg(
    sof_marker: Int,
    w: Int,
    h: Int,
    comps: List[List[Int]],
    q1: Int,
    blocks: List[List[List[Int16]]],
    interleaved: Bool,
    dri: Int,
    extra_prefix: List[UInt8],
) -> List[UInt8]:
    """Builds a baseline/extended sequential JPEG from per-component padded block grids."""
    var out: List[UInt8] = [0xFF, 0xD8]
    out.extend(extra_prefix.copy())
    push_dqt8(out, 0, q1)
    push_sof(out, sof_marker, w, h, comps.copy())
    push_dht(out, 0x00, dc12_bits(), dc12_vals())
    push_dht(out, 0x10, ac256_bits(), ac256_vals())
    if dri > 0:
        push_dri(out, dri)
    var max_h = 0
    var max_v = 0
    for c in comps:
        max_h = max(max_h, c[1])
        max_v = max(max_v, c[2])
    var mcus_x = (w + max_h * 8 - 1) // (max_h * 8)
    var mcus_y = (h + max_v * 8 - 1) // (max_v * 8)
    if interleaved:
        var scan_comps = List[List[Int]]()
        for c in comps:
            scan_comps.append([c[0], 0])
        push_sos(out, scan_comps, 0, 63, 0, 0)
        var bw = BitWriter()
        var preds = List[Int](length=len(comps), fill=0)
        var total = mcus_x * mcus_y
        var seen = 0
        var rst = 0
        for my in range(mcus_y):
            for mx in range(mcus_x):
                for ci in range(len(comps)):
                    var h_i = comps[ci][1]
                    var v_i = comps[ci][2]
                    var pbx = mcus_x * h_i
                    for vy in range(v_i):
                        for hx in range(h_i):
                            put_seq_block(bw, blocks[ci][(my * v_i + vy) * pbx + mx * h_i + hx], preds[ci])
                seen += 1
                if dri > 0 and seen < total and seen % dri == 0:
                    push_marker_raw(bw, 0xD0 | (rst & 7))
                    rst += 1
                    for i in range(len(preds)):
                        preds[i] = 0
        out.extend(bw.finish())
    else:
        for ci in range(len(comps)):
            push_sos(out, [[comps[ci][0], 0]], 0, 63, 0, 0)
            var bw = BitWriter()
            var pred = 0
            var h_i = comps[ci][1]
            var v_i = comps[ci][2]
            var pbx = mcus_x * h_i
            var cw = (w * h_i + max_h - 1) // max_h
            var ch = (h * v_i + max_v - 1) // max_v
            var bx_n = (cw + 7) // 8
            var by_n = (ch + 7) // 8
            for by in range(by_n):
                for bx in range(bx_n):
                    put_seq_block(bw, blocks[ci][by * pbx + bx], pred)
            out.extend(bw.finish())
    out.extend([0xFF, 0xD9])
    return out^


def inject_after_soi(jpg: List[UInt8], marker: Int, payload: List[UInt8]) -> List[UInt8]:
    var out: List[UInt8] = [jpg[0], jpg[1]]
    push_seg(out, marker, payload)
    for i in range(2, len(jpg)):
        out.append(jpg[i])
    return out^
