# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-codecs/tests/*.rs (shared helpers)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Helpers shared by the codecs tests: chunk builders, PRNG bytes, Up-filter encoders, error text."""

from std.testing import assert_equal, assert_true

from rune_deflate.checksum import crc32
from rune_codecs.codecs_error import AlphaMode, DecodeLimits
from rune_codecs.codecs_png_decode import decode_premultiplied_rgba8, decode_rgb8, decode_rgba8
from rune_codecs.codecs_png_types import png_signature


def push_be32(mut out: List[UInt8], v: Int):
    out.append(UInt8((v >> 24) & 255))
    out.append(UInt8((v >> 16) & 255))
    out.append(UInt8((v >> 8) & 255))
    out.append(UInt8(v & 255))


def push_be16(mut out: List[UInt8], v: Int):
    out.append(UInt8((v >> 8) & 255))
    out.append(UInt8(v & 255))


def kind_bytes(kind: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in kind.as_bytes():
        out.append(b)
    return out^


def make_chunk(kind: String, data: List[UInt8]) -> List[UInt8]:
    var out = List[UInt8](capacity=len(data) + 12)
    push_be32(out, len(data))
    var body = kind_bytes(kind)
    body.extend(data.copy())
    out.extend(body.copy())
    push_be32(out, Int(crc32(body)))
    return out^


def ihdr_payload(w: Int, h: Int, depth: Int, ct: Int, interlace: Int) -> List[UInt8]:
    var d = List[UInt8]()
    push_be32(d, w)
    push_be32(d, h)
    d.append(UInt8(depth))
    d.append(UInt8(ct))
    d.append(0)
    d.append(0)
    d.append(UInt8(interlace))
    return d^


def fctl_payload(seq: Int, w: Int, h: Int, x: Int, y: Int) -> List[UInt8]:
    var d = List[UInt8]()
    push_be32(d, seq)
    push_be32(d, w)
    push_be32(d, h)
    push_be32(d, x)
    push_be32(d, y)
    push_be16(d, 10)
    push_be16(d, 100)
    d.append(0)
    d.append(0)
    return d^


def build_png(ihdr: List[UInt8], idats: List[List[UInt8]]) -> List[UInt8]:
    var out = png_signature()
    out.extend(make_chunk("IHDR", ihdr))
    for i in range(len(idats)):
        out.extend(make_chunk("IDAT", idats[i]))
    out.extend(make_chunk("IEND", List[UInt8]()))
    return out^


def be32_at(b: List[UInt8], pos: Int) -> Int:
    return (Int(b[pos]) << 24) | (Int(b[pos + 1]) << 16) | (Int(b[pos + 2]) << 8) | Int(b[pos + 3])


def slice_list(b: List[UInt8], start: Int, end: Int) -> List[UInt8]:
    var out = List[UInt8](capacity=end - start)
    for i in range(start, end):
        out.append(b[i])
    return out^


def split_idat(png: List[UInt8], chunk_size: Int) -> List[UInt8]:
    var out = png_signature()
    var pos = 8
    var idat = List[UInt8]()
    var tail = List[UInt8]()
    var in_idat = False
    while pos + 12 <= len(png):
        var ln = be32_at(png, pos)
        var is_idat = png[pos + 4] == 73 and png[pos + 5] == 68 and png[pos + 6] == 65 and png[pos + 7] == 84
        if is_idat:
            in_idat = True
            idat.extend(slice_list(png, pos + 8, pos + 8 + ln))
        elif in_idat:
            tail.extend(slice_list(png, pos, pos + 12 + ln))
        else:
            out.extend(slice_list(png, pos, pos + 12 + ln))
        pos += 12 + ln
    var step = chunk_size if chunk_size > 1 else 1
    var p = 0
    while p < len(idat):
        var e = p + step
        if e > len(idat):
            e = len(idat)
        out.extend(make_chunk("IDAT", slice_list(idat, p, e)))
        p = e
    out.extend(tail^)
    return out^


def prng_bytes(seed: UInt64, n: Int) -> List[UInt8]:
    var s = seed | 1
    var out = List[UInt8](capacity=n)
    for _ in range(n):
        s ^= s << 13
        s ^= s >> 7
        s ^= s << 17
        out.append(UInt8((s >> 56) & 255))
    return out^


def filter_up_rows(raw: List[UInt8], row_bytes: Int, h: Int) -> List[UInt8]:
    var out = List[UInt8](capacity=h * (row_bytes + 1))
    for y in range(h):
        out.append(2)
        for i in range(row_bytes):
            var c = raw[y * row_bytes + i]
            if y == 0:
                out.append(c)
            else:
                out.append(UInt8((Int(c) - Int(raw[(y - 1) * row_bytes + i])) & 255))
    return out^


def filter_adam7_up(raw: List[UInt8], w: Int, h: Int, bpp: Int) -> List[UInt8]:
    var x0 = [0, 4, 0, 2, 0, 1, 0]
    var y0 = [0, 0, 4, 0, 2, 0, 1]
    var dx = [8, 8, 4, 4, 2, 2, 1]
    var dy = [8, 8, 8, 4, 4, 2, 2]
    var out = List[UInt8]()
    for p in range(7):
        if w <= x0[p] or h <= y0[p]:
            continue
        var pw = (w - 1 - x0[p]) // dx[p] + 1
        var ph = (h - 1 - y0[p]) // dy[p] + 1
        var prb = pw * bpp
        var pass_buf = List[UInt8](capacity=ph * prb)
        for py in range(ph):
            var sy = y0[p] + py * dy[p]
            for px in range(pw):
                var sx = x0[p] + px * dx[p]
                var off = (sy * w + sx) * bpp
                for k in range(bpp):
                    pass_buf.append(raw[off + k])
        out.extend(filter_up_rows(pass_buf, prb, ph))
    return out^


def push_fdat(mut apng: List[UInt8], seq: Int, payload: List[UInt8]):
    var body = List[UInt8]()
    push_be32(body, seq)
    body.extend(payload.copy())
    apng.extend(make_chunk("fdAT", body))


def round_u16_to_u8(v: Int) -> UInt8:
    return UInt8((v + 128) // 257)


def assert_bytes_equal(a: List[UInt8], b: List[UInt8], msg: String = "") raises:
    assert_equal(len(a), len(b), msg + " length")
    for i in range(len(a)):
        if a[i] != b[i]:
            assert_true(False, msg + " mismatch at " + String(i) + ": " + String(a[i]) + " vs " + String(b[i]))


def ptr_addr(b: List[UInt8]) -> Int:
    return Int(b.unsafe_ptr())


# Error text helpers: return the Rust Debug text of the error, or "ok".
def premul_err(png: List[UInt8], limits: DecodeLimits) -> String:
    try:
        _ = decode_premultiplied_rgba8(png, limits)
        return "ok"
    except e:
        return String(e)


def rgba_err(png: List[UInt8], limits: DecodeLimits) -> String:
    try:
        _ = decode_rgba8(png, limits)
        return "ok"
    except e:
        return String(e)


def rgb_err(png: List[UInt8], limits: DecodeLimits) -> String:
    try:
        _ = decode_rgb8(png, limits)
        return "ok"
    except e:
        return String(e)


def paeth_i(a: Int, b: Int, c: Int) -> Int:
    var p = a + b - c
    var pa = abs(p - a)
    var pb = abs(p - b)
    var pc = abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    if pb <= pc:
        return b
    return c


def filter_scanline(ftype: Int, bpp: Int, prev: List[UInt8], row: List[UInt8], mut out: List[UInt8]):
    out.append(UInt8(ftype))
    for i in range(len(row)):
        var a = Int(row[i - bpp]) if i >= bpp else 0
        var b = Int(prev[i]) if len(prev) > 0 else 0
        var c = Int(prev[i - bpp]) if (i >= bpp and len(prev) > 0) else 0
        var pred = 0
        if ftype == 1:
            pred = a
        elif ftype == 2:
            pred = b
        elif ftype == 3:
            pred = (a + b) >> 1
        elif ftype == 4:
            pred = paeth_i(a, b, c)
        out.append(UInt8((Int(row[i]) - pred) & 255))


def norm_needed(s: String) -> String:
    """Rewrites every `Some(<digits>)` to `Some(?)` (the Mojo deflate port carries no `needed`)."""
    var out = String()
    var bytes = s.as_bytes()
    var n = len(bytes)
    var i = 0
    while i < n:
        if i + 5 <= n and bytes[i] == 83 and bytes[i + 1] == 111 and bytes[i + 2] == 109 and bytes[i + 3] == 101 and bytes[i + 4] == 40:
            var j = i + 5
            while j < n and bytes[j] >= 48 and bytes[j] <= 57:
                j += 1
            if j > i + 5 and j < n and bytes[j] == 41:
                out += "Some(?)"
                i = j + 1
                continue
        out += chr(Int(bytes[i]))
        i += 1
    return out


def assert_err_eq(got: String, want: String, msg: String = "") raises:
    """Exact comparison, except that `needed: Some(?)` in `got` matches any `needed: Some(n)`."""
    if got.find("Some(?)"):
        assert_equal(got, norm_needed(want), msg)
    else:
        assert_equal(got, want, msg)


def concat_bytes(a: List[UInt8], b: List[UInt8]) -> List[UInt8]:
    var out = a.copy()
    out.extend(b.copy())
    return out^
