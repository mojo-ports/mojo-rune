# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-hunspell/src/condition_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Unit tests for ASCII condition bitmasks and ASCII-fast byte cursors."""

from std.sys.info import size_of
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_hunspell.hunspell_condition import (
    AffixRule,
    CondKind,
    CondOp,
    Condition,
    ConditionPool,
    ascii_contains,
    set_ascii,
)
from rune_hunspell.hunspell_error import (
    MAX_CLASS_CHARS,
    MAX_CONDITION_OPS,
    MAX_CONDITION_POOL,
    HunspellError,
    HunspellErrorKind,
)
from rune_hunspell.tests.hunspell_test_util import rep
from rune_hunspell.hunspell_util import SV


def pc(mut pool: ConditionPool, pat: String, line: Int) raises -> Condition:
    try:
        return pool.parse(SV.of(pat), line)
    except e:
        raise Error("parse failed: ", e)


def perr(mut pool: ConditionPool, pat: String, line: Int) -> HunspellError:
    """Parse expected to fail; line -2 in the result marks unexpected success."""
    try:
        _ = pool.parse(SV.of(pat), line)
        return HunspellError(HunspellErrorKind.EmptyWord, -2)
    except e:
        return e


def mp(pool: ConditionPool, c: Condition, s: String) -> Bool:
    return pool.matches_prefix(c, SV.of(s))


def msp(pool: ConditionPool, c: Condition, a: String, b: String) -> Bool:
    return pool.matches_suffix_parts(c, SV.of(a), SV.of(b))


def mpp(pool: ConditionPool, c: Condition, a: String, b: String) -> Bool:
    return pool.matches_prefix_parts(c, SV.of(a), SV.of(b))


def make_rule(cond: Condition) -> AffixRule:
    return AffixRule(0, 0, 0, 0, 0, 0, False, cond)


def byte_str(b: Int) -> String:
    return chr(b)


def assert_single_ascii_class(pool: ConditionPool, cond: Condition, target: Int, negated: Bool) raises:
    for probe in range(128):
        var s = byte_str(probe)
        var expected = (probe == target) != negated
        assert_equal(mp(pool, cond, s), expected)
        assert_equal(msp(pool, cond, s, String("")), expected)
    var extras = List[String]()
    extras.append(String("\u00E9"))
    extras.append(String("\u00FC"))
    extras.append(String("\u03B1"))
    extras.append(String("\u4E2D"))
    extras.append(String("\U0001F389"))
    for i in range(len(extras)):
        assert_equal(mp(pool, cond, extras[i]), negated)
        assert_equal(msp(pool, cond, extras[i], String("")), negated)


def test_cond_op_and_condition_sizes_stay_compact() raises:
    # Deviation: Rust packs `Condition` into 8 bytes (u32 offset + u32 len); Mojo keeps two Ints.
    assert_true(size_of[CondOp]() <= 24)
    assert_true(size_of[Condition]() <= 16)


def test_ascii_bitmask_helpers_cover_every_byte_and_word_boundary() raises:
    for target in range(128):
        var m0: UInt64 = 0
        var m1: UInt64 = 0
        set_ascii(m0, m1, UInt8(target))
        for probe in range(128):
            assert_equal(ascii_contains(m0, m1, UInt8(probe)), probe == target)
    var boundaries = List[Int]()
    boundaries.append(0)
    boundaries.append(1)
    boundaries.append(31)
    boundaries.append(32)
    boundaries.append(63)
    boundaries.append(64)
    boundaries.append(65)
    boundaries.append(126)
    boundaries.append(127)
    var m0: UInt64 = 0
    var m1: UInt64 = 0
    for i in range(len(boundaries)):
        set_ascii(m0, m1, UInt8(boundaries[i]))
    var one: UInt64 = 1
    assert_equal(m0, one | (one << 1) | (one << 31) | (one << 32) | (one << 63))
    assert_equal(m1, one | (one << 1) | (one << 62) | (one << 63))
    for probe in range(128):
        var found = False
        for i in range(len(boundaries)):
            if boundaries[i] == probe:
                found = True
        assert_equal(ascii_contains(m0, m1, UInt8(probe)), found)


