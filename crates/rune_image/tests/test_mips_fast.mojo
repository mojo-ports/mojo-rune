# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/mips_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Part 72.5: `mips` fast-path tests (6 upstream tests, all 6 ported here).

Ported: `alpha_pair_opaque_mask_and_swar_lane_coverage` (uses `ALPHA_PAIR_OPAQUE` and
`is_opaque_swar` from `mips/mod.mojo`), `premul_swar_matches_scalar_all_alphas_and_pair_combinations`
(the always-alive `build_mip0` and the one-argument `premul_rgba_in_place` from `mips/build.mojo`),
`mip_chain_and_rgb_expansion_reject_invalid_dimensions` and
`mip_chain_from_owned_parity_across_shapes_and_alpha_patterns` (the always-alive
`mip_chain_with_options` and `mip_chain_from_owned` in `mips/mod.mojo`). The Rust `alive` arguments
are dropped (Mojo 1.3 has no closures, and the Mojo path is always alive). The parity test compares
levels 2 and up by building them with `build_sub_mips` from mip 1 (when eager) or mip 0, since the
Mojo chain builds those levels lazily. The scalar oracle `ref_premul_rgba` follows the Rust one line
for line, using the `srgb_table` helpers, so it shares their arithmetic.

Added in 72.5 (the last 2 tests): `test_mip_chain_from_owned_alive_cancellation_stops_early` and
`test_downsample_rgb_identity_alive_cancels`, which use `PollBudget` from `mips/mod.mojo` in place of
Rust's `alive` closure and `AtomicUsize`. The RGB test covers identity sizes only; its area path is not ported.

