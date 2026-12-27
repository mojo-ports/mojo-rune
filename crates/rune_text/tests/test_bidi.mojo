# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/bidi_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""UAX #9 unit tests: FSI precompute, L1 + X9, BD13 chaining, scratch capping, LTR fast path."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite

from rune_unicode.enums import BidiClass
from rune_text_types.engine_types import BaseDirection, BidiLevel
from rune_unicode.utf8 import decode_all
from rune_text.bidi import (
    BidiResolver,
    BidiChar,
    bidi_char,
    needs_bidi_resolution,
    MAX_RETAINED_BIDI_SCRATCH,
    reorder_visual,
    ParaBase,
)

comptime LTR = BaseDirection.Ltr
comptime RTL = BaseDirection.Rtl
comptime AUTO = BaseDirection.Auto


def chars_of(text: String) -> List[BidiChar]:
    var out = List[BidiChar]()
    var cps = decode_all(text)
    for i in range(len(cps)):
        out.append(bidi_char(cps[i]))
    return out^


def levels_u8(levels: List[BidiLevel]) -> List[Int]:
    var out = List[Int]()
    for i in range(len(levels)):
        out.append(Int(levels[i].to_u8()))
    return out^


def resolve_str(
    mut r: BidiResolver, text: String, base: BaseDirection
) -> List[Int]:
    r.resolve(chars_of(text), base, False)
    return levels_u8(r.levels)


def resolve_single_paragraph(
    mut r: BidiResolver, text: String, base: BaseDirection
) -> List[Int]:
    r.clear()
    var cs = chars_of(text)
    for i in range(len(cs)):
        r.all_chars.append(cs[i])
    _ = r.resolve_paragraph(0, len(r.all_chars), base)
    return levels_u8(r.para_levels_scratch)