def test_ascii_classes_match_exhaustively_without_touching_unicode_tables() raises:
    var pool = ConditionPool()
    for target in range(128):
        if target == 93:
            continue
        var ch = byte_str(target)
        if target != 94:
            var cond = pc(pool, String("[") + ch + String("]"), 1)
            assert_single_ascii_class(pool, cond, target, False)
        var neg_cond = pc(pool, String("[^") + ch + String("]"), 2)
        assert_single_ascii_class(pool, neg_cond, target, True)

    # `^` in non-leading position of a positive class is a literal member.
    var caret_pos = pc(pool, String("[a^]"), 3)
    assert_true(mp(pool, caret_pos, String("^")))
    assert_true(mp(pool, caret_pos, String("a")))
    assert_false(mp(pool, caret_pos, String("b")))
    assert_false(mp(pool, caret_pos, String("\u00E9")))

    assert_equal(len(pool.unicode_classes), 0)
    assert_equal(len(pool.classes), 0)
    assert_equal(pool.unicode_classes.capacity(), 0)
    assert_equal(pool.classes.capacity(), 0)


def lst(a: String = "", b: String = "", c: String = "", d: String = "", e: String = "", f: String = "", n: Int = 0) -> List[String]:
    var r = List[String]()
    if n > 0:
        r.append(a)
    if n > 1:
        r.append(b)
    if n > 2:
        r.append(c)
    if n > 3:
        r.append(d)
    if n > 4:
        r.append(e)
    if n > 5:
        r.append(f)
    return r^


def test_mixed_and_pure_non_ascii_classes_and_utf8_widths() raises:
    var pool = ConditionPool()
    var mixed = pc(pool, String("[a\u00E9\u00FC]"), 1)
    var mixed_neg = pc(pool, String("[^a\u00E9\u00FC]"), 2)
    var greek = pc(pool, String("[\u03B1\u03B2\u03B3]"), 3)
    var greek_neg = pc(pool, String("[^\u03B1\u03B2\u03B3]"), 4)
    var multi = pc(pool, String(".\u4E2D[^x]\U0001F389"), 5)

    var hits = lst(String("a"), String("\u00E9"), String("\u00FC"), n=3)
    for i in range(len(hits)):
        var hit = hits[i]
        assert_true(mp(pool, mixed, hit))
        assert_true(msp(pool, mixed, String(""), hit))
        assert_false(mp(pool, mixed_neg, hit))
        assert_false(msp(pool, mixed_neg, String(""), hit))
    var misses = lst(String("b"), String("A"), String("\u00E8"), String("\u03B1"), String("\u4E2D"), String("\U0001F389"), n=6)
    for i in range(len(misses)):
        var miss = misses[i]
        assert_false(mp(pool, mixed, miss))
        assert_false(msp(pool, mixed, miss, String("")))
        assert_true(mp(pool, mixed_neg, miss))
        assert_true(msp(pool, mixed_neg, miss, String("")))
    var gh = lst(String("\u03B1"), String("\u03B2"), String("\u03B3"), n=3)
    for i in range(len(gh)):
        assert_true(mp(pool, greek, gh[i]))
        assert_false(mp(pool, greek_neg, gh[i]))
    var gm = lst(String("a"), String("z"), String("\u03B4"), String("\u00E9"), String("\U0001F389"), n=5)
    for i in range(len(gm)):
        assert_false(mp(pool, greek, gm[i]))
        assert_true(mp(pool, greek_neg, gm[i]))

    # `.` matches 1-byte ASCII and 4-byte emoji alike, never a single UTF-8 byte.
    assert_true(mp(pool, multi, String("q\u4E2Dy\U0001F389!")))
    assert_true(mp(pool, multi, String("\U0001F600\u4E2D\u00E9\U0001F389")))
    assert_false(mp(pool, multi, String("q\u4E2Dx\U0001F389")))
    assert_true(msp(pool, multi, String("pre\U0001F600\u4E2D"), String("\u00E9\U0001F389")))
    assert_true(mpp(pool, multi, String("\U0001F600\u4E2D"), String("y\U0001F389tail")))

    var two_dots = pc(pool, String(".."), 6)
    var shorts = lst(String(""), String("a"), String("\u00E9"), String("\U0001F389"), n=4)
    for i in range(len(shorts)):
        assert_false(mp(pool, two_dots, shorts[i]))
        assert_false(msp(pool, two_dots, shorts[i], String("")))
    assert_true(mp(pool, two_dots, String("\u00E9\U0001F389")))
    assert_true(msp(pool, two_dots, String("\u00E9"), String("\U0001F389")))

    var two_dots_c = pc(pool, String("..c"), 7)
    assert_false(msp(pool, two_dots_c, String("\u00E9"), String("c")))
    assert_false(msp(pool, two_dots_c, String("\U0001F389"), String("c")))
    assert_true(msp(pool, two_dots_c, String("a\U0001F389"), String("c")))

    var e_xy = pc(pool, String("\u00E9xy"), 8)
    assert_false(mpp(pool, e_xy, String("\u00E9"), String("x")))
    assert_true(mpp(pool, e_xy, String("\u00E9"), String("xy")))


