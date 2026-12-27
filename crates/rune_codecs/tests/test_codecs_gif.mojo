# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-codecs/tests/gif.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Run with pixi run mojo run --Werror -I codecs -I deflate codecs/test_codecs_gif.mojo."""

from std.testing import TestSuite, assert_equal, assert_true

from rune_codecs.codecs_error import DecodeLimits
from rune_codecs.codecs_gif_decode import (
    DisposalMethod,
    GifDecoder,
    GifVersion,
    Repeat,
    decode_first_frame_rgba8,
)
from rune_codecs.tests.codecs_test_util import assert_bytes_equal, assert_err_eq, slice_list


def prng_bytes(seed: UInt64, n: Int) -> List[UInt8]:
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
        return self.bytes.copy()


def lzw_encode_gif(indices: List[UInt8], min_code_size: Int, defer_clear: Bool, emit_eoi: Bool) -> List[UInt8]:
    var clear = 1 << min_code_size
    var eoi = clear + 1
    var code_size = min_code_size + 1
    var next_code = eoi + 1
    var dict = Dict[Int, Int]()
    var w = LsbWriter()
    w.write(clear, code_size)
    if len(indices) == 0:
        if emit_eoi:
            w.write(eoi, code_size)
        return w.finish()
    var prefix = Int(indices[0])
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


def push_sub_blocks(mut out: List[UInt8], data: List[UInt8], chunk: Int):
    var c = min(max(chunk, 1), 255)
    var p = 0
    while p < len(data):
        var e = min(p + c, len(data))
        out.append(UInt8(e - p))
        for i in range(p, e):
            out.append(data[i])
        p = e
    out.append(0)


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


def str_bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def push_gif_header(mut out: List[UInt8], ver: String, w: Int, h: Int, gct: Optional[List[UInt8]]):
    out.extend(str_bytes(ver))
    le16(out, w)
    le16(out, h)
    if gct:
        var n = len(gct.value()) // 3
        var bits = trailing_zeros(n) - 1
        out.append(UInt8(0x80 | bits))
        out.append(0)
        out.append(0)
        out.extend(gct.value().copy())
    else:
        out.append(0)
        out.append(0)
        out.append(0)


def push_gce(mut out: List[UInt8], dispose: Int, delay: Int, transparent: Int):
    var packed = (dispose << 2) | (1 if transparent >= 0 else 0)
    out.append(0x21)
    out.append(0xF9)
    out.append(0x04)
    out.append(UInt8(packed))
    le16(out, delay)
    out.append(UInt8(transparent if transparent >= 0 else 0))
    out.append(0)


def push_app_ext(mut out: List[UInt8], id: String, payload: List[UInt8], chunk: Int):
    out.append(0x21)
    out.append(0xFF)
    out.append(0x0B)
    out.extend(str_bytes(id))
    push_sub_blocks(out, payload, chunk)


