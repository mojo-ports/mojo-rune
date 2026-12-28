# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-staging/src/buffer_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Upstream has 10 tests. Here:
# - Pure tests (6): next_growth_capacity, padded_row_bytes, unpad_rows, try_unpad_rows,
#   shrink_plan, cooldown_state_*.
# - GPU-free analogs (3): the GrowBuffer and Readback tests that need a Device run on the
#   size-only stand-in. The Rust versions return early without a GPU.
#   grow_buffer_steps_1_5x_above_512k, grow_buffer_cooldown_defers_live_2x_shrink,
#   readback_row_bytes_saturates (analog: row_bytes on a Readback built without a device).
# Also ported in slice 4 (direct.mojo): stream_transformed_strips_matches_full_pack_across_
# boundaries_and_transforms, run here through the StripStream cursor (10 of 10 buffer tests).
from std.testing import TestSuite, assert_true, assert_equal
from rune_staging.direct import (
    ROW_COPY,
    ROW_FORCE_ALPHA,
    ROW_SWAP_RB,
    ROW_SWAP_RB_FORCE_ALPHA,
    STACK_STRIP_BYTES,
    StripStream,
    pack_rows_transformed,
)
from rune_staging.buffer import (
    COOLDOWN_SHRINK_TICKS,
    GROW_GEOMETRIC_THRESHOLD_BYTES,
    GROW_MIN_ITEM_QUANTUM,
    CooldownState,
    CooldownEvent,
    GrowBuffer,
    Readback,
    ShrinkPlan,
    PLAN_NONE,
    PLAN_IMMEDIATE,
    PLAN_COOLDOWN,
    shrink_plan,
    next_growth_capacity,
    padded_row_bytes,
    try_unpad_rows,
    unpad_rows,
)


def _bytes(vals: List[UInt8]) -> List[UInt8]:
    return vals.copy()


