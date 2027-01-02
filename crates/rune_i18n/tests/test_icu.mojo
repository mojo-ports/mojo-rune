# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/icu_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Upstream inline tests of icu.rs (all 11), ported as-is.

Port notes: `Arg::Plural(1)` with a name becomes `Arg.of_plural("n", 1)` (the name is part of the
argument, so the `&[(&str, Arg)]` slices are `List[Arg]`). `LocaleFormats.format_icu` is the free
function `format_icu(formats, template, args)`. `validate_icu` raises, so `is_ok` is a try/except
helper. In `i18n_format_args_is_reactive` the `tracked_reads` closure is `st.begin()` and
`st.end_frame_into(reads)`, and the `I18n` reads take the explicit `TrackedState`. `reduce_u128_for_plural(u128)` becomes `reduce_digits_for_plural(digits)` (no `u128`
in Mojo); `Decimal` is built with `Decimal.try_from_str`. `usize::MAX` is `Int.max`.
"""

from std.testing import assert_equal, assert_false, assert_true, TestSuite
from rune_core.tracked.mod import Reads, TrackedState
from rune_i18n.catalog.mod import Catalog, Key, LocaleInfo
from rune_i18n.catalog.spans import Messages
from rune_i18n.i18n import I18n
from rune_i18n.decimal import Decimal
from rune_i18n.format.locale_formats import LocaleFormats
from rune_i18n.format.mod import PLURAL_FEW, PLURAL_MANY, PLURAL_ONE, PLURAL_OTHER, PLURAL_TWO
from rune_i18n.icu.mod import (
    Arg,
    KIND_PLURAL,
    KIND_SELECT,
    KIND_SELECT_ORDINAL,
    find_matching_branch_brace,
    find_matching_brace,
    format_icu,
    parse_block_header,
    reduce_digits_for_plural,
    reduce_integral_decimal_for_ordinal,
    validate_icu,
)

comptime I64_MIN = -9223372036854775807 - 1
comptime I64_MAX = 9223372036854775807
comptime U64_MAX: UInt64 = 18446744073709551615


def ok(t: String) -> Bool:
    try:
        validate_icu(t)
        return True
    except:
        return False


def f(loc: LocaleFormats, tpl: String, var args: List[Arg]) -> String:
    return format_icu(loc, tpl, args)


def one(a: Arg) -> List[Arg]:
    var v = List[Arg]()
    v.append(a.copy())
    return v^


def two(a: Arg, b: Arg) -> List[Arg]:
    var v = one(a)
    v.append(b.copy())
    return v^


def three(a: Arg, b: Arg, c: Arg) -> List[Arg]:
    var v = two(a, b)
    v.append(c.copy())
    return v^


def dec(s: String) raises -> Decimal:
    return Decimal.try_from_str(s)


def test_dual_plural_english_and_polish() raises:
    var en = LocaleFormats("en")
    var en_tpl = "{files, plural, one {# file} other {# files}} in {folders, plural, one {# folder} other {# folders}}"
    assert_equal(f(en, en_tpl, two(Arg.of_plural("files", 1), Arg.of_plural("folders", 2))), "1 file in 2 folders")
    assert_equal(f(en, en_tpl, two(Arg.of_plural("files", 2), Arg.of_plural("folders", 1))), "2 files in 1 folder")

    var pl = LocaleFormats("pl")
    var pl_tpl = "{files, plural, one {# plik} few {# pliki} many {# plików} other {# pliku}} w {folders, plural, one {# folderze} other {# folderach}}"
    assert_equal(f(pl, pl_tpl, two(Arg.of_plural("files", 1), Arg.of_plural("folders", 2))), "1 plik w 2 folderach")
    assert_equal(f(pl, pl_tpl, two(Arg.of_plural("files", 2), Arg.of_plural("folders", 5))), "2 pliki w 5 folderach")
    assert_equal(f(pl, pl_tpl, two(Arg.of_plural("files", 5), Arg.of_plural("folders", 1))), "5 plików w 1 folderze")


def test_select_gender_and_nested_hash_inheritance() raises:
    var en = LocaleFormats("en")
    var gender_tpl = "{name} updated {gender, select, female {her} male {his} other {their}} profile"
    assert_equal(
        f(en, gender_tpl, two(Arg.of_text("name", "Ada"), Arg.of_select("gender", "female"))),
        "Ada updated her profile",
    )
    assert_equal(
        f(en, gender_tpl, two(Arg.of_text("name", "Sam"), Arg.of_select("gender", "other"))),
        "Sam updated their profile",
    )

    # `#` inside a `select` nested within a `plural` inherits the enclosing offset-adjusted count.
    var nested = String(
        "{count, plural, offset:1 "
        "=0 {Nobody liked this} "
        "=1 {{gender, select, female {She liked this} male {He liked this} other {They liked this}}} "
        "one {{gender, select, female {She and # other liked this} male {He and # other liked this} other {They and # other liked this}}} "
        "other {{gender, select, female {She and # others liked this} male {He and # others liked this} other {They and # others liked this}}}}"
    )
    assert_equal(
        f(en, nested, two(Arg.of_plural("count", 0), Arg.of_select("gender", "female"))), "Nobody liked this"
    )
    assert_equal(f(en, nested, two(Arg.of_plural("count", 1), Arg.of_select("gender", "female"))), "She liked this")
    assert_equal(
        f(en, nested, two(Arg.of_plural("count", 2), Arg.of_select("gender", "male"))), "He and 1 other liked this"
    )
    assert_equal(
        f(en, nested, two(Arg.of_plural("count", 1001), Arg.of_select("gender", "female"))),
        "She and 1,000 others liked this",
    )

    var de = LocaleFormats("de")
    assert_equal(
        f(de, nested, two(Arg.of_plural("count", 1001), Arg.of_select("gender", "other"))),
        "They and 1.000 others liked this",
    )


def test_selectordinal_and_ordinal_rules() raises:
    var en = LocaleFormats("en")
    assert_equal(en.ordinal(1), PLURAL_ONE)
    assert_equal(en.ordinal(2), PLURAL_TWO)
    assert_equal(en.ordinal(3), PLURAL_FEW)
    assert_equal(en.ordinal(4), PLURAL_OTHER)
    assert_equal(en.ordinal(11), PLURAL_OTHER)
    assert_equal(en.ordinal(21), PLURAL_ONE)
    assert_equal(en.ordinal(22), PLURAL_TWO)
    assert_equal(en.ordinal(23), PLURAL_FEW)
    _ = en.ordinal_i64(I64_MIN)

    var tpl = "Finished in {rank, selectordinal, one {#st} two {#nd} few {#rd} other {#th}} place"
    assert_equal(f(en, tpl, one(Arg.of_plural("rank", 1))), "Finished in 1st place")
    assert_equal(f(en, tpl, one(Arg.of_plural("rank", 2))), "Finished in 2nd place")
    assert_equal(f(en, tpl, one(Arg.of_plural("rank", 3))), "Finished in 3rd place")
    assert_equal(f(en, tpl, one(Arg.of_plural("rank", 4))), "Finished in 4th place")
    assert_equal(f(en, tpl, one(Arg.of_plural("rank", 12))), "Finished in 12th place")
    assert_equal(f(en, tpl, one(Arg.of_plural("rank", 23))), "Finished in 23rd place")


def test_double_optional_apostrophes_and_double_brace_compatibility() raises:
    var en = LocaleFormats("en")
    assert_equal(f(en, "It's {{name}}'s turn", one(Arg.of_text("name", "Ada"))), "It's Ada's turn")
    assert_equal(
        f(en, "Don''t escape '{braces}' around {name}", one(Arg.of_text("name", "X"))),
        "Don't escape {braces} around X",
    )
    assert_equal(f(en, "Item #1 for {{name}}", one(Arg.of_text("name", "Ada"))), "Item #1 for Ada")
    assert_equal(
        f(en, "{n, plural, one {'#'# item} other {'#'# items}}", one(Arg.of_plural("n", 3))), "#3 items"
    )


def test_validate_icu_rejects_missing_other_and_malformed_syntax_while_evaluator_never_panics() raises:
    assert_true(ok("Hello {{name}}"))
    assert_true(ok("{n, plural, =0 {none} one {# item} other {# items}}"))
    assert_true(ok("{g, select, f {her} m {his} other {their}}"))
    assert_true(ok("{r, selectordinal, one {#st} other {#th}}"))

    assert_false(ok("{n, plural, one {# item}}"))
    assert_false(ok("{g, select, f {her} m {his}}"))
    assert_false(ok("{n, plural, offset:abc other {#}}"))
    assert_false(ok("{n, plural, bogus {#} other {#}}"))
    assert_false(ok("{unclosed"))
    assert_false(ok("stray } brace"))
    assert_false(ok("{}"))

    # Evaluator must never fail on malformed or extreme patterns.
    var en = LocaleFormats("en")
    _ = f(en, "{unclosed", one(Arg.of_plural("x", 1)))
    _ = f(en, "stray } brace", List[Arg]())
    _ = f(en, "{n, plural, one {#}}", one(Arg.of_int("n", I64_MIN)))
    var deep = String("")
    for _ in range(40):
        deep += "{a, select, other {"
    deep += "ok"
    for _ in range(40):
        deep += "}}"
    assert_false(ok(deep))
    _ = f(en, deep, one(Arg.of_select("a", "other")))


def _span(start: Int, length: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for shift in range(0, 32, 8):
        out.append(UInt8((start >> shift) & 0xFF))
    for shift in range(0, 32, 8):
        out.append(UInt8((length >> shift) & 0xFF))
    return out^


def test_i18n_format_args_is_reactive() raises:
    var st = TrackedState()
    var keys = List[String]()
    keys.append("summary")
    var locales = List[LocaleInfo]()
    locales.append(LocaleInfo.new("en", "en", "English", False))
    locales.append(LocaleInfo.new("pl", "pl", "Polski", False))
    var en_msg = String("{n, plural, one {# file} other {# files}}")
    var pl_msg = String("{n, plural, one {# plik} few {# pliki} many {# plik\u00f3w} other {# pliku}}")
    var messages = List[Messages]()
    messages.append(Messages.new(en_msg, _span(0, en_msg.byte_length())))
    messages.append(Messages.new(pl_msg, _span(0, pl_msg.byte_length())))
    var summary = Key.named(keys, "summary")
    var i18n = I18n(Catalog.new(keys.copy(), List[String](), List[List[Int]](), locales^, messages^))

    st.begin()
    var en_out = i18n.format_args(summary, one(Arg.of_plural("n", 3)), st)
    var reads = Reads()
    st.end_frame_into(reads)
    assert_equal(en_out, "3 files")
    assert_false(reads.changed(st))

    assert_true(i18n.set_locale(1, st))
    assert_true(reads.changed(st))
    assert_equal(i18n.format_args(summary, one(Arg.of_plural("n", 3)), st), "3 pliki")


def test_decimal_offset_adjusts_non_integral_value_for_category_and_hash() raises:
    var en = LocaleFormats("en")
    var tpl = "{n, plural, offset:1 =0 {none} one {# more} other {# more}}"

    assert_equal(f(en, tpl, one(Arg.of_decimal("n", dec("2.5")))), "1.5 more")
    assert_equal(f(en, tpl, one(Arg.of_decimal("n", dec("2.50")))), "1.50 more")
    assert_equal(f(en, tpl, one(Arg.of_decimal("n", dec("0.5")))), "-0.5 more")
    assert_equal(f(en, tpl, one(Arg.of_decimal("n", dec("1001.5")))), "1,000.5 more")

    # Exact `=0` still matches BEFORE subtracting `offset:1`.
    assert_equal(f(en, tpl, one(Arg.of_decimal("n", dec("0.0")))), "none")

    var de = LocaleFormats("de")
    assert_equal(f(de, tpl, one(Arg.of_decimal("n", dec("2.5")))), "1,5 more")


def test_high_precision_decimal_offset_avoids_i128_overflow() raises:
    var en = LocaleFormats("en")
    var tpl = "{n, plural, offset:1 one {# more} other {# more}}"

    assert_equal(
        f(en, tpl, one(Arg.of_decimal("n", dec("2.1234567890123456789012345678901234567890")))),
        "1.1234567890123456789012345678901234567890 more",
    )
    assert_equal(
        f(
            en,
            "{n, plural, offset:2 one {# more} other {# more}}",
            one(Arg.of_decimal("n", dec("0.1234567890123456789012345678901234567890"))),
        ),
        "-1.8765432109876543210987654321098765432110 more",
    )
    assert_equal(
        f(en, tpl, one(Arg.of_decimal("n", dec("-2.1234567890123456789012345678901234567890")))),
        "-3.1234567890123456789012345678901234567890 more",
    )


def test_nested_plural_and_selectordinal_quote_hash_with_braces() raises:
    var en = LocaleFormats("en")

    var tpl = "{g, select, a {{n, plural, one {'#}' item} other {# items}} tail '#} other {none}}"
    assert_true(ok(tpl))
    assert_equal(f(en, tpl, two(Arg.of_select("g", "a"), Arg.of_plural("n", 1))), "#} item tail '#")
    assert_equal(f(en, tpl, two(Arg.of_select("g", "a"), Arg.of_plural("n", 2))), "2 items tail '#")
    assert_equal(f(en, tpl, two(Arg.of_select("g", "other"), Arg.of_plural("n", 1))), "none")

    var ord_tpl = "{g, select, other {{ café , selectordinal , one {'#}' {{name}}} other {#th}}}}"
    assert_true(ok(ord_tpl))
    assert_equal(
        f(en, ord_tpl, three(Arg.of_select("g", "other"), Arg.of_plural("café", 1), Arg.of_text("name", "Ada"))),
        "#} Ada",
    )
    assert_equal(
        f(en, ord_tpl, three(Arg.of_select("g", "other"), Arg.of_plural("café", 4), Arg.of_text("name", "Ada"))),
        "4th",
    )

    # A `select` nested inside a `plural` keeps plural `#` quoting active.
    var sel_in_plural = "{n, plural, one {{g, select, a {'#}'} other {#}}} other {#}}"
    assert_true(ok(sel_in_plural))
    assert_equal(f(en, sel_in_plural, two(Arg.of_plural("n", 1), Arg.of_select("g", "a"))), "#}")

    var esc = "{g, select, other {{n, plural, one {'#''}'} other {#}}}}"
    assert_true(ok(esc))
    assert_equal(f(en, esc, two(Arg.of_select("g", "other"), Arg.of_plural("n", 1))), "#'}")

    var db = "{g, select, other {{{name}} {n, plural, one {'#}'} other {#}}}}"
    assert_true(ok(db))
    assert_equal(
        f(en, db, three(Arg.of_select("g", "other"), Arg.of_text("name", "Ada"), Arg.of_plural("n", 1))), "Ada #}"
    )

    var top_plural = "{n, plural, one {'#}'} other {#}}"
    assert_equal(find_matching_brace(top_plural, 0, False).value(), top_plural.byte_length() - 1)
    assert_false(ok("{g, select, other {{n, plural, one {'#}}}}"))

    # Literal branch-body text that resembles an ICU header must not enter plural quoting.
    var fake_plural = "{g, select, other {n, plural, '#}}"
    assert_true(ok(fake_plural))
    assert_equal(f(en, fake_plural, one(Arg.of_select("g", "other"))), "n, plural, '#")
    assert_equal(find_matching_brace(fake_plural, 0, False).value(), fake_plural.byte_length() - 1)

    var nested_fake = "{g, select, other {{m, select, other {n, plural, '#}}}}"
    assert_true(ok(nested_fake))
    assert_equal(
        f(en, nested_fake, two(Arg.of_select("g", "other"), Arg.of_select("m", "other"))), "n, plural, '#"
    )

    # Literal `x, select, a ` inside a plural branch body leaves `{'#}` as a simple placeholder.
    var fake_select = "{n, plural, other {x, select, a {'#}}}"
    assert_true(ok(fake_select))
    assert_equal(f(en, fake_select, two(Arg.of_plural("n", 2), Arg.of_text("'#", "OK"))), "x, select, a OK")

    # Apostrophe immediately before a branch `{` in a selector list stays part of the selector.
    var apos_sel = "{k, select, other {{g, select, a'{x} other {y}}}}"
    assert_true(ok(apos_sel))
    assert_equal(f(en, apos_sel, two(Arg.of_select("k", "other"), Arg.of_select("g", "a'"))), "x")

    assert_equal(parse_block_header("{n, plural, other {#}}", 0).value()[0], KIND_PLURAL)
    assert_equal(parse_block_header("{ n , selectordinal , other {#}}", 0).value()[0], KIND_SELECT_ORDINAL)
    assert_equal(parse_block_header("{café, plural, other {#}}", 0).value()[0], KIND_PLURAL)
    assert_equal(parse_block_header("{n, select, other {x}}", 0).value()[0], KIND_SELECT)
    assert_false(Bool(parse_block_header("{{n, plural, other {#}}}", 0)))
    assert_false(Bool(parse_block_header("{, plural, other {#}}", 0)))
    assert_false(Bool(parse_block_header("{n, plural}", 0)))
    assert_false(Bool(parse_block_header("plain", 0)))
    assert_false(Bool(parse_block_header("{", 1)))
    assert_equal(find_matching_branch_brace(" other {x, select, a {'#}}", 7, True).value(), 25)
    assert_equal(find_matching_brace("{'#}", 0, True).value(), 3)
    assert_false(Bool(find_matching_brace("{", Int.max, False)))
    assert_false(Bool(find_matching_branch_brace("{", Int.max, False)))


def test_exact_u64_and_decimal_plural_selectors() raises:
    var en = LocaleFormats("en")
    var tpl = "{n, plural, =-9223372036854775808 {min} =0 {zero} =9223372036854775808 {mid} =18446744073709551615 {max} other {other}}"
    assert_true(ok(tpl))
    assert_false(ok("{n, plural, =18446744073709551616 {x} other {o}}"))
    assert_false(ok("{n, plural, =-9223372036854775809 {x} other {o}}"))
    assert_false(ok("{n, plural, = {x} other {o}}"))
    assert_false(ok("{n, plural, =1.5 {x} other {o}}"))

    assert_equal(f(en, tpl, one(Arg.of_plural("n", 0))), "zero")
    assert_equal(f(en, tpl, one(Arg.of_plural("n", UInt64(I64_MAX)))), "other")
    assert_equal(f(en, tpl, one(Arg.of_plural("n", UInt64(I64_MAX) + 1))), "mid")
    assert_equal(f(en, tpl, one(Arg.of_plural("n", U64_MAX))), "max")
    assert_equal(f(en, tpl, one(Arg.of_int("n", I64_MIN))), "min")
    assert_equal(f(en, tpl, one(Arg.of_int("n", -1))), "other")

    var raws = ["18446744073709551615.00", "009223372036854775808.0", "-9223372036854775808.0", "-0.00", "+0.0", "-18446744073709551615", "18446744073709551615.5", "-0.5", "18446744073709551616"]
    var expected = ["max", "mid", "min", "zero", "zero", "other", "other", "other", "other"]
    for k in range(len(raws)):
        assert_equal(f(en, tpl, one(Arg.of_decimal("n", dec(raws[k])))), expected[k], raws[k])

    var neg_zero_tpl = "{n, plural, =-0 {nz} other {o}}"
    assert_true(ok(neg_zero_tpl))
    assert_equal(f(en, neg_zero_tpl, one(Arg.of_plural("n", 0))), "nz")
    assert_equal(f(en, neg_zero_tpl, one(Arg.of_plural("n", 1))), "o")
    assert_equal(f(en, neg_zero_tpl, one(Arg.of_int("n", 0))), "nz")
    assert_equal(f(en, neg_zero_tpl, one(Arg.of_decimal("n", dec("-0.00")))), "nz")
    assert_equal(f(en, neg_zero_tpl, one(Arg.of_decimal("n", dec("+0.0")))), "nz")

    var off_tpl = "{n, plural, offset:1 =18446744073709551615 {max} other {other}}"
    assert_equal(f(en, off_tpl, one(Arg.of_plural("n", U64_MAX))), "max")
    assert_equal(f(en, off_tpl, one(Arg.of_decimal("n", dec("18446744073709551615.0")))), "max")


def test_large_offset_plural_and_decimal_ordinal_reduction() raises:
    var ru = LocaleFormats("ru")
    var fr = LocaleFormats("fr")
    var en = LocaleFormats("en")

    # `i64::MIN - 9223372036854775813 = -18446744073709551621` exceeds `u64::MAX` in magnitude.
    assert_equal(
        f(
            ru,
            "{n, plural, offset:9223372036854775813 one {one} few {few} many {many} other {other}}",
            one(Arg.of_int("n", I64_MIN)),
        ),
        "one",
    )
    assert_equal(
        f(
            ru,
            "{n, plural, offset:9223372036854775814 one {one} few {few} many {many} other {other}}",
            one(Arg.of_plural_signed("n", I64_MIN)),
        ),
        "few",
    )
    assert_equal(
        f(
            en,
            "{n, selectordinal, offset:9223372036854775813 one {#st} two {#nd} few {#rd} other {#th}}",
            one(Arg.of_int("n", I64_MIN)),
        ),
        "-18,446,744,073,709,551,621st",
    )
    assert_equal(
        f(
            en,
            "{n, selectordinal, offset:9223372036854775815 one {one} two {two} few {few} other {other}}",
            one(Arg.of_int("n", I64_MIN)),
        ),
        "few",
    )
    assert_equal(
        f(
            fr,
            "{n, plural, offset:9223372036855224192 one {one} many {many} other {other}}",
            one(Arg.of_int("n", I64_MIN)),
        ),
        "many",
    )

    var ord = "{n, selectordinal, one {st} two {nd} few {rd} other {th}}"
    var raws = ["18446744073709551621", "18446744073709551622.00", "-100000000000000000023.0", "100000000000000000011", "18446744073709551621.5", "0000000000000000000000000000.00"]
    var expected = ["st", "nd", "rd", "th", "th", "th"]
    for k in range(len(raws)):
        assert_equal(f(en, ord, one(Arg.of_decimal("n", dec(raws[k])))), expected[k], raws[k])
    assert_equal(
        f(
            en,
            "{n, selectordinal, offset:1 one {st} two {nd} few {rd} other {th}}",
            one(Arg.of_decimal("n", dec("100000000000000000002.00"))),
        ),
        "st",
    )

    assert_equal(reduce_digits_for_plural("0"), 0)
    assert_equal(reduce_digits_for_plural("18446744073709551615"), U64_MAX)
    assert_equal(reduce_digits_for_plural("18446744073709551616"), 1551616)
    assert_equal(reduce_digits_for_plural("18446744073710000000"), 1000000)

    assert_equal(reduce_integral_decimal_for_ordinal("0").value(), 0)
    assert_equal(reduce_integral_decimal_for_ordinal("-0.00").value(), 0)
    assert_equal(reduce_integral_decimal_for_ordinal("+000000000000000000000042.0").value(), 42)
    assert_equal(reduce_integral_decimal_for_ordinal("9999999999999999999").value(), 9999999999999999999)
    assert_equal(reduce_integral_decimal_for_ordinal("10000000000000000000").value(), 1000000)
    assert_equal(reduce_integral_decimal_for_ordinal("-100000000000000000001.000").value(), 1000001)
    var bad = ["", " ", "-", "+", ".", ".0", "1.", "1.5", "1e2", "1.0E3", "12a", "--1", "1.0.0"]
    for b in bad:
        assert_false(Bool(reduce_integral_decimal_for_ordinal(b)), b)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