def push_gif_frame(
    mut out: List[UInt8],
    left: Int,
    top: Int,
    w: Int,
    h: Int,
    interlaced: Bool,
    lct: Optional[List[UInt8]],
    min_code_size: Int,
    encoded: List[UInt8],
    chunk: Int,
):
    out.append(0x2C)
    le16(out, left)
    le16(out, top)
    le16(out, w)
    le16(out, h)
    var packed = 0x40 if interlaced else 0
    if lct:
        packed |= 0x80 | (trailing_zeros(len(lct.value()) // 3) - 1)
    out.append(UInt8(packed))
    if lct:
        out.extend(lct.value().copy())
    out.append(UInt8(min_code_size))
    push_sub_blocks(out, encoded, chunk)


def no_pal() -> Optional[List[UInt8]]:
    return None


def pal_of(flat: List[UInt8]) -> Optional[List[UInt8]]:
    return Optional[List[UInt8]](flat.copy())


def first_err(bytes: List[UInt8], limits: DecodeLimits) -> String:
    try:
        _ = decode_first_frame_rgba8(bytes, limits)
        return "ok"
    except e:
        return String(e)


def new_err(bytes: List[UInt8], limits: DecodeLimits) -> String:
    try:
        _ = GifDecoder(bytes.copy(), limits)
        return "ok"
    except e:
        return String(e)


def next_err(mut d: GifDecoder) -> String:
    try:
        var f = d.next_frame()
        return "ok:" + String(Bool(f))
    except e:
        return String(e)


def into_err(mut d: GifDecoder, mut buf: List[UInt8]) -> String:
    try:
        var f = d.next_frame_into(buf)
        return "ok:" + String(Bool(f))
    except e:
        return String(e)


def test_gif87a_and_gif89a_multiframe_extensions_and_interlace() raises:
    var limits = DecodeLimits.default()
    var gct: List[UInt8] = [10, 20, 30, 200, 10, 20, 10, 200, 30, 250, 250, 0]
    var lct: List[UInt8] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]

    var g87 = List[UInt8]()
    push_gif_header(g87, "GIF87a", 2, 2, pal_of(gct))
    var enc0 = lzw_encode_gif([UInt8(0), 1, 2, 3], 2, False, True)
    push_gif_frame(g87, 0, 0, 2, 2, False, no_pal(), 2, enc0, 255)
    g87.append(0x3B)
    var r87 = decode_first_frame_rgba8(g87, limits)
    assert_true(r87[0].version == GifVersion.Gif87a)
    match r87[0].repeat:
        case Repeat.Finite(n):
            assert_equal(n, 0)
        case Repeat.Infinite():
            assert_true(False, "expected Finite(0)")
    var want87: List[UInt8] = [10, 20, 30, 255, 200, 10, 20, 255, 10, 200, 30, 255, 250, 250, 0, 255]
    assert_bytes_equal(r87[1].pixels, want87)

    var icc = prng_bytes(303, 700)
    var g89 = List[UInt8]()
    push_gif_header(g89, "GIF89a", 4, 4, pal_of(gct))
    push_app_ext(g89, "NETSCAPE2.0", [UInt8(1), 0, 0], 3)
    push_app_ext(g89, "ICCRGBG1012", icc, 200)
    g89.append(0x21)
    g89.append(0xFE)
    push_sub_blocks(g89, str_bytes("hello gif"), 4)
    push_gce(g89, 2, 99, 1)
    g89.append(0x21)
    g89.append(0x01)
    g89.append(12)
    g89.extend(List[UInt8](length=12, fill=0))
    push_sub_blocks(g89, str_bytes("txt"), 3)

    var f0_enc = lzw_encode_gif([UInt8(1), 2, 3, 0], 2, False, True)
    f0_enc.extend([UInt8(0xDE), 0xAD, 0xBE, 0xEF])
    push_gif_frame(g89, 0, 0, 2, 2, False, no_pal(), 2, f0_enc, 2)

    push_gce(g89, 1, 12, 2)
    var f1_enc = lzw_encode_gif([UInt8(0), 1, 2, 3], 2, False, False)
    push_gif_frame(g89, 1, 2, 2, 2, False, pal_of(lct), 2, f1_enc, 1)

    push_gce(g89, 2, 5, -1)
    push_gif_frame(g89, 0, 0, 1, 1, False, no_pal(), 2, lzw_encode_gif([UInt8(3)], 2, False, True), 5)

    push_gce(g89, 3, 8, 0)
    push_gif_frame(g89, 0, 0, 1, 1, False, no_pal(), 2, lzw_encode_gif([UInt8(0)], 2, False, True), 5)
    g89.append(0x3B)

    var dec = GifDecoder(g89^, limits)
    match dec.info.repeat:
        case Repeat.Infinite():
            pass
        case Repeat.Finite(_):
            assert_true(False, "expected Infinite")
    assert_bytes_equal(dec.info.icc_profile.value(), icc)

    var reuse = List[UInt8]()
    var fi0 = dec.next_frame_into(reuse).value()
    assert_true(fi0.dispose == DisposalMethod.None_)
    assert_equal(fi0.delay, 0)
    assert_equal(fi0.transparent, -1)
    var want0: List[UInt8] = [200, 10, 20, 255]
    assert_bytes_equal(slice_list(reuse, 0, 4), want0)

    var fi1 = dec.next_frame_into(reuse).value()
    assert_equal(fi1.left, 1)
    assert_equal(fi1.top, 2)
    assert_equal(fi1.delay_ms(), 120)
    assert_true(fi1.dispose == DisposalMethod.Keep)
    assert_equal(fi1.transparent, 2)
    assert_true(fi1.has_local_color_table)
    var want1: List[UInt8] = [1, 2, 3, 255, 4, 5, 6, 255, 0, 0, 0, 0, 10, 11, 12, 255]
    assert_bytes_equal(reuse, want1)

    var fi2 = dec.next_frame_into(reuse).value()
    assert_true(fi2.dispose == DisposalMethod.Background)
    var want2: List[UInt8] = [250, 250, 0, 255]
    assert_bytes_equal(reuse, want2)

    var fi3 = dec.next_frame_into(reuse).value()
    assert_true(fi3.dispose == DisposalMethod.Previous)
    var want3: List[UInt8] = [0, 0, 0, 0]
    assert_bytes_equal(reuse, want3)
    assert_true(not Bool(dec.next_frame_into(reuse)))

    var ids = ["ANIMEXTS1.0", "ANIMEXTS2.0"]
    var counts = [3, 9]
    for k in range(2):
        var g = List[UInt8]()
        push_gif_header(g, "GIF89a", 1, 1, pal_of(gct))
        push_app_ext(g, ids[k], [UInt8(1), UInt8(counts[k] & 255), UInt8(counts[k] >> 8)], 3)
        g.append(0x3B)
        var d = GifDecoder(g^, limits)
        match d.info.repeat:
            case Repeat.Finite(n):
                assert_equal(n, counts[k])
            case Repeat.Infinite():
                assert_true(False, "expected Finite")

    var pal256 = List[UInt8]()
    for i in range(256):
        pal256.append(UInt8(i))
        pal256.append(UInt8(255 - i))
        pal256.append(UInt8((i * 3) & 255))
    var hs = [1, 2, 3, 4, 5, 7, 8, 9, 17, 25]
    for hi in range(10):
        var h = hs[hi]
        var w = 11
        var linear = prng_bytes(UInt64(h * 17), w * h)
        var inter = interlace_indices(w, h, linear)
        var g = List[UInt8]()
        push_gif_header(g, "GIF89a", w, h, pal_of(pal256))
        var enc = lzw_encode_gif(inter, 8, False, True)
        push_gif_frame(g, 0, 0, w, h, True, no_pal(), 8, enc, 19)
        g.append(0x3B)
        var fr = decode_first_frame_rgba8(g, limits)
        assert_true(fr[1].info.interlaced)
        var expected = List[UInt8]()
        for i in range(len(linear)):
            var idx = Int(linear[i])
            expected.append(pal256[idx * 3])
            expected.append(pal256[idx * 3 + 1])
            expected.append(pal256[idx * 3 + 2])
            expected.append(255)
        assert_bytes_equal(fr[1].pixels, expected, "gif interlace h=" + String(h))


def test_gif_lzw_full_table_kwkwk_clear_and_deferred_clear() raises:
    var limits = DecodeLimits.default()
    var pal256 = List[UInt8]()
    for i in range(256):
        pal256.append(UInt8(i))
        pal256.append(UInt8(i))
        pal256.append(UInt8(i))
    var w = 120
    var h = 100
    var data = prng_bytes(0xBEEF, w * h)
    for i in range(500, 900):
        data[i] = 7
    var defers = [False, True]
    var mcss = [2, 4, 8]
    for di in range(2):
        for mi in range(3):
            var mcs = mcss[mi]
            var mask = (1 << mcs) - 1
            var masked = List[UInt8]()
            for i in range(len(data)):
                masked.append(UInt8(Int(data[i]) & mask))
            var g = List[UInt8]()
            push_gif_header(g, "GIF89a", w, h, pal_of(pal256))
            var enc = lzw_encode_gif(masked, mcs, defers[di], True)
            push_gif_frame(g, 0, 0, w, h, False, no_pal(), mcs, enc, 255)
            g.append(0x3B)
            var fr = decode_first_frame_rgba8(g, limits)
            for i in range(len(masked)):
                if fr[1].pixels[i * 4] != masked[i]:
                    assert_true(False, "defer=" + String(defers[di]) + " mcs=" + String(mcs) + " px=" + String(i))


def test_adversarial_gif_truncation_limits_and_bad_lzw() raises:
    var limits = DecodeLimits.default()
    var gct: List[UInt8] = [0, 0, 0, 255, 255, 255, 255, 0, 0, 0, 255, 0]

    var e1 = str_bytes("GIF99a")
    e1.extend([UInt8(1), 0, 1, 0, 0, 0, 0])
    assert_equal(new_err(e1, limits), "InvalidSignature")
    var e2 = str_bytes("GIF89a")
    e2.extend([UInt8(0), 0, 1, 0, 0, 0, 0])
    assert_equal(new_err(e2, limits), "InvalidDimensions")

    var bomb = List[UInt8]()
    push_gif_header(bomb, "GIF89a", 65535, 65535, pal_of(gct))
    bomb.append(0x3B)
    assert_true(new_err(bomb, limits).startswith("DimensionsExceeded"))

    var icc_g = List[UInt8]()
    push_gif_header(icc_g, "GIF89a", 1, 1, pal_of(gct))
    push_app_ext(icc_g, "ICCRGBG1012", List[UInt8](length=500, fill=1), 200)
    icc_g.append(0x3B)
    assert_true(new_err(icc_g, DecodeLimits(16, 16, 256, 128)).startswith("MemoryLimitExceeded"))

    var no_pal_g = List[UInt8]()
    push_gif_header(no_pal_g, "GIF89a", 1, 1, no_pal())
    push_gif_frame(no_pal_g, 0, 0, 1, 1, False, no_pal(), 2, lzw_encode_gif([UInt8(0)], 2, False, True), 5)
    no_pal_g.append(0x3B)
    assert_equal(first_err(no_pal_g, limits), "InvalidPalette")

    var mcs_list = [0, 1, 9, 255]
    for k in range(4):
        var g = List[UInt8]()
        push_gif_header(g, "GIF89a", 1, 1, pal_of(gct))
        push_gif_frame(g, 0, 0, 1, 1, False, no_pal(), mcs_list[k], [UInt8(0)], 1)
        g.append(0x3B)
        assert_equal(first_err(g, limits), "InvalidLzwCode")

    var bad_codes = [6, 7]
    for k in range(2):
        var bw = LsbWriter()
        bw.write(4, 3)
        bw.write(bad_codes[k], 3)
        var g = List[UInt8]()
        push_gif_header(g, "GIF89a", 2, 2, pal_of(gct))
        push_gif_frame(g, 0, 0, 2, 2, False, no_pal(), 2, bw.finish(), 10)
        g.append(0x3B)
        assert_equal(first_err(g, limits), "InvalidLzwCode")

    var valid = List[UInt8]()
    push_gif_header(valid, "GIF89a", 2, 2, pal_of(gct))
    push_gce(valid, 1, 10, 0)
    push_gif_frame(valid, 0, 0, 2, 2, False, no_pal(), 2, lzw_encode_gif([UInt8(0), 1, 2, 3], 2, False, True), 2)
    valid.append(0x3B)
    for cut in range(len(valid)):
        var failed = False
        try:
            var d = GifDecoder(slice_list(valid, 0, cut), limits)
            while Bool(d.next_frame()):
                pass
        except:
            failed = True
        assert_true(failed, "gif prefix " + String(cut) + " must fail")


def test_gif_frame_bounds_limits_and_lzw_exact_count_regressions() raises:
    var gct: List[UInt8] = [0, 0, 0, 255, 0, 0, 0, 255, 0, 0, 0, 255]
    var lct8 = List[UInt8]()
    for _ in range(8):
        lct8.extend([UInt8(1), 2, 3])
    var limits = DecodeLimits.default()

    var sws = [4, 4, 4, 4, 4, 4, 65535, 65535]
    var shs = [4, 4, 4, 4, 4, 4, 65535, 65535]
    var lefts = [3, 0, 4, 0, 0, 0, 65535, 0]
    var tops = [0, 3, 0, 4, 0, 0, 0, 65535]
    var fws = [2, 2, 1, 1, 0, 1, 2, 1]
    var fhs = [2, 2, 1, 1, 1, 0, 1, 2]
    for k in range(8):
        var g = List[UInt8]()
        push_gif_header(g, "GIF89a", sws[k], shs[k], pal_of(gct))
        var enc = lzw_encode_gif([UInt8(0), 1], 2, False, True)
        push_gif_frame(g, lefts[k], tops[k], fws[k], fhs[k], False, no_pal(), 2, enc, 10)
        g.append(0x3B)
        var wide = DecodeLimits(4294967295, 4294967295, 9223372036854775807, 9223372036854775807)
        assert_equal(first_err(g, wide), "InvalidDimensions", "rect case " + String(k))

    var g_gct = List[UInt8]()
    push_gif_header(g_gct, "GIF89a", 1, 1, pal_of(gct))
    g_gct.append(0x3B)
    assert_equal(new_err(g_gct, DecodeLimits(16, 16, 256, 11)), "MemoryLimitExceeded { needed: Some(12), max: 11 }")

    var g_lct = List[UInt8]()
    push_gif_header(g_lct, "GIF89a", 1, 1, pal_of(gct))
    push_gif_frame(g_lct, 0, 0, 1, 1, False, pal_of(lct8), 2, lzw_encode_gif([UInt8(0)], 2, False, True), 10)
    g_lct.append(0x3B)
    assert_equal(first_err(g_lct, DecodeLimits(16, 16, 256, 20)), "MemoryLimitExceeded { needed: Some(24), max: 20 }")

    var g_1x1 = List[UInt8]()
    push_gif_header(g_1x1, "GIF89a", 1, 1, pal_of(gct))
    push_gif_frame(g_1x1, 0, 0, 1, 1, False, no_pal(), 2, lzw_encode_gif([UInt8(0)], 2, False, True), 10)
    g_1x1.append(0x3B)
    assert_true(first_err(g_1x1, DecodeLimits(16, 16, 256, 1024)).startswith("MemoryLimitExceeded"))

    var eois = [True, False]
    for k in range(2):
        var g_short = List[UInt8]()
        push_gif_header(g_short, "GIF89a", 2, 2, pal_of(gct))
        push_gif_frame(g_short, 0, 0, 2, 2, False, no_pal(), 8, lzw_encode_gif([UInt8(0), 1, 2], 8, False, eois[k]), 10)
        g_short.append(0x3B)
        assert_equal(first_err(g_short, limits), "UnexpectedEof")

    var g_over = List[UInt8]()
    push_gif_header(g_over, "GIF89a", 2, 2, pal_of(gct))
    push_gif_frame(g_over, 0, 0, 2, 2, False, no_pal(), 2, lzw_encode_gif([UInt8(0), 1, 2, 3, 0], 2, False, True), 10)
    g_over.append(0x3B)
    assert_equal(first_err(g_over, limits), "TrailingData")

    var g_kw = List[UInt8]()
    push_gif_header(g_kw, "GIF89a", 2, 1, pal_of(gct))
    push_gif_frame(g_kw, 0, 0, 2, 1, False, no_pal(), 2, lzw_encode_gif([UInt8(0), 0, 0], 2, False, True), 10)
    g_kw.append(0x3B)
    assert_equal(first_err(g_kw, limits), "TrailingData")


def test_gif_decoder_latches_frame_errors_and_skips_duplicate_icc_allocations() raises:
    var limits = DecodeLimits.default()
    var gct: List[UInt8] = [0, 0, 0, 255, 0, 0]

    var bad_lzw = List[UInt8]()
    push_gif_header(bad_lzw, "GIF89a", 1, 1, pal_of(gct))
    bad_lzw.extend([UInt8(0x2C), 0, 0, 0, 0, 1, 0, 1, 0, 0, 9, 0x3B])
    var dec = GifDecoder(bad_lzw^, limits)
    var buf = List[UInt8]()
    assert_equal(into_err(dec, buf), "InvalidLzwCode")
    buf.extend([UInt8(7), 8])
    var saved = buf.copy()
    assert_equal(into_err(dec, buf), "InvalidLzwCode")
    assert_bytes_equal(buf, saved)
    assert_equal(next_err(dec), "InvalidLzwCode")

    var bad_dim = List[UInt8]()
    push_gif_header(bad_dim, "GIF89a", 1, 1, pal_of(gct))
    bad_dim.extend([UInt8(0x2C), 1, 0, 0, 0, 1, 0, 1, 0, 0, 0x3B])
    var dec2 = GifDecoder(bad_dim^, limits)
    assert_equal(next_err(dec2), "InvalidDimensions")
    assert_equal(next_err(dec2), "InvalidDimensions")

    var no_pal_g = List[UInt8]()
    push_gif_header(no_pal_g, "GIF89a", 1, 1, no_pal())
    push_gif_frame(no_pal_g, 0, 0, 1, 1, False, no_pal(), 2, lzw_encode_gif([UInt8(0)], 2, False, True), 5)
    no_pal_g.append(0x3B)
    var dec3 = GifDecoder(no_pal_g^, limits)
    assert_equal(next_err(dec3), "InvalidPalette")
    assert_equal(next_err(dec3), "InvalidPalette")

    var bad_gce = List[UInt8]()
    push_gif_header(bad_gce, "GIF89a", 1, 1, pal_of(gct))
    push_gif_frame(bad_gce, 0, 0, 1, 1, False, no_pal(), 2, lzw_encode_gif([UInt8(1)], 2, False, True), 5)
    bad_gce.extend([UInt8(0x21), 0xF9, 0x3B, 0, 0, 0, 0, 0])
    var dec4 = GifDecoder(bad_gce^, limits)
    var fo = dec4.next_frame()
    var frame = fo.take()
    var wantf: List[UInt8] = [255, 0, 0, 255]
    assert_bytes_equal(frame.pixels, wantf)
    assert_equal(next_err(dec4), "InvalidChunk")
    assert_equal(next_err(dec4), "InvalidChunk")

    var first_icc = prng_bytes(707, 16)
    var dup_icc = List[UInt8](length=512, fill=0xAA)
    var dup_g = List[UInt8]()
    push_gif_header(dup_g, "GIF89a", 1, 1, pal_of(gct))
    push_app_ext(dup_g, "ICCRGBG1012", List[UInt8](), 1)
    push_app_ext(dup_g, "ICCRGBG1012", first_icc, 16)
    push_app_ext(dup_g, "ICCRGBG1012", dup_icc, 200)
    dup_g.append(0x3B)
    var tight = DecodeLimits(16, 16, 256, 64)
    var dec5 = GifDecoder(dup_g^, tight)
    assert_bytes_equal(dec5.info.icc_profile.value(), first_icc)
    assert_equal(next_err(dec5), "ok:False")

    var trunc_dup = List[UInt8]()
    push_gif_header(trunc_dup, "GIF89a", 1, 1, pal_of(gct))
    push_app_ext(trunc_dup, "ICCRGBG1012", first_icc, 16)
    trunc_dup.extend([UInt8(0x21), 0xFF, 0x0B])
    trunc_dup.extend(str_bytes("ICCRGBG1012"))
    trunc_dup.extend([UInt8(4), 1, 2])
    assert_equal(new_err(trunc_dup, tight), "UnexpectedEof")
    trunc_dup.extend([UInt8(3), 4])
    assert_equal(new_err(trunc_dup, tight), "UnexpectedEof")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