def _same(a: List[UInt8], b: List[UInt8]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def _head(data: List[UInt8], n: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(min(n, len(data))):
        out.append(data[i])
    return out^


def _unpad_data() -> List[UInt8]:
    return [1, 2, 3, 4, 9, 9, 9, 9, 5, 6, 7, 8, 9, 9, 9, 9]


def _check_stride_case(stride: UInt64, cur: UInt64, count: UInt64, expected: UInt64) raises:
    assert_true(cur * stride >= GROW_GEOMETRIC_THRESHOLD_BYTES)
    var nxt = next_growth_capacity(cur, count, stride)
    assert_equal(nxt, expected)
    assert_equal(nxt % GROW_MIN_ITEM_QUANTUM, 0)
    assert_true(nxt < _pow2_ceil(count))


def _pow2_ceil(x: UInt64) -> UInt64:
    var p: UInt64 = 1
    while p < x:
        p = p << 1
    return p


def test_next_growth_capacity_preserves_pow2_below_512k_and_uses_1_5x_above() raises:
    var stride: UInt64 = 128

    # Below 512 KiB: strict power-of-two doubling.
    assert_equal(next_growth_capacity(64, 65, stride), 128)
    assert_equal(next_growth_capacity(256, 257, stride), 512)
    assert_equal(next_growth_capacity(512, 1000, stride), 1024)
    assert_equal(next_growth_capacity(2048, 2049, stride), 4096)

    # Cold jumps from below 512 KiB up to 1 MiB preserve power-of-two targets.
    assert_equal(next_growth_capacity(256, 6000, stride), 8192)
    assert_equal(next_growth_capacity(256, 8192, stride), 8192)

    # At/above 512 KiB: 1.5x steps rounded to 256-item multiples, capped at next_power_of_two.
    assert_equal(next_growth_capacity(4096, 4097, stride), 6144)
    assert_equal(next_growth_capacity(6144, 6145, stride), 8192)
    assert_equal(next_growth_capacity(6144, 8200, stride), 9216)
    assert_equal(next_growth_capacity(9216, 9217, stride), 13824)

    # Crossing 1 MiB steps to 1.5 MiB (12288) instead of 2 MiB (16384).
    assert_equal(next_growth_capacity(8192, 8193, stride), 12288)
    assert_equal(next_growth_capacity(8192, 8200, stride), 12288)
    assert_equal(next_growth_capacity(12288, 12289, stride), 16384)
    assert_equal(next_growth_capacity(12288, 16000, stride), 16384)
    assert_equal(next_growth_capacity(16384, 16385, stride), 24576)

    # Large buffers stay capped at next_power_of_two().
    assert_equal(next_growth_capacity(1536000, 1600000, stride), 2097152)
    assert_equal(UInt64(2097152) * stride, UInt64(256) << 20)

    # Cold jump from 256 slots directly to 8200 lands at 12288; 16000 lands at 16384.
    assert_equal(next_growth_capacity(256, 8200, stride), 12288)
    assert_equal(next_growth_capacity(256, 16000, stride), 16384)

    # Clean 256-item multiples hold across other strides at/above the 512 KiB threshold.
    # (stride, cur, count, expected): 16/32768/32769 -> 49152, 32/16384/16385 -> 24576,
    # 48/16384/16385 -> 24576, 64/8192/8193 -> 12288, 256/2048/2049 -> 3072.
    _check_stride_case(16, 32768, 32769, 49152)
    _check_stride_case(32, 16384, 16385, 24576)
    _check_stride_case(48, 16384, 16385, 24576)
    _check_stride_case(64, 8192, 8193, 12288)
    _check_stride_case(256, 2048, 2049, 3072)
    # 48-byte stride right above 512 KiB caps cleanly at 16384.
    assert_equal(next_growth_capacity(10923, 10924, 48), 16384)

    # Overflow and degenerate inputs never wrap or panic.
    var huge: UInt64 = (UInt64(0xFFFFFFFFFFFFFFFF) >> 1) + 2
    assert_equal(next_growth_capacity(4, huge, 16), huge)
    assert_equal(next_growth_capacity(4, 100, 0), 100)
    assert_equal(next_growth_capacity(4, 0, 128), 0)


def test_padded_row_bytes_aligns_to_wgpu_copy_alignment() raises:
    var align: UInt32 = 256
    assert_equal(padded_row_bytes(0, 4), 0)
    assert_equal(padded_row_bytes(1, 4), align)
    assert_equal(padded_row_bytes(64, 4), 256)
    assert_equal(padded_row_bytes(65, 4), 512)
    assert_equal(padded_row_bytes(37, 4), align)
    assert_equal(padded_row_bytes(2048, 1), 2048)


def test_unpad_rows_strips_trailing_padding() raises:
    var data = _unpad_data()
    assert_true(_same(unpad_rows(data, 4, 2, 8), [1, 2, 3, 4, 5, 6, 7, 8]))
    assert_true(_same(unpad_rows(_head(data, 8), 4, 1, 8), [1, 2, 3, 4]))
    var empty = List[UInt8]()
    assert_true(len(unpad_rows(empty, 4, 0, 256)) == 0)


def test_try_unpad_rows_handles_padding_short_and_overlapping_rows() raises:
    var data = _unpad_data()
    var r1 = try_unpad_rows(data, 4, 2, 8)
    assert_true(r1 and _same(r1.value(), [1, 2, 3, 4, 5, 6, 7, 8]))
    var r2 = try_unpad_rows(_head(data, 8), 4, 3, 8)
    assert_true(r2 and _same(r2.value(), [1, 2, 3, 4]))
    var r3 = try_unpad_rows(data, 0, 3, 8)
    assert_true(r3 and len(r3.value()) == 0)
    var empty = List[UInt8]()
    var r4 = try_unpad_rows(empty, 4, 0, 256)
    assert_true(r4 and len(r4.value()) == 0)
    var r5 = try_unpad_rows(_head(data, 3), 4, 1, 8)
    assert_true(r5 and len(r5.value()) == 0)
    # Overlapping stride (padded_row < row_bytes) still reserves exact output capacity.
    var overlap: List[UInt8] = [1, 2, 3, 4, 5, 6]
    var r6 = try_unpad_rows(overlap, 4, 3, 1)
    assert_true(r6 and _same(r6.value(), [1, 2, 3, 4, 2, 3, 4, 5, 3, 4, 5, 6]))
    var r7 = try_unpad_rows(overlap, 4, 3, 0)
    assert_true(r7 and _same(r7.value(), [1, 2, 3, 4, 1, 2, 3, 4, 1, 2, 3, 4]))


def test_shrink_plan_distinguishes_immediate_4x_cooldown_2x_and_floor() raises:
    var stride: UInt64 = 128
    var min_bytes: UInt64 = 256 * stride  # 32 KiB

    # >= 4x: immediate shrink to 2048 items.
    var p = shrink_plan(2 << 20, 2000 * 128, min_bytes, 0, stride)
    assert_equal(Int(p.kind), Int(PLAN_IMMEDIATE))
    assert_equal(p.cap, 2048)
    # 2x..4x (pow2 target = 1 MiB): cooldown shrink to 8192 items.
    p = shrink_plan(2 << 20, 600 << 10, min_bytes, 0, stride)
    assert_equal(Int(p.kind), Int(PLAN_COOLDOWN))
    assert_equal(p.cap, 8192)
    # 1 MiB buffer holding 260 KiB or 500 KiB: cooldown shrink to 4096.
    p = shrink_plan(1 << 20, 260 << 10, min_bytes, 0, stride)
    assert_equal(Int(p.kind), Int(PLAN_COOLDOWN))
    assert_equal(p.cap, 4096)
    p = shrink_plan(1 << 20, 500 << 10, min_bytes, 0, stride)
    assert_equal(Int(p.kind), Int(PLAN_COOLDOWN))
    assert_equal(p.cap, 4096)
    # 1 MiB buffer past half: no shrink.
    p = shrink_plan(1 << 20, (512 << 10) + 1, min_bytes, 0, stride)
    assert_equal(Int(p.kind), Int(PLAN_NONE))
    # Exact 4x boundary shrinks immediately; 1 byte past enters 2x cooldown.
    p = shrink_plan(256 << 10, 64 << 10, min_bytes, 0, stride)
    assert_equal(Int(p.kind), Int(PLAN_IMMEDIATE))
    assert_equal(p.cap, 512)
    p = shrink_plan(256 << 10, (64 << 10) + 1, min_bytes, 0, stride)
    assert_equal(Int(p.kind), Int(PLAN_COOLDOWN))
    assert_equal(p.cap, 1024)
    # Zero used clamps to the min_bytes floor (256 items); stops once at floor.
    p = shrink_plan(2 << 20, 0, min_bytes, 0, stride)
    assert_equal(Int(p.kind), Int(PLAN_IMMEDIATE))
    assert_equal(p.cap, 256)
    p = shrink_plan(min_bytes, 0, min_bytes, 0, stride)
    assert_equal(Int(p.kind), Int(PLAN_NONE))
    # Self min_bytes overrides a smaller caller floor; zero stride and overflow give None.
    p = shrink_plan(128 << 10, 0, 1024, 64 << 10, stride)
    assert_equal(Int(p.kind), Int(PLAN_COOLDOWN))
    assert_equal(p.cap, 512)
    p = shrink_plan(256 << 10, 0, 1024, 64 << 10, stride)
    assert_equal(Int(p.kind), Int(PLAN_IMMEDIATE))
    assert_equal(p.cap, 512)
    assert_equal(Int(shrink_plan(2 << 20, 0, min_bytes, 0, 0).kind), Int(PLAN_NONE))
    assert_equal(Int(shrink_plan(2 << 20, 0xFFFFFFFFFFFFFFFF, min_bytes, 0, stride).kind), Int(PLAN_NONE))
    # Non-power-of-two stride rounds item capacity up so all used bytes still fit.
    var q = shrink_plan(98304, 4800, 4096, 0, 48)
    assert_equal(Int(q.kind), Int(PLAN_IMMEDIATE))
    assert_true(q.cap * 48 >= 4800 and q.cap * 48 < 98304)


def test_cooldown_state_stays_warm_for_three_ticks_resets_on_burst_and_defers_live_shrink() raises:
    assert_equal(Int(COOLDOWN_SHRINK_TICKS), 4)
    var cur: UInt64 = 1 << 20
    var st = CooldownState.active()

    # 1..=3 quiet trim ticks stay warm without shrinking.
    for expected in range(1, Int(COOLDOWN_SHRINK_TICKS)):
        assert_true(st.step(CooldownEvent.trim_tick(True, 4096, True)) is None)
        assert_true(st == CooldownState.quiet(UInt8(expected)))

    # Demand at or below half preserves the streak; burst above half resets.
    assert_true(st.step(CooldownEvent.demand(4096, cur // 2, cur, 0, 128)) is None)
    assert_true(st == CooldownState.quiet(3))
    assert_true(st.step(CooldownEvent.demand(4097, cur // 2 + 1, cur, 0, 128)) is None)
    assert_true(st == CooldownState.active())

    # An ineligible trim tick or reallocation also resets to Active.
    _ = st.step(CooldownEvent.trim_tick(True, 4096, True))
    assert_true(st.step(CooldownEvent.trim_tick(False, 0, False)) is None)
    assert_true(st == CooldownState.active())
    _ = st.step(CooldownEvent.trim_tick(True, 4096, True))
    assert_true(st.step(CooldownEvent.reallocated()) is None)
    assert_true(st == CooldownState.active())

    # 4 consecutive quiet ticks with live data arm ReadyToShrink(4096); next quiet demand shrinks.
    for expected in range(1, Int(COOLDOWN_SHRINK_TICKS)):
        assert_true(st.step(CooldownEvent.trim_tick(True, 4096, True)) is None)
        assert_true(st == CooldownState.quiet(UInt8(expected)))
    assert_true(st.step(CooldownEvent.trim_tick(True, 4096, True)) is None)
    assert_true(st == CooldownState.ready(4096))
    var shrink = st.step(CooldownEvent.demand(2400, 2400 * 128, cur, 0, 128))
    assert_true(shrink and shrink.value() == 4096)
    assert_true(st == CooldownState.active())

    # A burst Demand while ReadyToShrink cancels the deferred shrink.
    for _ in range(Int(COOLDOWN_SHRINK_TICKS)):
        _ = st.step(CooldownEvent.trim_tick(True, 4096, True))
    assert_true(st == CooldownState.ready(4096))
    assert_true(st.step(CooldownEvent.demand(5000, 5000 * 128, cur, 0, 128)) is None)
    assert_true(st == CooldownState.active())

    # Empty trim (has_live == false) shrinks immediately on tick 4.
    for _ in range(1, Int(COOLDOWN_SHRINK_TICKS)):
        assert_true(st.step(CooldownEvent.trim_tick(True, 256, False)) is None)
    var empty_shrink = st.step(CooldownEvent.trim_tick(True, 256, False))
    assert_true(empty_shrink and empty_shrink.value() == 256)
    assert_true(st == CooldownState.active())


def test_grow_buffer_steps_1_5x_above_512k_instead_of_doubling_to_2m() raises:
    # GPU-free analog: size-only stand-in for the Rust Device-backed GrowBuffer.
    var stride: UInt64 = 128
    var min_bytes: UInt64 = 256 * stride

    var ramp = GrowBuffer(256, stride, 0)
    assert_true(ramp.ensure(4096))
    assert_equal(ramp.capacity, 4096)
    assert_equal(ramp.alloc_bytes, 512 << 10)

    assert_true(ramp.ensure(4097))
    assert_equal(ramp.capacity, 6144)
    assert_equal(ramp.alloc_bytes, 768 << 10)

    assert_true(ramp.ensure(8200))
    assert_equal(ramp.capacity, 9216)
    assert_equal(ramp.alloc_bytes, 9216 * 128)

    var crossing = GrowBuffer(256, stride, 0)
    assert_true(crossing.ensure(8192))
    assert_equal(crossing.capacity, 8192)
    assert_true(crossing.ensure(8193))
    assert_equal(crossing.capacity, 12288)
    assert_equal(crossing.alloc_bytes, 12288 * 128)
    assert_true(not crossing.shrink_if_oversized(8193 * 128, min_bytes))
    assert_true(crossing.shrink_if_oversized(0, min_bytes))
    assert_equal(crossing.capacity, 256)
    assert_equal(crossing.alloc_bytes, min_bytes)


def test_grow_buffer_cooldown_defers_live_2x_shrink_to_ensure_and_resets_on_burst() raises:
    # GPU-free analog: size-only stand-in for the Rust Device-backed GrowBuffer.
    var stride: UInt64 = 128
    var min_bytes: UInt64 = 256 * stride
    var buf = GrowBuffer(256, stride, 0)

    # Grow to 1 MiB (8192 items).
    assert_true(buf.ensure(6000))
    assert_equal(buf.capacity, 8192)
    assert_equal(buf.alloc_bytes, 1 << 20)
    assert_true(buf.cooldown == CooldownState.active())

    # Steady usage at 300 KiB (2400 items): ticks 1..=3 keep buffer warm.
    var quiet_used: UInt64 = 2400 * stride
    for expected in range(1, Int(COOLDOWN_SHRINK_TICKS)):
        assert_true(not buf.shrink_if_oversized(quiet_used, min_bytes))
        assert_equal(buf.capacity, 8192)
        assert_true(buf.cooldown == CooldownState.quiet(UInt8(expected)))

    # A transient burst above 512 KiB without reallocation resets cooldown.
    assert_true(not buf.ensure(5000))
    assert_true(buf.cooldown == CooldownState.active())

    # Quiet demand leaves the streak intact; tick 4 arms ReadyToShrink(4096) without replacing
    # the buffer; the next ensure shrinks 1 MiB -> 512 KiB before the upload.
    for expected in range(1, Int(COOLDOWN_SHRINK_TICKS)):
        assert_true(not buf.shrink_if_oversized(quiet_used, min_bytes))
        assert_true(buf.cooldown == CooldownState.quiet(UInt8(expected)))
        assert_true(not buf.ensure(2400))
        assert_true(buf.cooldown == CooldownState.quiet(UInt8(expected)))
    assert_true(not buf.shrink_if_oversized(quiet_used, min_bytes))
    assert_equal(buf.capacity, 8192)
    assert_true(buf.cooldown == CooldownState.ready(4096))
    assert_true(buf.ensure(2400))
    assert_equal(buf.capacity, 4096)
    assert_equal(buf.alloc_bytes, 512 << 10)
    assert_true(buf.cooldown == CooldownState.active())

    # Repeated trim at 300 KiB does not thrash.
    assert_true(not buf.shrink_if_oversized(quiet_used, min_bytes))
    assert_equal(buf.capacity, 4096)

    # Empty 2x slack (cur 64 KiB, min 32 KiB, used 0) shrinks immediately on tick 4.
    assert_true(buf.shrink_if_oversized(512 * stride, min_bytes))
    assert_equal(buf.capacity, 512)
    assert_equal(buf.alloc_bytes, 64 << 10)
    for expected in range(1, Int(COOLDOWN_SHRINK_TICKS)):
        assert_true(not buf.shrink_if_oversized(0, min_bytes))
        assert_true(buf.cooldown == CooldownState.quiet(UInt8(expected)))
    assert_true(buf.shrink_if_oversized(0, min_bytes))
    assert_equal(buf.capacity, 256)
    assert_equal(buf.alloc_bytes, min_bytes)
    assert_true(buf.cooldown == CooldownState.active())


def test_readback_row_bytes_saturates_instead_of_overflowing() raises:
    # GPU-free analog: Readback built without a device (size-only stand-in).
    assert_equal(Readback(64, 1, 4, 0).row_bytes(), 256)
    assert_equal(Readback(0, 1, 4, 0).row_bytes(), 0)
    var big = Readback(0xFFFFFFFF, 1, 0xFFFFFFFF, 0).row_bytes()
    assert_equal(big, UInt64(0xFFFFFFFF) * UInt64(0xFFFFFFFF))


def _ints_same(a: List[Int], b: List[Int]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def test_stream_transformed_strips_matches_full_pack_across_boundaries_and_transforms() raises:
    assert_equal(STACK_STRIP_BYTES, 16 * 1024)
    var transforms = List[UInt8]()
    transforms.append(ROW_COPY)
    transforms.append(ROW_SWAP_RB)
    transforms.append(ROW_FORCE_ALPHA)
    transforms.append(ROW_SWAP_RB_FORCE_ALPHA)
    # Each case: [row_bytes, rows, src_stride, expected strip heights...].
    var cases = List[List[Int]]()
    cases.append([4_000, 10, 4_016, 4, 4, 2])
    cases.append([4_096, 4, 4_128, 4])
    cases.append([STACK_STRIP_BYTES, 3, STACK_STRIP_BYTES + 12, 1, 1, 1])
    cases.append([STACK_STRIP_BYTES + 16, 3, STACK_STRIP_BYTES + 32, 1, 1, 1])
    cases.append([256, 1, 512, 1])

    for c in range(len(cases)):
        var row_bytes = cases[c][0]
        var rows = cases[c][1]
        var src_stride = cases[c][2]
        var expected_chunks = List[Int]()
        for k in range(3, len(cases[c])):
            expected_chunks.append(cases[c][k])
        var len_data = (rows - 1) * src_stride + row_bytes
        var data = List[UInt8]()
        var pat: List[UInt8] = [0xDE, 0xAD, 0xBE, 0xEF]
        for i in range(len_data):
            data.append(pat[i % 4])
        for r in range(rows):
            for b in range(row_bytes):
                data[r * src_stride + b] = UInt8((r * 31 + b * 17) & 0xFF)
        for t in range(len(transforms)):
            var transform = transforms[t]
            var expected = List[UInt8]()
            pack_rows_transformed(expected, data, src_stride, row_bytes, rows, transform)
            var actual = List[UInt8]()
            var chunks = List[Int]()
            var stream = StripStream(data.copy(), src_stride, row_bytes, rows, transform)
            while stream.next_strip():
                assert_equal(stream.written_rows * row_bytes, len(actual))
                assert_equal(len(stream.strip), stream.chunk_h * row_bytes)
                chunks.append(stream.chunk_h)
                for x in stream.strip:
                    actual.append(x)
                stream.accept()
            assert_equal(stream.written_rows, rows)
            assert_true(_ints_same(chunks, expected_chunks))
            assert_true(len(actual) == len(expected))
            for i in range(len(expected)):
                assert_true(actual[i] == expected[i])

    # Odd (non-4-byte-aligned) row widths remain valid for ROW_COPY.
    var odd = List[UInt8]()
    for i in range(19 * 2 + 13):
        odd.append(UInt8(i))
    var odd_expected = List[UInt8]()
    pack_rows_transformed(odd_expected, odd, 19, 13, 3, ROW_COPY)
    var odd_actual = List[UInt8]()
    var odd_stream = StripStream(odd.copy(), 19, 13, 3, ROW_COPY)
    while odd_stream.next_strip():
        for x in odd_stream.strip:
            odd_actual.append(x)
        odd_stream.accept()
    assert_equal(odd_stream.written_rows, 3)
    assert_true(len(odd_actual) == len(odd_expected))
    for i in range(len(odd_expected)):
        assert_true(odd_actual[i] == odd_expected[i])

    # Zero-sized extents emit nothing.
    var empty = List[UInt8]()
    var zero_rows = StripStream(empty.copy(), 16, 16, 0, ROW_SWAP_RB)
    assert_true(not zero_rows.next_strip())
    assert_equal(zero_rows.written_rows, 0)
    var zero_row_bytes = StripStream(empty.copy(), 0, 0, 4, ROW_COPY)
    assert_true(not zero_row_bytes.next_strip())
    assert_equal(zero_row_bytes.written_rows, 0)

    # Refusing a strip (no accept) stops without counting it: offsets 0 and 4, accepted 4.
    var abort_src = List[UInt8]()
    for _ in range(10 * 4_000):
        abort_src.append(0x2A)
    var seen = List[Int]()
    var abort = StripStream(abort_src^, 4_000, 4_000, 10, ROW_FORCE_ALPHA)
    while abort.next_strip():
        seen.append(abort.written_rows)
        if abort.written_rows != 0:
            break
        abort.accept()
    assert_true(_ints_same(seen, [0, 4]))
    assert_equal(abort.written_rows, 4)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