def eq(a: List[Int], b: List[Int]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def lst(*v: Int) -> List[Int]:
    var out = List[Int]()
    for x in v:
        out.append(x)
    return out^


def assert_levels(got: List[Int], *want: Int) raises:
    var w = List[Int]()
    for x in want:
        w.append(x)
    assert_true(eq(got, w), String("levels differ, got len ", len(got)))


def fsi_oracle(rest: List[BidiClass], from_idx: Int) -> UInt8:
    var iso = 0
    for k in range(from_idx, len(rest)):
        var ty = rest[k]
        if (
            ty == BidiClass.RightToLeftIsolate
            or ty == BidiClass.LeftToRightIsolate
            or ty == BidiClass.FirstStrongIsolate
        ):
            iso += 1
        elif ty == BidiClass.PopDirectionalIsolate:
            if iso > 0:
                iso -= 1
            else:
                return 0
        elif ty == BidiClass.LeftToRight:
            if iso == 0:
                return 0
        elif ty == BidiClass.RightToLeft or ty == BidiClass.ArabicLetter:
            if iso == 0:
                return 1
    return 0


def check_exhaustive_alphabet(
    mut r: BidiResolver, alphabet: List[BidiClass], max_len: Int
) raises:
    var base = len(alphabet)
    for length in range(max_len + 1):
        var seq = List[BidiClass]()
        for _ in range(length):
            seq.append(BidiClass.OtherNeutral)
        var total = 1
        for _ in range(length):
            total *= base
        for code in range(total):
            var x = code
            for k in range(length):
                seq[k] = alphabet[x % base]
                x //= base
            r.initial_types.clear()
            for k in range(length):
                r.initial_types.append(seq[k])
            r.precompute_fsi_directions(length)
            assert_equal(len(r.fsi_rtl), length)
            assert_equal(r.fsi_steps, length)
            for i in range(length):
                var expected = UInt8(0)
                if seq[i] == BidiClass.FirstStrongIsolate:
                    expected = fsi_oracle(seq, i + 1)
                assert_equal(r.fsi_rtl[i], expected)


def test_exhaustive_fsi_reverse_pass_matches_uax9_x5c_oracle() raises:
    assert_true(needs_bidi_resolution(BidiClass.FirstStrongIsolate))
    var r = BidiResolver()
    var alphabet: List[BidiClass] = [
        BidiClass.FirstStrongIsolate,
        BidiClass.LeftToRightIsolate,
        BidiClass.RightToLeftIsolate,
        BidiClass.PopDirectionalIsolate,
        BidiClass.LeftToRight,
        BidiClass.RightToLeft,
    ]
    check_exhaustive_alphabet(r, alphabet, 6)
    var al: List[BidiClass] = [
        BidiClass.FirstStrongIsolate,
        BidiClass.PopDirectionalIsolate,
        BidiClass.ArabicLetter,
        BidiClass.OtherNeutral,
    ]
    check_exhaustive_alphabet(r, al, 5)


def repeat(s: String, n: Int) -> String:
    var out = String()
    for _ in range(n):
        out += s
    return out^


def all_equal_from(v: List[Int], lo: Int, hi: Int, want: Int) -> Bool:
    for i in range(lo, hi):
        if v[i] != want:
            return False
    return True


def test_adversarial_fsi_chain_and_deep_neutral_tail_run_in_linear_time() raises:
    var r = BidiResolver()
    var chain = repeat("\u2068", 32768) + "\u05d0"
    var levels = resolve_single_paragraph(r, chain, LTR)
    assert_equal(len(levels), 32769)
    assert_equal(r.fsi_steps, 32769)
    for i in range(32767):
        assert_equal(r.fsi_rtl[i], 0)
    assert_equal(r.fsi_rtl[32767], 1)
    for i in range(62):
        assert_equal(levels[i], i * 2)
    assert_true(all_equal_from(levels, 62, 32768, 124))
    assert_equal(levels[32768], 125)

    var tail = repeat("\u2068", 64) + repeat(".", 32768) + "\u05d0"
    var tl = resolve_single_paragraph(r, tail, LTR)
    assert_equal(len(tl), 64 + 32768 + 1)
    assert_equal(r.fsi_steps, 64 + 32768 + 1)
    for i in range(63):
        assert_equal(r.fsi_rtl[i], 0)
    assert_equal(r.fsi_rtl[63], 1)
    assert_equal(tl[61], 122)
    assert_true(all_equal_from(tl, 62, 64 + 32768, 124))
    assert_equal(tl[64 + 32768], 125)

    var non_overflow = repeat("\u2068", 62) + repeat(".", 32768) + "\u05d0"
    var nl = resolve_single_paragraph(r, non_overflow, LTR)
    assert_equal(r.fsi_steps, len(nl))
    assert_equal(r.fsi_rtl[61], 1)
    assert_equal(nl[60], 120)
    assert_equal(nl[61], 122)
    assert_true(all_equal_from(nl, 62, len(nl), 123))

    var multi = resolve_str(r, "\u2068\u05d0\n\u2068a\nplain", LTR)
    assert_levels(multi, 0, 1, 0, 0, 2, 0, 0, 0, 0, 0, 0)
    assert_equal(len(r.fsi_rtl), 0)
    assert_equal(len(r.fsi_stack), 0)
    assert_equal(r.fsi_steps, 0)

    assert_levels(resolve_str(r, "\u2068\u2069\u2069", LTR), 0, 0, 0)
    r.clear()
    assert_equal(len(r.fsi_rtl), 0)
    assert_equal(len(r.fsi_stack), 0)
    assert_equal(r.fsi_steps, 0)


def test_apply_l1_resets_x9_pdf_and_bn_after_trailing_and_segment_whitespace() raises:
    var r = BidiResolver()
    assert_levels(resolve_str(r, "a \u202B\u05d0 \u202C", LTR), 0, 0, 0, 1, 0, 0)
    assert_levels(resolve_str(r, "a \u202B\u05d0 \u200B", LTR), 0, 0, 0, 1, 0, 0)
    assert_levels(
        resolve_str(r, "a \u202B\u05d0 \u202C\tnext", LTR),
        0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0,
    )
    assert_levels(resolve_str(r, "\u202B   \u202C", LTR), 0, 0, 0, 0, 0)
    assert_levels(resolve_str(r, "a \u202B\u05d0\u202C ", LTR), 0, 0, 0, 1, 1, 0)
    assert_levels(
        resolve_str(r, "a \u202B\u05d0 \u202C\u200B ", LTR),
        0, 0, 0, 1, 0, 0, 0, 0,
    )
    assert_levels(
        resolve_str(r, "a \u202B\u05d0 \u202C\r\n", LTR), 0, 0, 0, 1, 0, 0, 0, 0
    )
    assert_levels(resolve_str(r, "\u202B   \u202C", RTL), 1, 1, 1, 1, 1)


def test_override_wrapping_isolate_preserves_bd13_pdi_sequence_chaining() raises:
    var r = BidiResolver()
    var rlo = resolve_single_paragraph(r, "\u202Ea\u2066b\u2069c\u202C", LTR)
    assert_levels(rlo, 0, 1, 1, 2, 1, 1, 1)
    assert_true(r.initial_types[4] == BidiClass.PopDirectionalIsolate)
    assert_true(r.types[4] == BidiClass.RightToLeft)
    assert_equal(len(r.runs), 3)
    assert_true(r.runs[0].ends_with_isolate)
    assert_equal(r.runs[0].next, 2)
    assert_true(not r.runs[1].in_sequence and r.runs[1].next < 0)
    assert_true(r.runs[2].starts_with_pdi and r.runs[2].in_sequence)

    var lro = resolve_single_paragraph(r, "\u202Da\u2067\u05d0\u2069c\u202C", LTR)
    assert_levels(lro, 0, 2, 2, 3, 2, 2, 2)
    assert_true(r.types[4] == BidiClass.LeftToRight)
    assert_equal(len(r.runs), 3)
    assert_equal(r.runs[0].next, 2)
    assert_true(r.runs[2].starts_with_pdi and r.runs[2].in_sequence)

    var fsi = resolve_single_paragraph(r, "\u202Da\u2068\u05d0\u2069c\u202C", LTR)
    assert_levels(fsi, 0, 2, 2, 3, 2, 2, 2)
    assert_equal(r.fsi_rtl[2], 1)
    assert_true(r.types[4] == BidiClass.LeftToRight)
    assert_equal(r.runs[0].next, 2)
    assert_true(r.runs[2].starts_with_pdi and r.runs[2].in_sequence)

    var chained = resolve_single_paragraph(
        r, "\u202Ea\u2066b\u2069\u2066d\u2069c\u202C", LTR
    )
    assert_equal(len(chained), 10)
    assert_equal(len(r.runs), 5)
    assert_equal(r.runs[0].next, 2)
    assert_true(r.runs[2].starts_with_pdi and r.runs[2].ends_with_isolate)
    assert_true(r.runs[2].in_sequence)
    assert_equal(r.runs[2].next, 4)
    assert_true(r.runs[4].starts_with_pdi and r.runs[4].in_sequence)
    assert_true(eq(resolve_str(r, "\u202Ea\u2066b\u2069c\u202C", LTR), rlo))


def assert_internal_scratch_capped(r: BidiResolver) raises:
    assert_true(len(r.all_chars) == 0 and r.all_chars.capacity() <= MAX_RETAINED_BIDI_SCRATCH)
    assert_true(len(r.initial_types) == 0 and r.initial_types.capacity() <= MAX_RETAINED_BIDI_SCRATCH)
    assert_true(len(r.types) == 0 and r.types.capacity() <= MAX_RETAINED_BIDI_SCRATCH)
    assert_true(len(r.fsi_rtl) == 0 and r.fsi_rtl.capacity() <= MAX_RETAINED_BIDI_SCRATCH)
    assert_true(len(r.fsi_stack) == 0 and r.fsi_stack.capacity() <= MAX_RETAINED_BIDI_SCRATCH)
    assert_true(len(r.brackets) == 0 and r.brackets.capacity() <= MAX_RETAINED_BIDI_SCRATCH)
    assert_true(len(r.bracket_pairs) == 0 and r.bracket_pairs.capacity() <= MAX_RETAINED_BIDI_SCRATCH)
    assert_true(len(r.runs) == 0 and r.runs.capacity() <= MAX_RETAINED_BIDI_SCRATCH)
    assert_true(len(r.indices) == 0 and r.indices.capacity() <= MAX_RETAINED_BIDI_SCRATCH)
    assert_true(len(r.para_levels_scratch) == 0 and r.para_levels_scratch.capacity() <= MAX_RETAINED_BIDI_SCRATCH)


def test_scratch_buffers_clear_and_shrink_after_spike() raises:
    var spike = "\u2068" + repeat("\u2069", 4500) + repeat("()", 4500) + repeat("\u2067\u05d0\u2069a", 2500)
    var r = BidiResolver()
    var expected = resolve_single_paragraph(r, spike, LTR)
    assert_true(r.all_chars.capacity() > MAX_RETAINED_BIDI_SCRATCH)
    assert_true(r.initial_types.capacity() > MAX_RETAINED_BIDI_SCRATCH)
    assert_true(r.types.capacity() > MAX_RETAINED_BIDI_SCRATCH)
    assert_true(r.fsi_rtl.capacity() > MAX_RETAINED_BIDI_SCRATCH)
    assert_true(r.fsi_stack.capacity() > MAX_RETAINED_BIDI_SCRATCH)
    assert_true(r.brackets.capacity() > MAX_RETAINED_BIDI_SCRATCH)
    assert_true(r.bracket_pairs.capacity() > MAX_RETAINED_BIDI_SCRATCH)
    assert_true(r.runs.capacity() > MAX_RETAINED_BIDI_SCRATCH)
    assert_true(r.indices.capacity() > MAX_RETAINED_BIDI_SCRATCH)
    assert_true(r.para_levels_scratch.capacity() > MAX_RETAINED_BIDI_SCRATCH)
    assert_true(eq(resolve_str(r, spike, LTR), expected))
    assert_internal_scratch_capped(r)
    assert_equal(len(r.levels), len(expected))
    r.clear()
    assert_true(len(r.levels) == 0 and r.levels.capacity() <= MAX_RETAINED_BIDI_SCRATCH)

    var warm = repeat("\u05d0", 100)
    assert_equal(len(resolve_str(r, warm, AUTO)), 100)
    var warm_cap = r.all_chars.capacity()
    assert_true(warm_cap >= 100 and warm_cap <= MAX_RETAINED_BIDI_SCRATCH)

    assert_equal(len(resolve_str(r, repeat("\u05d0\na\n", 2500), AUTO)), 10000)
    assert_equal(len(r.para_base_levels), 5000)
    assert_internal_scratch_capped(r)
    r.clear()
    assert_true(len(r.para_base_levels) == 0 and r.para_base_levels.capacity() <= MAX_RETAINED_BIDI_SCRATCH)
    assert_true(len(r.levels) == 0 and r.levels.capacity() <= MAX_RETAINED_BIDI_SCRATCH)

    assert_equal(len(resolve_str(r, repeat("\u05d0\n\u05d1\n", 2500), AUTO)), 10000)
    assert_true(len(r.para_base_levels) == 0 and r.para_base_levels.capacity() <= MAX_RETAINED_BIDI_SCRATCH)

    r.levels = List[BidiLevel](capacity=8192)
    r.para_base_levels = List[ParaBase](capacity=8192)
    assert_levels(resolve_str(r, "\u05d0", AUTO), 1)
    assert_true(r.levels.capacity() <= MAX_RETAINED_BIDI_SCRATCH)
    assert_true(r.para_base_levels.capacity() <= MAX_RETAINED_BIDI_SCRATCH)


def assert_para(r: BidiResolver, *want: Int) raises:
    # pairs flattened: start0, level0, start1, level1, ...
    assert_equal(len(r.para_base_levels) * 2, len(want))
    for i in range(len(r.para_base_levels)):
        assert_equal(Int(r.para_base_levels[i].start), want[2 * i])
        assert_equal(Int(r.para_base_levels[i].level.to_u8()), want[2 * i + 1])


def test_pure_ltr_paragraph_fast_path_matches_uax9_across_base_directions() raises:
    var fresh = BidiResolver()
    var z = resolve_str(fresh, "hello (123) 456.78, [x]", AUTO)
    assert_equal(len(z), 23)
    assert_true(all_equal_from(z, 0, 23, 0))
    assert_equal(fresh.initial_types.capacity(), 0)
    assert_equal(fresh.brackets.capacity(), 0)
    assert_equal(fresh.para_levels_scratch.capacity(), 0)

    var mixed_long = repeat("hello (123) ", 100) + "\n\u05d0"
    var r = BidiResolver()
    var ll = resolve_str(r, mixed_long, AUTO)
    assert_equal(len(ll), 1202)
    assert_true(all_equal_from(ll, 0, 1201, 0) and ll[1201] == 1)
    assert_para(r, 0, 0, 1201, 1)
    assert_equal(r.brackets.capacity(), 0)
    assert_true(r.initial_types.capacity() < 100 and r.para_levels_scratch.capacity() < 100)

    var text = "\u05d0\nabc (123) \n\n\u05d1"
    assert_levels(resolve_str(r, text, AUTO), 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1)
    assert_equal(Int(r.base_level().to_u8()), 1)
    assert_para(r, 0, 1, 2, 0, 13, 0, 14, 1)
    assert_levels(resolve_str(r, text, LTR), 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1)
    assert_equal(Int(r.base_level().to_u8()), 0)
    assert_equal(len(r.para_base_levels), 0)
    assert_levels(resolve_str(r, text, RTL), 1, 1, 2, 2, 2, 2, 2, 2, 2, 2, 2, 1, 1, 1, 1)
    assert_equal(Int(r.base_level().to_u8()), 1)
    assert_equal(len(r.para_base_levels), 0)

    assert_levels(resolve_str(r, "abc 123", RTL), 2, 2, 2, 2, 2, 2, 2)
    assert_levels(resolve_str(r, "123", RTL), 2, 2, 2)
    assert_levels(resolve_str(r, "123", AUTO), 0, 0, 0)
    assert_levels(resolve_str(r, "\u0661", AUTO), 2)
    assert_levels(resolve_str(r, "\u202Eabc\u202C", AUTO), 0, 1, 1, 1, 1)
    assert_levels(resolve_str(r, "\u05d0\r\nabc\r\n\u05d1", AUTO), 1, 1, 1, 0, 0, 0, 0, 0, 1)
    assert_para(r, 0, 1, 3, 0, 8, 1)
    assert_levels(resolve_str(r, "\u202C\u2069", AUTO), 0, 0)
    assert_equal(len(resolve_str(r, "", RTL)), 0)
    assert_equal(Int(r.base_level().to_u8()), 1)
    assert_internal_scratch_capped(r)


def test_reorder_visual() raises:
    var lv: List[BidiLevel] = [BidiLevel(0), BidiLevel(1), BidiLevel(1), BidiLevel(0)]
    var o = reorder_visual(lv)
    assert_levels(o, 0, 2, 1, 3)
    var lv2: List[BidiLevel] = [BidiLevel(0), BidiLevel(0)]
    assert_levels(reorder_visual(lv2), 0, 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
