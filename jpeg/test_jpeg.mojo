# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-jpeg/src/idct_tests.rs, tests/conformance.rs, tests/regressions.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ported upstream tests (idct precision, error handling, DNL, Huffman validation).

Run from the repo root: `pixi run mojo run --Werror -I jpeg jpeg/test_jpeg.mojo`.
The streams here are built by hand as in upstream; the big image corpus comparison lives in
the golden driver (`golden_driver.mojo`), not here.
"""

from std.math import cos
from std.testing import TestSuite, assert_equal, assert_true

from color import OutputFormat, UpsampleFilter
from decode import DecodeOptions, decode, decode_info
from error import DecodeLimits
from idct import idct_8x8, idct_dc_only

comptime PI: Float64 = 3.141592653589793
comptime INV_SQRT2: Float64 = 0.7071067811865476


def cos_f64(x_in: Float64) -> Float64:
    var x = x_in
    var tau = 2.0 * PI
    var k = Int(x / tau)
    x -= Float64(k) * tau
    if x > PI:
        x -= tau
    elif x < -PI:
        x += tau
    var x2 = x * x
    var term = 1.0
    var s = 1.0
    for n in range(1, 13):
        term *= -x2 / Float64((2 * n - 1) * (2 * n))
        s += term
    return s


def ref_idct_8x8(coeffs: List[Int16], quant: List[UInt16]) -> List[UInt8]:
    var out = List[UInt8](length=64, fill=0)
    for y in range(8):
        for x in range(8):
            var s = 0.0
            for v in range(8):
                var cv = INV_SQRT2 if v == 0 else 1.0
                var cos_y = cos_f64(Float64((2 * y + 1) * v) * PI / 16.0)
                for u in range(8):
                    var cu = INV_SQRT2 if u == 0 else 1.0
                    var f = Float64(coeffs[v * 8 + u]) * Float64(quant[v * 8 + u])
                    s += cu * cv * f * cos_f64(Float64((2 * x + 1) * u) * PI / 16.0) * cos_y
            var si = Int(0.25 * s + 128.0 + 0.5)
            out[y * 8 + x] = UInt8(max(0, min(255, si)))
    return out^


def absdiff(a: UInt8, b: UInt8) -> Int:
    return abs(Int(a) - Int(b))


def test_idct_flat_dc_and_dc_only_parity() raises:
    var q1 = List[UInt16](length=64, fill=1)
    var ws = List[Int32](length=64, fill=0)
    var dcs: List[Int16] = [-1024, -512, -1, 0, 1, 8, 64, 512, 1016, 1024]
    for dc in dcs:
        var coeffs = List[Int16](length=64, fill=0)
        coeffs[0] = dc
        var got_full = List[UInt8](length=64, fill=0)
        var got_dc = List[UInt8](length=64, fill=0)
        idct_8x8(coeffs, 0, q1, got_full, 0, 8, ws)
        idct_dc_only(dc, 1, got_dc, 0, 8)
        var expected = ref_idct_8x8(coeffs, q1)
        for i in range(64):
            assert_equal(got_full[i], got_dc[i])
            assert_true(absdiff(got_full[i], expected[i]) <= 1)


def test_idct_all_64_impulses_match_reference() raises:
    var q1 = List[UInt16](length=64, fill=1)
    var ws = List[Int32](length=64, fill=0)
    for idx in range(64):
        var coeffs = List[Int16](length=64, fill=0)
        coeffs[idx] = 240
        var got = List[UInt8](length=64, fill=0)
        idct_8x8(coeffs, 0, q1, got, 0, 8, ws)
        var expected = ref_idct_8x8(coeffs, q1)
        for i in range(64):
            assert_true(absdiff(got[i], expected[i]) <= 1)


def test_idct_random_blocks_and_quant_within_one_lsb() raises:
    var seed = UInt64(0x9E3779B97F4A7C15)
    var q = List[UInt16](length=64, fill=1)
    for i in range(64):
        q[i] = UInt16(i % 8 + 1)
    var ws = List[Int32](length=64, fill=0)
    var max_err = 0
    for _ in range(200):
        var coeffs = List[Int16](length=64, fill=0)
        seed ^= seed << 13
        seed ^= seed >> 7
        seed ^= seed << 17
        coeffs[0] = Int16(Int((seed >> 16) & 0xFFFFFFFF) % 200 - 100)
        for i in range(1, 20):
            seed ^= seed << 13
            seed ^= seed >> 7
            seed ^= seed << 17
            coeffs[i] = Int16(Int((seed >> 16) & 0xFFFFFFFF) % 25 - 12)
        var got = List[UInt8](length=128, fill=0)
        idct_8x8(coeffs, 0, q, got, 0, 16, ws)
        var expected = ref_idct_8x8(coeffs, q)
        for r in range(8):
            for c in range(8):
                max_err = max(max_err, absdiff(got[r * 16 + c], expected[r * 8 + c]))
    assert_true(max_err <= 1)


def test_idct_extreme_corrupt_inputs_never_overflow() raises:
    var q_max = List[UInt16](length=64, fill=65535)
    var out = List[UInt8](length=64, fill=0)
    var ws = List[Int32](length=64, fill=0)
    var vals: List[Int16] = [-32768, 32767, -16384, 16384]
    for v in vals:
        var c = List[Int16](length=64, fill=v)
        idct_8x8(c, 0, q_max, out, 0, 8, ws)
        idct_dc_only(v, 65535, out, 0, 8)
    var alt = List[Int16](length=64, fill=0)
    for i in range(64):
        alt[i] = 32767 if i % 2 == 0 else -32768
    idct_8x8(alt, 0, q_max, out, 0, 8, ws)


def test_idct_matches_libjpeg_column_then_row_order() raises:
    var q1 = List[UInt16](length=64, fill=1)
    var coeffs = List[Int16](length=64, fill=0)
    coeffs[0] = 5
    coeffs[1] = 5
    var out = List[UInt8](length=64, fill=0)
    var ws = List[Int32](length=64, fill=0)
    idct_8x8(coeffs, 0, q1, out, 0, 8, ws)
    var want: List[UInt8] = [129, 129, 129, 129, 128, 128, 128, 128]
    for i in range(8):
        assert_equal(out[i], want[i])


# ---------------------------------------------------------------------------------------------
# Stream builders (as in upstream tests)


def push_u16(mut out: List[UInt8], v: Int):
    out.append(UInt8((v >> 8) & 0xFF))
    out.append(UInt8(v & 0xFF))


def push_seg(mut out: List[UInt8], marker: Int, payload: List[UInt8]):
    out.append(0xFF)
    out.append(UInt8(marker))
    push_u16(out, len(payload) + 2)
    out.extend(payload)


def push_dqt8(mut out: List[UInt8], id: Int, q_val: Int):
    var p: List[UInt8] = [UInt8(id)]
    for _ in range(64):
        p.append(UInt8(q_val))
    push_seg(out, 0xDB, p)


def push_dht(mut out: List[UInt8], class_id: Int, bits: List[UInt8], vals: List[UInt8]):
    var p: List[UInt8] = [UInt8(class_id)]
    p.extend(bits)
    p.extend(vals)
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


def test_adversarial_and_error_cases() raises:
    var lim = DecodeLimits.default()
    assert_equal(info_result([], lim), "UnexpectedEof")
    assert_equal(info_result([0xFF], lim), "UnexpectedEof")
    assert_equal(info_result([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A], lim), "InvalidSignature")
    assert_equal(info_result([0xFF, 0xD8, 0xFF, 0xD9], lim), "MissingFrameHeader")

    var no_scan = soi()
    push_sof(no_scan, 0xC0, 8, 8, gray_comps())
    eoi(no_scan)
    assert_equal(rgba_result(no_scan, lim), "MissingScanData")

    var dup_sof = soi()
    push_sof(dup_sof, 0xC0, 8, 8, gray_comps())
    push_sof(dup_sof, 0xC0, 8, 8, gray_comps())
    assert_equal(info_result(dup_sof, lim), "DuplicateFrameHeader")

    var zero_w = soi()
    push_sof(zero_w, 0xC0, 0, 8, gray_comps())
    assert_equal(info_result(zero_w, lim), "InvalidDimensions")
    var zero_h = soi()
    push_sof(zero_h, 0xC0, 8, 0, gray_comps())
    assert_equal(info_result(zero_h, lim), "InvalidDimensions")

    var ms: List[Int] = [0xC3, 0xC5, 0xC9, 0xCA, 0xDE]
    for m in ms:
        var s = soi()
        push_sof(s, m, 8, 8, gray_comps())
        assert_equal(info_result(s, lim), "UnsupportedEncoding(" + String(m) + ")")

    var p12 = soi()
    push_seg(p12, 0xC1, [12, 0, 8, 0, 8, 1, 1, 0x11, 0])
    assert_equal(info_result(p12, lim), "UnsupportedPrecision(12)")

    var c2 = soi()
    push_sof(c2, 0xC0, 8, 8, [[1, 1, 1, 0], [2, 1, 1, 0]])
    assert_equal(info_result(c2, lim), "UnsupportedComponentCount(2)")

    var bad_sf = soi()
    push_sof(bad_sf, 0xC0, 8, 8, [[1, 0, 1, 0]])
    assert_equal(info_result(bad_sf, lim), "InvalidSamplingFactor")
    var big_mcu = soi()
    push_sof(big_mcu, 0xC0, 32, 32, [[1, 4, 4, 0], [2, 1, 1, 0], [3, 1, 1, 0]])
    push_std_tables(big_mcu)
    push_sos(big_mcu, [[1, 0], [2, 0], [3, 0]], 0, 63, 0, 0)
    assert_equal(info_result(big_mcu, lim), "InvalidSamplingFactor")

    var over_huff = soi()
    var bits = List[UInt8](length=16, fill=0)
    bits[0] = 3
    push_dht(over_huff, 0x00, bits, [0, 1, 2])
    assert_equal(info_result(over_huff, lim), "InvalidHuffmanTable")

    var huge_huff = soi()
    var overflow_bits: List[UInt8] = [0, 0, 0, 0, 0, 0, 0, 255, 2, 0, 0, 0, 0, 0, 0, 0]
    push_dht(huge_huff, 0x10, overflow_bits, List[UInt8](length=257, fill=0))
    assert_equal(info_result(huge_huff, lim), "InvalidHuffmanTable")

    var bomb = soi()
    push_sof(bomb, 0xC2, 65535, 65535, rgb_comps())
    assert_equal(info_result(bomb, lim), "DimensionsExceeded { width: 65535, height: 65535 }")
    var wide_lim = DecodeLimits.new(65535, 65535, 1000000, 9223372036854775807)
    assert_equal(info_result(bomb, wide_lim), "PixelsExceeded { pixels: 4294836225, max: 1000000 }")

    var prog_tight = soi()
    push_dqt8(prog_tight, 0, 1)
    push_sof(prog_tight, 0xC2, 32, 32, rgb_comps())
    push_dht(prog_tight, 0x00, dc12_bits(), dc12_vals())
    push_sos(prog_tight, [[1, 0x00]], 0, 0, 0, 0)
    prog_tight.extend([0x00, 0xFF, 0xD9])
    assert_equal(
        rgba_result(prog_tight, DecodeLimits.new(64, 64, 4096, 5000)),
        "MemoryLimitExceeded { needed: Some(6144), max: 5000 }",
    )

    var many = soi()
    push_dqt8(many, 0, 1)
    push_sof(many, 0xC2, 8, 8, gray_comps())
    push_std_tables(many)
    push_sos(many, [[1, 0x00]], 0, 0, 0, 0)
    many.append(0x00)
    for k in range(1, 7):
        push_sos(many, [[1, 0x00]], k, k, 0, 0)
        many.append(0x00)
    eoi(many)
    assert_equal(rgba_result(many, lim.with_max_scans(3)), "TooManyScans { max: 3 }")
    assert_equal(rgba_result(many, lim.with_max_scans(7)), "ok")

    var valid = valid_gray_8x8()
    try:
        _ = decode(valid, DecodeOptions.new(lim), OutputFormat.Rgba8, True, 10)
        assert_true(False)
    except e:
        assert_equal(String(e), "InvalidBufferLength { expected: 256, actual: 10 }")

    var bad_psos = soi()
    push_sof(bad_psos, 0xC2, 8, 8, rgb_comps())
    push_std_tables(bad_psos)
    var cases = List[List[Int]]()
    # ncomps (1 or 2), ss, se, ah, al
    cases.append([1, 5, 3, 0, 0])
    cases.append([1, 0, 5, 0, 0])
    cases.append([2, 1, 5, 0, 0])
    cases.append([1, 0, 0, 3, 0])
    for cs in cases:
        var s = bad_psos.copy()
        var comps = List[List[Int]]()
        for i in range(cs[0]):
            comps.append([i + 1, 0])
        push_sos(s, comps, cs[1], cs[2], cs[3], cs[4])
        assert_equal(info_result(s, lim), "InvalidScanHeader")

    # Truncation sweep never crashes; mid-stream truncation returns an error.
    for cut in range(len(valid) - 3):
        _ = rgba_result(List[UInt8](valid[:cut]), lim)
        _ = info_result(List[UInt8](valid[:cut]), lim)
    assert_true(rgba_result(List[UInt8](valid[: len(valid) - 4]), lim) != "ok")

    var no_q = soi()
    push_sof(no_q, 0xC0, 8, 8, gray_comps())
    push_std_tables(no_q)
    push_sos(no_q, [[1, 0x00]], 0, 63, 0, 0)
    no_q.extend([0x00, 0x00, 0xFF, 0xD9])
    assert_equal(rgba_result(no_q, lim), "MissingQuantTable(0)")


def check_dht_result(bits: List[UInt8], vals: List[UInt8]) -> String:
    var s = soi()
    push_dht(s, 0x00, bits, vals)
    push_sof(s, 0xC0, 8, 8, gray_comps())
    eoi(s)
    return info_result(s, DecodeLimits.default())


def test_all_ones_huffman_code_rejected_and_valid_tables_accepted() raises:
    var b_len1 = List[UInt8](length=16, fill=0)
    b_len1[0] = 2
    assert_equal(check_dht_result(b_len1, [0, 1]), "InvalidHuffmanTable")

    var b_len16 = List[UInt8](length=16, fill=1)
    b_len16[15] = 2
    assert_equal(check_dht_result(b_len16, List[UInt8](length=17, fill=0)), "InvalidHuffmanTable")

    var b_single = List[UInt8](length=16, fill=0)
    b_single[0] = 1
    assert_equal(check_dht_result(b_single, [0]), "ok")

    var k5: List[UInt8] = [0, 2, 1, 3, 3, 2, 4, 3, 5, 5, 4, 4, 0, 0, 1, 0x7D]
    var k5_vals = List[UInt8]()
    for i in range(162):
        k5_vals.append(UInt8(i))
    assert_equal(check_dht_result(k5, k5_vals), "ok")


def test_zrl_past_spectral_band_boundary_rejected() raises:
    var lim = DecodeLimits.default()
    var seq = soi()
    push_dqt8(seq, 0, 1)
    push_sof(seq, 0xC0, 8, 8, gray_comps())
    push_std_tables(seq)
    push_sos(seq, [[1, 0x00]], 0, 63, 0, 0)
    var bw = BitWriter()
    bw.put_dc_diff(0)
    for _ in range(4):
        bw.put_ac(0xF0)
    seq.extend(bw.finish())
    eoi(seq)
    assert_equal(raw_result(seq, lim), "InvalidScanData")

    var prog = soi()
    push_dqt8(prog, 0, 1)
    push_sof(prog, 0xC2, 8, 8, gray_comps())
    push_std_tables(prog)
    push_sos(prog, [[1, 0x00]], 0, 0, 0, 0)
    prog.append(0x00)
    push_sos(prog, [[1, 0x00]], 1, 10, 0, 0)
    var bw2 = BitWriter()
    bw2.put_ac(0xF0)
    prog.extend(bw2.finish())
    eoi(prog)
    assert_equal(raw_result(prog, lim), "InvalidScanData")


def build_dnl(dnl_payload: List[UInt8], has_payload: Bool) -> List[UInt8]:
    var s = soi()
    push_dqt8(s, 0, 1)
    push_sof(s, 0xC0, 8, 0, gray_comps())
    push_std_tables(s)
    push_sos(s, [[1, 0x00]], 0, 63, 0, 0)
    var bw = BitWriter()
    var pred = 0
    bw.put_dc_only((175 - 128) * 8, pred)
    s.extend(bw.finish())
    if has_payload:
        push_seg(s, 0xDC, dnl_payload)
    eoi(s)
    return s^


def test_dnl_deferred_height_resolved_and_limits_enforced() raises:
    var lim = DecodeLimits.default()
    var valid = build_dnl([0, 8], True)
    var info = decode_info(valid, lim)
    assert_equal(info.width, 8)
    assert_equal(info.height, 8)
    var dec = decode(valid, DecodeOptions.new(lim), OutputFormat.Raw)
    assert_equal(len(dec.pixels), 64)
    for p in dec.pixels:
        assert_equal(p, 175)

    assert_equal(
        info_result(build_dnl([0xFF, 0xFF], True), lim),
        "DimensionsExceeded { width: 8, height: 65535 }",
    )
    assert_equal(info_result(build_dnl([0, 0], True), lim), "InvalidDimensions")
    assert_equal(info_result(build_dnl([0, 8, 0], True), lim), "InvalidMarker")
    assert_equal(info_result(build_dnl([], False), lim), "InvalidDimensions")


def build_dnl2(sof_h: Int, before: List[UInt8], has_before: Bool, after: List[List[UInt8]]) -> List[UInt8]:
    var s = soi()
    push_dqt8(s, 0, 1)
    push_sof(s, 0xC0, 8, sof_h, gray_comps())
    if has_before:
        push_seg(s, 0xDC, before)
    push_std_tables(s)
    push_sos(s, [[1, 0x00]], 0, 63, 0, 0)
    var bw = BitWriter()
    var pred = 0
    bw.put_dc_only((140 - 128) * 8, pred)
    s.extend(bw.finish())
    for p in after:
        push_seg(s, 0xDC, p)
    eoi(s)
    return s^


def all_equal(px: List[UInt8], v: Int) -> Bool:
    if len(px) != 64:
        return False
    for p in px:
        if Int(p) != v:
            return False
    return True


def test_dnl_marker_validates_frame_presence_nonzero_and_height_match() raises:
    var lim = DecodeLimits.default()
    var before_sof = soi()
    push_seg(before_sof, 0xDC, [0, 8])
    push_sof(before_sof, 0xC0, 8, 8, gray_comps())
    eoi(before_sof)
    assert_equal(info_result(before_sof, lim), "InvalidMarker")

    var none = List[UInt8]()
    var d1 = decode(build_dnl2(8, none, False, [[0, 8]]), DecodeOptions.new(lim), OutputFormat.Raw)
    assert_true(all_equal(d1.pixels, 140))
    var d2 = decode(build_dnl2(0, none, False, [[0, 8]]), DecodeOptions.new(lim), OutputFormat.Raw)
    assert_true(all_equal(d2.pixels, 140))

    assert_equal(raw_result(build_dnl2(8, [0, 0], True, []), lim), "InvalidDimensions")
    assert_equal(raw_result(build_dnl2(8, [0, 4], True, []), lim), "InvalidDimensions")
    assert_equal(raw_result(build_dnl2(8, [0], True, []), lim), "InvalidMarker")
    assert_equal(raw_result(build_dnl2(8, none, False, [[0, 0]]), lim), "InvalidDimensions")
    assert_equal(raw_result(build_dnl2(8, none, False, [[0, 16]]), lim), "InvalidDimensions")
    assert_equal(raw_result(build_dnl2(8, none, False, [[0, 8, 0]]), lim), "InvalidMarker")
    assert_equal(raw_result(build_dnl2(0, none, False, [[0, 8], [0, 4]]), lim), "InvalidDimensions")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
