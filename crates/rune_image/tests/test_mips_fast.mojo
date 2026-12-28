# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/mips_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Part 72.5: `mips` fast-path tests (6 upstream tests, 2 ported here, 4 markers left).

Ported: `alpha_pair_opaque_mask_and_swar_lane_coverage` (uses `ALPHA_PAIR_OPAQUE` and
`is_opaque_swar` from `mips/mod.mojo`) and `premul_swar_matches_scalar_all_alphas_and_pair_combinations`. It uses the always-alive
`build_mip0` and the one-argument `premul_rgba_in_place` from `mips/build.mojo`. The Rust
`premul_rgba_in_place(buf, 4, alive)` stride and `alive` arguments are dropped (Mojo 1.3 has no
closures, and the Mojo path is always alive). The scalar oracle `ref_premul_rgba` follows the
Rust one line for line, using the `srgb_table` helpers, so it shares their arithmetic.

Not ported (4 markers, each with its reason):
- `mip_chain_and_rgb_expansion_reject_invalid_dimensions`: needs `mip_chain_from_owned_alive` and
  `downsample_rgb_to_rgba_with_max_source_alive`, which are not in `mips/mod.mojo` yet (the
  alive-closure entry points, parts 72.7 to 72.30).
- `mip_chain_from_owned_parity_across_shapes_and_alpha_patterns`: needs `mip_chain_from_owned_alive`.
- `mip_chain_from_owned_alive_cancellation_stops_early`: needs an `alive` closure; Mojo 1.3 has none.
- `downsample_rgb_to_rgba_identity_matches_scalar_and_cancels`: needs `downsample_rgb_to_rgba_with_max_source_alive`
  and cancellation polls via `AtomicUsize`, which need threads or an alive closure.

Run with `pixi run mojo run --Werror --fp-mode contract=off -I crates -I port` on this file.
"""

from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_image.mips.build import build_mip0, premul_rgba_in_place
from rune_image.mips.srgb import srgb_table
from rune_image.mips.mod import ALPHA_PAIR_OPAQUE, is_opaque_swar, le_u64_at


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


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