def test_literal_hyphen_brackets_duplicates_and_part_boundaries() raises:
    var pool = ConditionPool()
    var hyphen = pc(pool, String("[a-z]"), 1)
    assert_true(mp(pool, hyphen, String("a")))
    assert_true(mp(pool, hyphen, String("-")))
    assert_true(mp(pool, hyphen, String("z")))
    assert_false(mp(pool, hyphen, String("m")))

    var dup = pc(pool, String("[aaabbb\u00E9\u00E9]"), 2)
    assert_true(mp(pool, dup, String("a")))
    assert_true(mp(pool, dup, String("b")))
    assert_true(mp(pool, dup, String("\u00E9")))
    assert_false(mp(pool, dup, String("c")))

    var open_bracket = pc(pool, String("[[]"), 3)
    assert_true(mp(pool, open_bracket, String("[")))
    assert_false(mp(pool, open_bracket, String("]")))
    var close_lit = pc(pool, String("]"), 4)
    assert_true(mp(pool, close_lit, String("]")))
    var dot_in_class = pc(pool, String("[.]"), 5)
    assert_true(mp(pool, dot_in_class, String(".")))
    assert_false(mp(pool, dot_in_class, String("a")))

    var pfx = pc(pool, String("ab[cd]"), 6)
    assert_true(mpp(pool, pfx, String(""), String("abc")))
    assert_true(mpp(pool, pfx, String("a"), String("bd")))
    assert_true(mpp(pool, pfx, String("ab"), String("c")))
    assert_true(mpp(pool, pfx, String("abcd"), String("")))
    assert_false(mpp(pool, pfx, String("a"), String("b")))
    assert_false(mpp(pool, pfx, String(""), String("")))

    var sfx = pc(pool, String("[^aeiou]y"), 7)
    assert_true(msp(pool, sfx, String("cit"), String("y")))
    assert_false(msp(pool, sfx, String("bo"), String("y")))
    assert_true(msp(pool, sfx, String("sky"), String("")))
    assert_true(msp(pool, sfx, String(""), String("by")))
    assert_false(msp(pool, sfx, String(""), String("y")))
    assert_false(msp(pool, sfx, String("t"), String("x")))

    # All 127 representable ASCII bytes (everything except `]`, with `^` non-leading).
    var all_ascii = String("[a")
    for b in range(128):
        if b != 93 and b != 97:
            all_ascii += byte_str(b)
    all_ascii += String("]")
    var all_cond = pc(pool, all_ascii, 8)
    for b in range(128):
        assert_equal(mp(pool, all_cond, byte_str(b)), b != 93)
    assert_false(mp(pool, all_cond, String("\u0080")))


def test_invalid_conditions_any_and_limits_preserve_errors() raises:
    var pool = ConditionPool()
    var empty = pc(pool, String(""), 1)
    var dot = pc(pool, String("."), 2)
    assert_true(empty == Condition.ANY())
    assert_true(dot == Condition.ANY())
    assert_true(empty.is_any())
    assert_true(mp(pool, empty, String("")))
    assert_true(mpp(pool, empty, String(""), String("")))
    assert_true(msp(pool, dot, String(""), String("")))

    var bads = lst(String("["), String("[^"), String("[]"), String("[^]"), String("[abc"), String("[^abc"), n=6)
    bads.append(String("a["))
    bads.append(String("[]]"))
    bads.append(String("[^]]"))
    for i in range(len(bads)):
        assert_true(
            perr(pool, bads[i], 42) == HunspellError(HunspellErrorKind.InvalidCondition, 42), bads[i]
        )

    assert_equal(perr(pool, String("[") + rep(String("a"), MAX_CLASS_CHARS) + String("]"), 3).line, -2)
    assert_true(
        perr(pool, String("[") + rep(String("a"), MAX_CLASS_CHARS + 1) + String("]"), 4)
        == HunspellError(HunspellErrorKind.LimitExceeded)
    )
    assert_equal(perr(pool, rep(String("a"), MAX_CONDITION_OPS), 5).line, -2)
    assert_true(
        perr(pool, rep(String("a"), MAX_CONDITION_OPS + 1), 6) == HunspellError(HunspellErrorKind.LimitExceeded)
    )