Run with `pixi run mojo run --Werror --fp-mode contract=off -I crates -I port` on this file.
"""

from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_image.lib import ColorGamut, MAX_SIDE
from rune_image.decoded import Mip, MipChain
from rune_image.mips.build import build_mip0, premul_rgba_in_place
from rune_image.mips.srgb import srgb_table
from rune_image.mips.mod import (
    ALPHA_PAIR_OPAQUE,
    is_opaque_swar,
    le_u64_at,
    build_sub_mips,
    downsample_rgb_to_rgba_with_max_source,
    find_non_opaque_offset,
    mip_chain_from_owned,
    mip_chain_with_options,
    rgba_chunk_bytes,
    PollBudget,
    mip_chain_from_owned_alive,
    downsample_rgb_to_rgba_with_max_source_alive,
)


def next_byte(mut state: UInt64) -> UInt8:
    """Xorshift64 step, as the Rust `next_byte` helper."""
    var x = state
    x ^= x << 13
    x ^= x >> 7
    x ^= x << 17
    state = x
    return UInt8((x >> 24) & 0xFF)


def ref_premul_rgba(src: List[UInt8]) -> Tuple[List[UInt8], Bool]:
    """Scalar reference for the premultiply loop: returns `(out, has_alpha)`."""
    var srgb = srgb_table()
    var out = src.copy()
    var has_alpha = False
    var n = len(out) // 4
    for p in range(n):
        var b = p * 4
        var a = out[b + 3]
        if a == 255:
            continue
        has_alpha = True
        if a == 0:
            out[b] = 0
            out[b + 1] = 0
            out[b + 2] = 0
            out[b + 3] = 0
            continue
        var a32 = Int(a)
        for c in range(3):
            var lin = UInt16((Int(srgb.decode_u16[Int(out[b + c])]) * a32 + 127) // 255)
            out[b + c] = srgb.encode_u16(lin, a)
    return (out^, has_alpha)


def same_bytes(a: List[UInt8], b: List[UInt8]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def test_premul_swar_matches_scalar_all_alphas_and_pair_combinations() raises:
    var alphas: List[UInt8] = [0, 1, 2, 64, 127, 128, 192, 254, 255]
    var pairs = List[UInt8]()
    var seed: UInt64 = 0x9E3779B97F4A7C15
    for i in range(len(alphas)):
        var a0 = alphas[i]
        for j in range(len(alphas)):
            var a1 = alphas[j]
            var r0 = UInt8(100) if a0 == 0 else next_byte(seed)
            var g0 = UInt8(150) if a0 == 0 else next_byte(seed)
            var b0 = UInt8(200) if a0 == 0 else next_byte(seed)
            var r1 = UInt8(210) if a1 == 0 else next_byte(seed)
            var g1 = UInt8(120) if a1 == 0 else next_byte(seed)
            var b1 = UInt8(45) if a1 == 0 else next_byte(seed)
            pairs.extend([r0, g0, b0, a0, r1, g1, b1, a1])

    var expected = ref_premul_rgba(pairs)
    var w = len(pairs) // 4
    var built = build_mip0(w, 1, pairs)
    assert_equal(built[1], expected[1])
    assert_true(same_bytes(built[0].pixels, expected[0]), "pair sweep pixels differ")

    # Sweep every alpha 0..=255 in both pair lanes and in a trailing 1-pixel tail.
    var rgbs: List[UInt8] = [0, 0, 0, 100, 150, 200, 255, 1, 128, 255, 255, 255]
    for s in range(4):
        for a in range(256):
            for count in [1, 2, 3, 5]:
                var src = List[UInt8]()
                for idx in range(count):
                    var px_a = a if idx % 2 == 0 else 255 - a
                    src.extend([rgbs[s * 3], rgbs[s * 3 + 1], rgbs[s * 3 + 2], UInt8(px_a)])
                var ref_px = ref_premul_rgba(src)
                var got_mip = build_mip0(count, 1, src)
                assert_equal(got_mip[1], ref_px[1])
                assert_true(same_bytes(got_mip[0].pixels, ref_px[0]), "build_mip0 pixels differ")

                var in_place = src.copy()
                var got_ip = premul_rgba_in_place(in_place)
                assert_equal(got_ip, ref_px[1])
                assert_true(same_bytes(in_place, ref_px[0]), "in-place pixels differ")


def wrap_add_mod255(v: Int, k: Int) -> UInt8:
    """Rust `v.wrapping_add(k) % 255` for a `u8` value."""
    return UInt8(((v + k) % 256) % 255)


def test_alpha_pair_opaque_mask_and_swar_lane_coverage() raises:
    var opaque_pair: List[UInt8] = [0x01, 0x23, 0x45, 0xFF, 0x67, 0x89, 0xAB, 0xFF]
    assert_equal(le_u64_at(opaque_pair, 0) & ALPHA_PAIR_OPAQUE, ALPHA_PAIR_OPAQUE)
    var zero_pair: List[UInt8] = [0xFE, 0xDC, 0xBA, 0x00, 0x98, 0x76, 0x54, 0x00]
    assert_equal(le_u64_at(zero_pair, 0) & ALPHA_PAIR_OPAQUE, UInt64(0))

    for slot in [3, 7]:
        for a in range(255):
            var pair = opaque_pair.copy()
            pair[slot] = UInt8(a)
            assert_true(
                (le_u64_at(pair, 0) & ALPHA_PAIR_OPAQUE) != ALPHA_PAIR_OPAQUE,
                "alpha must not match ALPHA_PAIR_OPAQUE",
            )

    assert_true(is_opaque_swar(List[UInt8]()))
    for n_px in range(1, 10):
        var buf = List[UInt8]()
        for i in range(n_px):
            var base = (i * 19) % 256
            buf.extend([UInt8(base), UInt8(((base + 7) % 256) & 0xFE), UInt8(0xFE), UInt8(255)])
        assert_true(is_opaque_swar(buf), "all-opaque slice flagged non-opaque")

        for px in range(n_px):
            for a in [0, 1, 127, 128, 254]:
                var mutated = buf.copy()
                mutated[px * 4 + 3] = UInt8(a)
                assert_false(is_opaque_swar(mutated), "slice missed a non-opaque alpha")

    # Distinct non-alpha bytes across 0x00..=0xfe in all 12 RGB lanes never trigger false positives.
    for v in range(255):
        var block: List[UInt8] = [
            UInt8(v), wrap_add_mod255(v, 1), wrap_add_mod255(v, 2), 255,
            wrap_add_mod255(v, 3), wrap_add_mod255(v, 4), wrap_add_mod255(v, 5), 255,
            wrap_add_mod255(v, 6), wrap_add_mod255(v, 7), wrap_add_mod255(v, 8), 255,
            wrap_add_mod255(v, 9), wrap_add_mod255(v, 10), wrap_add_mod255(v, 11), 255,
        ]
        assert_true(is_opaque_swar(block), "false non-opaque hit for RGB seed")


def zero_bytes(n: Int) -> List[UInt8]:
    var out = List[UInt8](capacity=n)
    for _ in range(n):
        out.append(UInt8(0))
    return out^


def chain_level(chain: MipChain, lv: Int) raises -> Mip:
    """Level `lv` of a chain: stored levels 0 and 1, lower levels built with `build_sub_mips`."""
    if lv == 0:
        return chain.mip0.copy()
    if chain.has_mip1:
        if lv == 1:
            return chain.mip1.copy()
        var from_mip1 = build_sub_mips(chain.mip1)
        return from_mip1[lv - 2].copy()
    var from_mip0 = build_sub_mips(chain.mip0)
    return from_mip0[lv - 1].copy()


def test_mip_chain_and_rgb_expansion_reject_invalid_dimensions() raises:
    var cases: List[Tuple[Int, Int, Int]] = [(0, 0, 0), (0, 4, 0), (4, 0, 0), (2, 2, 12), (2, 2, 20)]
    for with_mips in [False, True]:
        for c in cases:
            var raised = False
            try:
                _ = mip_chain_from_owned(c[0], c[1], zero_bytes(c[2]), ColorGamut.Srgb, with_mips)
            except:
                raised = True
            assert_true(raised, "expected Err for owned chain")

    var raised_mip0 = False
    try:
        _ = build_mip0(0, 0, List[UInt8]())
    except:
        raised_mip0 = True
    assert_true(raised_mip0, "expected Err for build_mip0 of an empty image")

    var rgb_cases: List[Tuple[Int, Int, Int]] = [(0, 0, 0), (0, 1, 0), (1, 0, 0), (3, 1, 6), (3, 1, 12)]
    for c in rgb_cases:
        var raised_rgb = False
        try:
            _ = downsample_rgb_to_rgba_with_max_source(c[0], c[1], zero_bytes(c[2]), c[0], c[1], MAX_SIDE)
        except:
            raised_rgb = True
        assert_true(raised_rgb, "expected RGB Err")


def test_mip_chain_from_owned_parity_across_shapes_and_alpha_patterns() raises:
    var shapes: List[Tuple[Int, Int]] = [(1, 1), (3, 1), (5, 1), (4, 4), (7, 5), (17, 13), (8, 130)]
    var seed: UInt64 = 0xD1B5_4A32_D192_ED03
    for shape in shapes:
        var w = shape[0]
        var h = shape[1]
        var n_px = w * h
        var opaque = List[UInt8]()
        for i in range(n_px):
            opaque.extend([UInt8(i & 254), UInt8((i * 7) & 254), UInt8(0xFE), UInt8(255)])
        var transparent_dirty = List[UInt8]()
        for _ in range(n_px):
            transparent_dirty.extend([UInt8(100), UInt8(150), UInt8(200), UInt8(0)])

        var split_alpha = opaque.copy()
        var split_row = 64 if h > 64 else h // 2
        var split_px = split_row * w
        for i in range(split_px, n_px):
            split_alpha[i * 4 + 3] = UInt8((i % 254) + 1)

        var last_px_alpha = opaque.copy()
        last_px_alpha[n_px * 4 - 1] = 254

        var all_alphas = List[UInt8]()
        for i in range(n_px):
            var a: UInt8
            if i < 256:
                a = UInt8(i)
            else:
                var sel = next_byte(seed) % 4
                if sel == 0:
                    a = 0
                elif sel == 1:
                    a = 255
                else:
                    a = next_byte(seed)
            all_alphas.extend([next_byte(seed), next_byte(seed), next_byte(seed), a])

        var patterns: List[List[UInt8]] = [opaque^, transparent_dirty^, split_alpha^, last_px_alpha^, all_alphas^]
        for pat_idx in range(len(patterns)):
            var src = patterns[pat_idx].copy()
            var ref_px = ref_premul_rgba(src)
            for with_mips in [False, True]:
                var borrowed = mip_chain_with_options(w, h, src, ColorGamut.Srgb, with_mips)
                var owned = mip_chain_from_owned(w, h, src.copy(), ColorGamut.Srgb, with_mips)
                assert_equal(owned.opaque, not ref_px[1])
                assert_equal(owned.opaque, borrowed.opaque)
                assert_equal(owned.mips.is_single_level(), not with_mips)
                assert_equal(owned.mips.len(), borrowed.mips.len())
                assert_true(same_bytes(owned.mips.mip0.pixels, ref_px[0]), "owned mip 0 differs from reference")
                for lv in range(borrowed.mips.len()):
                    var ol = chain_level(owned.mips, lv)
                    var bl = chain_level(borrowed.mips, lv)
                    assert_equal(ol.width, bl.width)
                    assert_equal(ol.height, bl.height)
                    assert_true(same_bytes(ol.pixels, bl.pixels), "owned and borrowed level pixels differ")

    # Exact chunk-offset detection for find_non_opaque_chunk.
    var stride = rgba_chunk_bytes(8)
    var img = List[UInt8](capacity=8 * 130 * 4)
    for _ in range(8 * 130 * 4):
        img.append(UInt8(255))
    assert_equal(find_non_opaque_offset(img, stride), -1)
    img[2 * stride + 3] = 200
    assert_equal(find_non_opaque_offset(img, stride), 2 * stride)
    img[stride + 7] = 0
    assert_equal(find_non_opaque_offset(img, stride), stride)


def test_mip_chain_from_owned_alive_cancellation_stops_early() raises:
    """Rust `mip_chain_from_owned_alive_cancellation_stops_early`, with `PollBudget` for `alive`."""
    var w = 8
    var h = 192
    var opaque = List[UInt8](capacity=w * h * 4)
    for _ in range(w * h * 4):
        opaque.append(UInt8(255))

    # Opaque with mips: 1 entry poll + 3 scan-chunk polls = 4 total.
    for limit in range(4):
        var b = PollBudget(limit)
        var res = mip_chain_from_owned_alive(w, h, opaque.copy(), ColorGamut.Srgb, True, b)
        assert_false(Bool(res), "opaque limit must cancel")
        assert_equal(b.calls, limit + 1)
    var b_ok = PollBudget(4)
    var ok = mip_chain_from_owned_alive(w, h, opaque.copy(), ColorGamut.Srgb, True, b_ok)
    assert_true(Bool(ok), "4 polls suffice for opaque 8x192")
    assert_true(ok.value().opaque)
    assert_equal(b_ok.calls, 4)

    # Translucent (alpha only in chunk 2): 1 entry + 3 scan + 3 mip1 strips + 1 premul = 8.
    var tail_alpha = opaque.copy()
    tail_alpha[2 * rgba_chunk_bytes(w) + 3] = 128
    for limit in range(8):
        var b = PollBudget(limit)
        var res = mip_chain_from_owned_alive(w, h, tail_alpha.copy(), ColorGamut.Srgb, True, b)
        assert_false(Bool(res), "translucent limit must cancel")
        assert_equal(b.calls, limit + 1)
    var b_tr = PollBudget(8)
    var ok_tr = mip_chain_from_owned_alive(w, h, tail_alpha.copy(), ColorGamut.Srgb, True, b_tr)
    assert_true(Bool(ok_tr), "8 polls suffice for translucent 8x192")
    assert_false(ok_tr.value().opaque)
    assert_equal(b_tr.calls, 8)

    # Without mips: 1 entry + 1 premul entry + 2 chunk polls = 4 total.
    for limit in range(4):
        var b = PollBudget(limit)
        var res = mip_chain_from_owned_alive(w, h, tail_alpha.copy(), ColorGamut.Srgb, False, b)
        assert_false(Bool(res), "no-mips limit must cancel")
        assert_equal(b.calls, limit + 1)
    var b_single = PollBudget(4)
    var ok_single = mip_chain_from_owned_alive(w, h, tail_alpha.copy(), ColorGamut.Srgb, False, b_single)
    assert_true(Bool(ok_single), "4 polls suffice for no-mips 8x192")
    assert_false(ok_single.value().opaque)
    assert_equal(b_single.calls, 4)


def test_downsample_rgb_identity_alive_cancels() raises:
    """Rust `downsample_rgb_to_rgba_identity_matches_scalar_and_cancels`, identity sizes only."""
    var n_px = 5 * 192
    var rgb = List[UInt8](capacity=n_px * 3)
    for i in range(n_px * 3):
        rgb.append(UInt8(i % 251))

    # 5x192 spans 3 64-row chunks: 1 entry poll + 2 chunk-boundary polls = 3 total.
    for limit in range(3):
        var b = PollBudget(limit)
        var res = downsample_rgb_to_rgba_with_max_source_alive(5, 192, rgb, 5, 192, MAX_SIDE, b)
        assert_false(Bool(res), "RGB 1:1 limit must cancel")
        assert_equal(b.calls, limit + 1)
    var b_ok = PollBudget(3)
    var got = downsample_rgb_to_rgba_with_max_source_alive(5, 192, rgb, 5, 192, MAX_SIDE, b_ok).value().copy()
    assert_equal(b_ok.calls, 3)
    assert_equal(len(got), n_px * 4)
    for p in range(n_px):
        for c in range(3):
            assert_equal(Int(got[p * 4 + c]), Int(rgb[p * 3 + c]))
        assert_equal(Int(got[p * 4 + 3]), 255)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
