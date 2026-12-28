# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/mp3/synth.rs (inline tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""MP3 synthesis tests from upstream `src/mp3/synth.rs`.

Ported (2 of 2):
- `dct32_matches_direct_reference_and_preserves_positive_zero`
- `imdct36_matches_direct_reference_across_windows_and_zero`

Deviations:
- Mojo's `Mp3Tables` stores the windows already baked, and `imdct36_window` takes a base offset
  and an overlap offset. The test rebuilds the raw (unbaked) windows from `sin_odd_72_table()`,
  mirroring the Rust `build_win_*` functions, because the reference needs the unbaked values.
- `to_bits() == 0` checks become `bitcast[DType.uint32]` comparisons.

Golden: `golden/mp3_synth/` (reorder, antialias, hybrid_synthesis, polyphase_synthesis over 180
cases; 1800 lines) has diff 0 against the Rust driver. The `dct32` and `imdct36` reference checks
above are the only ones here; the golden covers the pub(super) entry points.
"""

from std.memory import bitcast
from std.testing import TestSuite, assert_true

from rune_audio.mp3.synth import (
    Mp3Tables,
    build_tables,
    cos_pi_72,
    dct32,
    imdct36_window,
    new_polyphase_state,
    polyphase_synthesis,
    sin_odd_72_table,
)


def ref_cos_64() -> List[Float32]:
    """`REF_COS_64` from the Rust test module (33 entries)."""
    return [
        1.0, 0.99879545, 0.9951847, 0.9891765, 0.98078525, 0.97003126, 0.95694035, 0.94154406,
        0.9238795, 0.9039893, 0.8819213, 0.8577286, 0.8314696, 0.8032075, 0.77301043, 0.7409511,
        0.70710677, 0.671559, 0.6343933, 0.5956993, 0.55557024, 0.51410276, 0.47139674,
        0.42755508, 0.38268343, 0.33688986, 0.29028466, 0.24298018, 0.19509032, 0.14673047,
        0.09801714, 0.049067676, 0.0,
    ]


def zeros32(n: Int) -> List[Float32]:
    var out = List[Float32]()
    for _ in range(n):
        out.append(0.0)
    return out^


def zeros64(n: Int) -> List[Float64]:
    var out = List[Float64]()
    for _ in range(n):
        out.append(0.0)
    return out^


def next_unit(mut seed: UInt32) -> Float32:
    """Xorshift32 step mapped to [-1, 1), as `next_unit` in the Rust test."""
    var x = seed
    x ^= x << 13
    x ^= x >> 17
    x ^= x << 5
    seed = x
    return Float32(Int(x >> 8)) * Float32(1.0 / 8388608.0) - 1.0


def fill_case(mut buf: List[Float32], idx: Int, mut seed: UInt32):
    """Impulse, all-ones, alternating-sign, then random cases, as `fill_case` in the Rust test."""
    var n = len(buf)
    if idx < n:
        buf[idx] = 1.0
        return
    if idx == n:
        for k in range(n):
            buf[k] = 1.0
        return
    if idx == n + 1:
        for k in range(n):
            buf[k] = 1.0 if k % 2 == 0 else -1.0
        return
    for k in range(n):
        buf[k] = next_unit(seed)


def raw_win_long() -> List[Float64]:
    var sin_odd = sin_odd_72_table()
    var w = zeros64(36)
    for i in range(18):
        w[i] = sin_odd[i]
        w[35 - i] = sin_odd[i]
    return w^


def raw_win_start() -> List[Float64]:
    var sin_odd = sin_odd_72_table()
    var w = zeros64(36)
    for i in range(18):
        w[i] = sin_odd[i]
    for i in range(18, 24):
        w[i] = 1.0
    for j in range(6):
        w[24 + j] = sin_odd[16 - 3 * j]
    return w^


def raw_win_stop() -> List[Float64]:
    var sin_odd = sin_odd_72_table()
    var w = zeros64(36)
    for j in range(6):
        w[6 + j] = sin_odd[3 * j + 1]
    for i in range(12, 18):
        w[i] = 1.0
    for i in range(18, 36):
        w[i] = sin_odd[35 - i]
    return w^


def test_dct32_matches_direct_reference_and_preserves_positive_zero() raises:
    var tabs = build_tables()
    var refc = ref_cos_64()
    var seed: UInt32 = 0x12345678
    for idx in range(98):
        var sf = zeros32(32)
        fill_case(sf, idx, seed)
        var s = List[Float64]()
        for k in range(32):
            s.append(Float64(sf[k]))
        var g = dct32(tabs, s)
        for i in range(32):
            var want: Float32 = 0.0
            for k in range(32):
                var m = (i * (2 * k + 1)) & 127
                if m > 64:
                    m = 128 - m
                var c: Float32
                if m > 32:
                    c = -refc[64 - m]
                else:
                    c = refc[m]
                want += sf[k] * c
            var d = g[i] - want
            assert_true(d >= Float32(-4e-6) and d <= Float32(4e-6), "dct32 mismatch")

    var zin = zeros64(32)
    var zout = dct32(tabs, zin)
    for v in zout:
        assert_true(bitcast[DType.uint32](v) == 0, "dct32 zero input must give +0.0")

    var st = new_polyphase_state()
    var zsub = zeros32(576)
    var pcm = zeros32(576)
    polyphase_synthesis(tabs, st, zsub, pcm)
    for v in pcm:
        assert_true(bitcast[DType.uint32](v) == 0, "polyphase zero input must give +0.0")


def test_imdct36_matches_direct_reference_across_windows_and_zero() raises:
    var tabs = build_tables()
    var seed: UInt32 = 0x9E3779B9
    var raws = List[List[Float64]]()
    raws.append(raw_win_long())
    raws.append(raw_win_start())
    raws.append(raw_win_stop())
    var secs = List[List[Float64]]()
    secs.append(tabs.win_long.copy())
    secs.append(tabs.win_start.copy())
    secs.append(tabs.win_stop.copy())

    for wi in range(3):
        var raw = raws[wi].copy()
        var sec = secs[wi].copy()
        for idx in range(52):
            var sub = zeros32(18)
            var ov = zeros32(18)
            fill_case(sub, idx, seed)
            if idx >= 20:
                for i in range(18):
                    ov[i] = next_unit(seed)
            var orig = sub.copy()
            var orig_ov = ov.copy()
            var tmp = zeros32(36)
            imdct36_window(tabs, sub, 0, sec, ov, 0)
            for i in range(18):
                var f = 2 * (i + 9) + 19
                for k in range(18):
                    tmp[i + 9] += orig[k] * cos_pi_72(tabs, f * (2 * k + 1))
            for j in range(9):
                tmp[8 - j] = -tmp[9 + j]
                tmp[27 + j] = tmp[26 - j]
            for i in range(18):
                var ds = sub[i] - (tmp[i] * Float32(raw[i]) + orig_ov[i])
                var dov = ov[i] - tmp[i + 18] * Float32(raw[i + 18])
                assert_true(
                    ds >= Float32(-2e-6) and ds <= Float32(2e-6)
                    and dov >= Float32(-2e-6) and dov <= Float32(2e-6),
                    "imdct36 mismatch",
                )

        var zs = zeros32(18)
        var zo = zeros32(18)
        imdct36_window(tabs, zs, 0, sec, zo, 0)
        for v in zs:
            assert_true(bitcast[DType.uint32](v) == 0, "imdct36 zero input must give +0.0")
        for v in zo:
            assert_true(bitcast[DType.uint32](v) == 0, "imdct36 zero overlap must give +0.0")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