def test_strip_ignores_handles_ascii_mixed_and_emptied_classes() raises:
    var pool = ConditionPool()
    var rules = List[AffixRule]()
    rules.append(make_rule(pc(pool, String("[a]"), 1)))
    rules.append(make_rule(pc(pool, String("[^a]"), 2)))
    rules.append(make_rule(pc(pool, String("a"), 3)))
    rules.append(make_rule(pc(pool, String("[a\u00AD]"), 4)))
    rules.append(make_rule(pc(pool, String("[^a\u00AD]"), 5)))
    rules.append(make_rule(pc(pool, String("[b\u00AD]"), 6)))
    rules.append(make_rule(pc(pool, String("[^b\u00AD]"), 7)))
    rules.append(make_rule(pc(pool, String("[a\u00E9]"), 8)))

    var ignore = List[UInt32]()
    ignore.append(UInt32(97))
    ignore.append(UInt32(0xAD))
    pool.strip_ignores(rules, ignore)
    pool.shrink_to_fit()

    # Emptied positive classes never match, while dropped literal becomes ANY.
    var ss = lst(String(""), String("a"), String("b"), String("\u00AD"), String("\u00E9"), n=5)
    for i in range(len(ss)):
        assert_false(mp(pool, rules[0].cond, ss[i]))
        assert_false(mp(pool, rules[3].cond, ss[i]))
    assert_true(rules[2].cond == Condition.ANY())
    assert_true(mp(pool, rules[2].cond, String("")))

    # Emptied negated classes collapse to `.` (require one char, match anything).
    for k in range(2):
        var idx = 1 if k == 0 else 4
        assert_false(mp(pool, rules[idx].cond, String("")))
        assert_true(mp(pool, rules[idx].cond, String("a")))
        assert_true(mp(pool, rules[idx].cond, String("\U0001F389")))
        assert_true(pool.ops[rules[idx].cond.offset].kind == CondKind.Any)

    assert_true(pool.ops[rules[5].cond.offset].kind == CondKind.AsciiClass)
    assert_true(mp(pool, rules[5].cond, String("b")))
    assert_false(mp(pool, rules[5].cond, String("\u00AD")))
    assert_true(pool.ops[rules[6].cond.offset].kind == CondKind.AsciiNegClass)
    assert_false(mp(pool, rules[6].cond, String("b")))
    assert_true(mp(pool, rules[6].cond, String("\u00AD")))
    assert_true(mp(pool, rules[6].cond, String("\U0001F389")))
    assert_false(mp(pool, rules[7].cond, String("a")))
    assert_true(mp(pool, rules[7].cond, String("\u00E9")))

    var cloned = pool.copy()
    assert_true(mp(cloned, rules[7].cond, String("\u00E9")))
    assert_true(pool.ops[rules[5].cond.offset] == cloned.ops[rules[5].cond.offset])


def test_class_pool_limit_counts_ascii_duplicates_and_failed_parses() raises:
    var pool = ConditionPool()
    var full = String("[") + rep(String("a"), MAX_CLASS_CHARS) + String("]")
    for _ in range(MAX_CONDITION_POOL // MAX_CLASS_CHARS):
        assert_equal(perr(pool, full, 1).line, -2)
    assert_equal(pool.class_chars_used, MAX_CONDITION_POOL)
    assert_true(len(pool.classes) == 0 and pool.classes.capacity() == 0)
    assert_true(len(pool.unicode_classes) == 0 and pool.unicode_classes.capacity() == 0)
    assert_true(perr(pool, String("[a]"), 2) == HunspellError(HunspellErrorKind.LimitExceeded))
    assert_true(perr(pool, String("[\u00E9]"), 3) == HunspellError(HunspellErrorKind.LimitExceeded))
    assert_true(perr(pool, String("[]"), 4) == HunspellError(HunspellErrorKind.InvalidCondition, 4))
    assert_equal(perr(pool, String("a"), 5).line, -2)

    var partial = ConditionPool()
    assert_true(perr(partial, String("[abc"), 6) == HunspellError(HunspellErrorKind.InvalidCondition, 6))
    assert_equal(partial.class_chars_used, 3)
    assert_true(
        perr(partial, String("[") + rep(String("x"), MAX_CLASS_CHARS + 1) + String("]"), 7)
        == HunspellError(HunspellErrorKind.LimitExceeded)
    )
    assert_equal(partial.class_chars_used, 3 + MAX_CLASS_CHARS)
    var cond = pc(partial, String("[a\u00AD]"), 8)
    var used = partial.class_chars_used
    var rules = List[AffixRule]()
    rules.append(make_rule(cond))
    var ignore = List[UInt32]()
    ignore.append(UInt32(97))
    ignore.append(UInt32(0xAD))
    partial.strip_ignores(rules, ignore)
    assert_equal(partial.class_chars_used, used)
    partial.class_chars_used = MAX_CONDITION_POOL - 1
    assert_true(perr(partial, String("[ab"), 9) == HunspellError(HunspellErrorKind.LimitExceeded))
    assert_equal(partial.class_chars_used, MAX_CONDITION_POOL)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
