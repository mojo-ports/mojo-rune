# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/catalog_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Upstream catalog tests (all 14), ported as-is except where the thread rule applies.

Port notes: the `static` catalogs are local values; a locale's published messages are read through
`catalog.get_message(locale, key)` (a `Messages` value is not shared with the catalog). Thread rule:
the four tests that race threads (`publish_with_drops_losing_concurrent_initializer_before_returning`,
`publish_with_many_concurrent_callers_invokes_exactly_one_initializer`,
`load_json_concurrent_first_load_preserves_single_winner_and_lifetime`,
`get_isolated_skips_missing_keys_and_initializes_once_concurrently`) run their callers one after the
other and check the same outcomes (one winner, later callers lose, the same text is seen). Pointer
identity (`as_ptr`) and the `isolated` cache field have no counterpart, and `publish_with` is
`publish_owned`. `usize::MAX` is written as the literal (`Int.max` for the top value) and `u32::MAX`
as 4294967295. `Debug` equality of `LocaleInfo` is field equality. `I18n` reads take `TrackedState`.
"""

from std.testing import assert_equal, assert_false, assert_true, TestSuite
from rune_core.tracked.mod import TrackedState
from rune_i18n.catalog.mod import (
    Catalog,
    FallbackChain,
    Key,
    LocaleInfo,
    PluralKey,
    fallback_parents,
    normalize_tag,
)
from rune_i18n.catalog.spans import Messages
from rune_i18n.format.mod import PLURAL_ONE, PLURAL_OTHER
from rune_i18n.i18n import I18n
from rune_i18n.packed_keys import PackedKeys

comptime U32_MAX = 4294967295
comptime LRI = "\u2066"
comptime PDI = "\u2069"


def _span(start: Int, length: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for shift in range(0, 32, 8):
        out.append(UInt8((start >> shift) & 0xFF))
    for shift in range(0, 32, 8):
        out.append(UInt8((length >> shift) & 0xFF))
    return out^


def _spans(*entries: Tuple[Int, Int]) -> List[UInt8]:
    var out = List[UInt8]()
    for e in entries:
        out.extend(_span(e[0], e[1]))
    return out^


def _raw(*vals: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for v in vals:
        out.append(UInt8(v))
    return out^


def _later(n: Int) -> List[Messages]:
    var out = List[Messages]()
    for _ in range(n):
        out.append(Messages.later())
    return out^


def _keys(*names: String) -> List[String]:
    var out = List[String]()
    for n in names:
        out.append(n)
    return out^


def _chain(parents: List[Optional[Int]], idx: Int) -> List[Int]:
    var c = FallbackChain(parents, idx)
    return c.to_list()


def _assert_chain(parents: List[Optional[Int]], idx: Int, *expected: Int) raises:
    var got = _chain(parents, idx)
    assert_equal(len(got), len(expected))
    var i = 0
    for e in expected:
        assert_equal(got[i], e)
        i += 1


def _tags(*names: String) -> List[String]:
    var out = List[String]()
    for n in names:
        out.append(n)
    return out^


def _expect_err_blob(mut cat: Catalog, locale: Int, text: String, spans: List[UInt8], mut st: TrackedState) -> Bool:
    try:
        cat.load_blob(locale, text, spans, st)
        return False
    except:
        return True


def _expect_err_json(mut cat: Catalog, locale: Int, json: String, mut st: TrackedState) -> Bool:
    try:
        cat.load_json(locale, json, st)
        return False
    except:
        return True


def _opt_str_eq(got: Optional[String], expected: String) raises:
    assert_true(Bool(got))
    assert_equal(got.value(), expected)


def test_get_returns_none_when_key_index_overflows_span_offset() raises:
    var messages = Messages.new("hi", _raw(0, 0, 0, 0, 2, 0, 0, 0))
    _opt_str_eq(messages.get(0), "hi")
    assert_false(Bool(messages.get(1)))
    assert_false(Bool(messages.get(2305843009213693951)))
    assert_false(Bool(messages.get(2305843009213693952)))
    assert_false(Bool(messages.get(4611686018427387903)))
    assert_false(Bool(messages.get(Int.max)))


def test_get_returns_none_when_span_end_overflows_u32() raises:
    var spans = _spans(
        (0, 2),
        (1, U32_MAX),
        (U32_MAX - 1, 2),
        (U32_MAX - 1, 3),
        (0x80000000, 0x80000000),
        (U32_MAX, 1),
        (1, U32_MAX - 1),
    )
    var messages = Messages.new("hi", spans^)
    _opt_str_eq(messages.get(0), "hi")
    for i in range(1, 7):
        assert_false(Bool(messages.get(i)))


def test_a_locale_left_for_run_time_takes_its_blob_once_and_refuses_another_builds() raises:
    var st = TrackedState()
    var locales = List[LocaleInfo]()
    locales.append(LocaleInfo.new("en", "en", "English", False))
    locales.append(LocaleInfo.new("de", "de", "Deutsch", False))
    var messages = List[Messages]()
    messages.append(Messages.new("hi", _raw(0, 0, 0, 0, 2, 0, 0, 0)))
    messages.append(Messages.later())
    var cat = Catalog.new(_keys("greeting"), List[String](), List[List[Int]](), locales^, messages^)
    var key = Key.named(cat.keys(), "greeting")

    assert_false(cat.present(1))
    assert_true(_expect_err_blob(cat, 1, "hallo", _raw(0, 0, 0, 0, 5), st))
    assert_false(cat.present(1))
    cat.load_blob(1, "hallo", _raw(0, 0, 0, 0, 5, 0, 0, 0), st)
    _opt_str_eq(cat.get_message(1, key.index()), "hallo")
    # Here already: a second blob changes nothing.
    cat.load_blob(1, "moin", _raw(0, 0, 0, 0, 4, 0, 0, 0), st)
    _opt_str_eq(cat.get_message(1, key.index()), "hallo")
    assert_true(_expect_err_blob(cat, 2, "", List[UInt8](), st))


def test_publish_with_drops_losing_concurrent_initializer_before_returning() raises:
    # Single-threaded (thread rule): the first publisher wins, a later one loses, embedded is kept.
    var messages = Messages.later()
    assert_true(messages.publish_owned("winner", _span(0, 6)))
    assert_false(messages.publish_owned("loser", _span(0, 5)))
    _opt_str_eq(messages.get(0), "winner")
    # A later owned publication on an already-loaded locale changes nothing.
    assert_false(messages.publish_owned("second", _span(0, 6)))
    _opt_str_eq(messages.get(0), "winner")

    var embedded = Messages.new("built-in", _span(0, 8))
    assert_false(embedded.publish_owned("ignored", _span(0, 6)))
    assert_false(embedded.publish_owned("ignored", _span(0, 7)))
    _opt_str_eq(embedded.get(0), "built-in")


def test_publish_with_many_concurrent_callers_invokes_exactly_one_initializer() raises:
    # Single-threaded (thread rule): eight callers in turn; exactly the first wins.
    var messages = Messages.later()
    var wins = 0
    var winner = -1
    for idx in range(8):
        if messages.publish_owned("t" + String(idx), _span(0, 2)):
            wins += 1
            winner = idx
    assert_equal(wins, 1)
    assert_equal(winner, 0)
    _opt_str_eq(messages.get(0), "t0")


def test_load_json_concurrent_first_load_preserves_single_winner_and_lifetime() raises:
    # Single-threaded (thread rule): eight loads in turn; the first payload wins for all of them.
    var st = TrackedState()
    var locales = List[LocaleInfo]()
    locales.append(LocaleInfo.new("en", "en", "English", False))
    locales.append(LocaleInfo.new("fr", "fr", "Fran\u00e7ais", False))
    var messages = List[Messages]()
    messages.append(Messages.new("hi", _span(0, 2)))
    messages.append(Messages.later())
    var cat = Catalog.new(_keys("greeting"), List[String](), List[List[Int]](), locales^, messages^)
    var key = Key.named(cat.keys(), "greeting")

    var observed = List[String]()
    for i in range(8):
        cat.load_json(1, '{"greeting": "bonjour-' + String(i) + '"}', st)
        observed.append(cat.get_message(1, key.index()).value())
    assert_true(cat.present(1))
    var winner = observed[0]
    assert_true(winner.startswith("bonjour-"))
    for seen in observed:
        assert_equal(seen, winner)

    # Later loads (valid, invalid, or blob) leave the published table untouched.
    cat.load_json(1, '{"greeting": "salut"}', st)
    cat.load_json(1, "{not valid json", st)
    cat.load_blob(1, "coucou", _span(0, 6), st)
    _opt_str_eq(cat.get_message(1, key.index()), winner)


def test_load_json_retries_after_parse_error_and_preserves_embedded_or_blob_locales() raises:
    var st = TrackedState()
    var locales = List[LocaleInfo]()
    locales.append(LocaleInfo.new("en", "en", "English", False))
    locales.append(LocaleInfo.new("es", "es", "Espa\u00f1ol", False))
    locales.append(LocaleInfo.new("de", "de", "Deutsch", False))
    var messages = List[Messages]()
    messages.append(Messages.new("hi", _span(0, 2)))
    messages.append(Messages.later())
    messages.append(Messages.later())
    var cat = Catalog.new(_keys("greeting"), List[String](), List[List[Int]](), locales^, messages^)

    assert_true(_expect_err_json(cat, 3, '{"greeting": "out"}', st))

    # Invalid JSON and non-object JSON fail without marking the locale present.
    assert_false(cat.present(1))
    assert_true(_expect_err_json(cat, 1, "{not json", st))
    assert_false(cat.present(1))
    assert_true(_expect_err_json(cat, 1, '["not", "an", "object"]', st))
    assert_false(cat.present(1))

    # A later valid load succeeds and installs the table once.
    cat.load_json(1, '{"greeting": "hola"}', st)
    assert_true(cat.present(1))
    _opt_str_eq(cat.get_message(1, 0), "hola")
    cat.load_json(1, '{"greeting": "buenas"}', st)
    _opt_str_eq(cat.get_message(1, 0), "hola")

    # Embedded locale ignores load_json.
    _opt_str_eq(cat.get_message(0, 0), "hi")
    cat.load_json(0, '{"greeting": "hey"}', st)
    _opt_str_eq(cat.get_message(0, 0), "hi")

    # A locale loaded via load_blob ignores subsequent load_json calls.
    cat.load_blob(2, "hallo", _span(0, 5), st)
    _opt_str_eq(cat.get_message(2, 0), "hallo")
    cat.load_json(2, '{"greeting": "servus"}', st)
    _opt_str_eq(cat.get_message(2, 0), "hallo")


def test_fallback_parents_builds_bcp47_chains_case_and_separator_insensitively() raises:
    assert_equal(normalize_tag("  ZH_Hant-HK  "), "zh-hant-hk")
    assert_equal(normalize_tag("de_DE_u_co_phonebk"), "de-de-u-co-phonebk")

    var parents = fallback_parents(
        _tags(
            "en",
            "zh-Hant-HK",
            "ZH_hant",
            "zh",
            "fr",
            "FR_ca",
            "pt",
            "pt-BR",
            "ar",
            "ar-EG",
            "de",
            "de-DE",
            "de-DE-u-co-phonebk",
            "en-x-custom",
            "x-private",
        )
    )
    _assert_chain(parents, 0, 0)
    _assert_chain(parents, 1, 1, 2, 3, 0)
    _assert_chain(parents, 2, 2, 3, 0)
    _assert_chain(parents, 3, 3, 0)
    _assert_chain(parents, 5, 5, 4, 0)
    _assert_chain(parents, 7, 7, 6, 0)
    _assert_chain(parents, 9, 9, 8, 0)
    _assert_chain(parents, 12, 12, 11, 10, 0)
    _assert_chain(parents, 13, 13, 0)
    _assert_chain(parents, 14, 14, 0)

    # Skipped intermediate tag: zh-Hant-HK -> zh -> en when zh-Hant is absent
    var skipped = fallback_parents(_tags("en", "zh", "zh-Hant-HK"))
    _assert_chain(skipped, 2, 2, 1, 0)


def test_fallback_parents_is_acyclic_for_regional_source_duplicates_and_empty_catalog() raises:
    # Source locale 0 is regional ("en-US") while "en" is at index 1: must NOT cycle 0 <-> 1.
    var regional_source = fallback_parents(_tags("en-US", "en", "en-GB"))
    _assert_chain(regional_source, 0, 0)
    _assert_chain(regional_source, 1, 1, 0)
    _assert_chain(regional_source, 2, 2, 1, 0)
    # Out-of-bounds locale falls back directly to source 0.
    _assert_chain(regional_source, 99, 0)

    # Duplicate tags do not point to each other; regional children match first parent occurrence.
    var dupes = fallback_parents(_tags("en", "ru", "ru", "fr", "fr", "fr-CA", "fr-CA"))
    _assert_chain(dupes, 1, 1, 0)
    _assert_chain(dupes, 2, 2, 0)
    _assert_chain(dupes, 5, 5, 3, 0)
    _assert_chain(dupes, 6, 6, 3, 0)

    # Empty catalog produces an empty chain without panicking.
    var empty = fallback_parents(List[String]())
    var chain = FallbackChain(empty, 0)
    assert_false(Bool(chain.next()))


def test_get_isolated_skips_missing_keys_and_initializes_once_concurrently() raises:
    # Unloaded locale returns None.
    var unloaded = Messages.later()
    assert_false(Bool(unloaded.get_isolated(0)))

    # Missing or out-of-bounds keys return None.
    var messages = Messages.new("Save", _spans((0, 4), (U32_MAX, 0)))
    assert_false(Bool(messages.get_isolated(1)))
    assert_false(Bool(messages.get_isolated(99)))

    # Repeated first hits (in turn, thread rule) all see the same isolated text.
    var first = String(LRI) + "Save" + String(PDI)
    for _ in range(8):
        _opt_str_eq(messages.get_isolated(0), first)
    _opt_str_eq(messages.get(0), "Save")
    assert_false(Bool(messages.get_isolated(1)))


def test_load_json_on_rtl_child_stores_only_own_keys_without_baking_ltr_fallback() raises:
    var st = TrackedState()
    var locales = List[LocaleInfo]()
    locales.append(LocaleInfo.new("en", "en", "English", False))
    locales.append(LocaleInfo.new("ar", "ar", "\u0627\u0644\u0639\u0631\u0628\u064a\u0629", True))
    locales.append(
        LocaleInfo.new("ar_eg", "ar-EG", "\u0627\u0644\u0639\u0631\u0628\u064a\u0629 (\u0645\u0635\u0631)", True)
    )
    var messages = List[Messages]()
    messages.append(Messages.new("LocalSave", _spans((0, 5), (5, 4))))
    messages.append(Messages.later())
    messages.append(Messages.later())
    var cat = Catalog.new(_keys("local", "save"), List[String](), List[List[Int]](), locales^, messages^)

    cat.load_json(2, '{"local": "\u0645\u0635\u0631\u064a"}', st)
    _opt_str_eq(cat.get_message(2, 0), "\u0645\u0635\u0631\u064a")
    assert_false(Bool(cat.get_message(2, 1)))


def _check_locale_info(id: String, tag: String, label: String, rtl: Bool, packed: LocaleInfo) raises:
    var direct = LocaleInfo.new(id, tag, label, rtl)
    assert_equal(packed.id(), direct.id())
    assert_equal(packed.tag(), direct.tag())
    assert_equal(packed.label(), direct.label())
    assert_equal(packed.rtl(), direct.rtl())


def test_packed_locale_info_matches_direct_and_handles_bounds() raises:
    var zh = LocaleInfo.from_packed("zhzh-Hans\u7b80\u4f53\u4e2d\u6587", 2, 7, False)
    assert_equal(zh.id().byte_length(), 2)
    assert_equal(zh.tag().byte_length(), 7)
    assert_equal(zh.label().byte_length(), 12)
    assert_false(zh.rtl())

    _check_locale_info("en", "en", "English", False, LocaleInfo.from_packed("enenEnglish", 2, 2, False))
    _check_locale_info("zh", "zh-Hans", "\u7b80\u4f53\u4e2d\u6587", False, zh)
    _check_locale_info(
        "ar", "ar", "\u0627\u0644\u0639\u0631\u0628\u064a\u0629", True,
        LocaleInfo.from_packed("arar\u0627\u0644\u0639\u0631\u0628\u064a\u0629", 2, 2, True),
    )
    _check_locale_info(
        "uz", "uz-Latn-UZ", "O\u02bbzbekcha", False,
        LocaleInfo.from_packed("uzuz-Latn-UZO\u02bbzbekcha", 2, 10, False),
    )
    _check_locale_info("", "", "", False, LocaleInfo.from_packed("", 0, 0, False))

    var mid_utf8 = LocaleInfo.from_packed("caf\u00e9", 4, 1, False)
    assert_equal(mid_utf8.id(), "")
    assert_equal(mid_utf8.tag(), "")
    assert_equal(mid_utf8.label(), "")

    var overflow = LocaleInfo.from_packed("abc", U32_MAX, 2, True)
    assert_equal(overflow.id(), "")
    assert_equal(overflow.tag(), "")
    assert_equal(overflow.label(), "")
    assert_true(overflow.rtl())


def _forms(*rows: List[Int]) -> List[List[Int]]:
    var out = List[List[Int]]()
    for r in rows:
        out.append(r.copy())
    return out^


def _six(a: Int, b: Int, c: Int, d: Int, e: Int, f: Int) -> List[Int]:
    var out = List[Int]()
    out.append(a)
    out.append(b)
    out.append(c)
    out.append(d)
    out.append(e)
    out.append(f)
    return out^


def test_split_messages_and_packed_plurals_match_slice_catalog() raises:
    var st = TrackedState()
    var keys = _keys("hello", "items.one", "items.other", "missing")
    var forms = _forms(
        _six(U32_MAX, U32_MAX, U32_MAX, U32_MAX, U32_MAX, U32_MAX),
        _six(U32_MAX, 1, U32_MAX, U32_MAX, U32_MAX, 2),
    )
    var locales = List[LocaleInfo]()
    locales.append(LocaleInfo.from_packed("enenEnglish", 2, 2, False))
    locales.append(LocaleInfo.from_packed("arar\u0627\u0644\u0639\u0631\u0628\u064a\u0629", 2, 2, True))
    locales.append(LocaleInfo.from_packed("frfrFran\u00e7ais", 2, 2, False))
    var source = Messages.new("Hello1 itemn items", _spans((0, 5), (5, 6), (11, 7), (U32_MAX, 0)))
    var web_pool = String(
        "i18n/ar.0123456789abcdef.txti18n/ar.fedcba9876543210.spansi18n/fr.1111111111111111.txti18n/fr.2222222222222222.spans"
    )
    var web_offs = List[Int]()
    for v in [0, 28, 58, 86, 116]:
        web_offs.append(v)
    var pool_offs = List[Int]()
    for v in [0, 5, 10]:
        pool_offs.append(v)
    var cat = Catalog.new(keys.copy(), List[String](), forms^, locales^, List[Messages]()).with_packed_plurals(
        "ghostitems", pool_offs
    ).with_split_messages(source, _later(2), web_pool, web_offs)

    assert_equal(len(cat.locales()), 3)
    assert_true(cat.present(0))
    assert_false(cat.present(1))
    assert_false(cat.present(2))
    assert_false(cat.present(3))
    var missing = cat.missing_chain(2)
    assert_equal(len(missing), 1)
    assert_equal(missing[0], 2)
    assert_false(Bool(cat.web_assets(0)))
    var a1 = cat.web_assets(1).value().copy()
    assert_equal(a1.text_path, "i18n/ar.0123456789abcdef.txt")
    assert_equal(a1.spans_path, "i18n/ar.fedcba9876543210.spans")
    var a2 = cat.web_assets(2).value().copy()
    assert_equal(a2.text_path, "i18n/fr.1111111111111111.txt")
    assert_equal(a2.spans_path, "i18n/fr.2222222222222222.spans")
    assert_false(Bool(cat.web_assets(3)))
    assert_false(Bool(cat.web_assets(Int.max)))

    cat.load_json(0, '{"hello":"override"}', st)
    assert_equal(cat.revision(), 0)
    assert_true(_expect_err_json(cat, 3, "{}", st))
    cat.load_json(2, '{"hello":"Bonjour"}', st)
    assert_equal(cat.revision(), 1)
    assert_true(cat.present(2))

    var i18n = I18n(cat^)
    assert_equal(i18n.text_in(0, Key.named(keys, "hello")), "Hello")
    assert_equal(i18n.text_in(1, Key.named(keys, "hello")), String(LRI) + "Hello" + String(PDI))
    assert_equal(i18n.text_in(2, Key.named(keys, "hello")), "Bonjour")
    assert_equal(i18n.catalog.plural_name(PluralKey(0)), "ghost")
    assert_equal(i18n.catalog.plural_name(PluralKey(1)), "items")
    assert_equal(i18n.catalog.plural_name(PluralKey(2)), "")
    assert_equal(i18n.plural_form(PluralKey(1), PLURAL_ONE, st), "1 item")
    assert_equal(i18n.plural_form(PluralKey(0), PLURAL_OTHER, st), "ghost")

    var single = List[LocaleInfo]()
    single.append(LocaleInfo.from_packed("enenEnglish", 2, 2, False))
    var one_off = List[Int]()
    one_off.append(0)
    var empty_cat = Catalog.new_packed(
        PackedKeys(List[Int](), List[UInt8](), 0), List[String](), List[List[Int]](), single^, List[Messages]()
    ).with_packed_plurals("", one_off.copy()).with_split_messages(
        Messages.new("", List[UInt8]()), List[Messages](), "", one_off.copy()
    )
    assert_equal(empty_cat.plural_name(PluralKey(0)), "")
    assert_false(Bool(empty_cat.web_assets(0)))
    assert_false(Bool(empty_cat.web_assets(1)))
    assert_true(empty_cat.present(0))
    assert_false(empty_cat.present(1))


def test_packed_embedded_messages_and_malformed_offsets() raises:
    var st = TrackedState()
    var keys = _keys("greeting", "only_en")
    var locales = List[LocaleInfo]()
    locales.append(LocaleInfo.from_packed("enenEnglish", 2, 2, False))
    locales.append(LocaleInfo.from_packed("arar\u0627\u0644\u0639\u0631\u0628\u064a\u0629", 2, 2, True))
    var text_offs = List[Int]()
    for v in [0, 6, 16]:
        text_offs.append(v)
    var spans_offs = List[Int]()
    for v in [0, 16, 32]:
        spans_offs.append(v)
    var bad_offs = List[Int]()
    for v in [3, 1, 99]:
        bad_offs.append(v)
    var all_spans = _spans((0, 2), (2, 4), (0, 10), (U32_MAX, 0))
    var cat = Catalog.new(keys.copy(), List[String](), List[List[Int]](), locales^, List[Messages]()).with_packed_plurals(
        "caf\u00e9", bad_offs
    ).with_embedded_messages("HiStay\u0645\u0631\u062d\u0628\u0627", text_offs, all_spans, spans_offs, _later(2))

    assert_true(cat.present(0))
    assert_true(cat.present(1))
    assert_false(cat.present(2))
    assert_false(Bool(cat.web_assets(0)))
    assert_false(Bool(cat.web_assets(1)))
    cat.load_json(0, '{"greeting":"X"}', st)
    cat.load_blob(1, "", List[UInt8](), st)
    cat.load_blob_owned(1, String(), List[UInt8](), st)
    assert_equal(cat.revision(), 0)
    assert_true(_expect_err_blob(cat, 2, "", List[UInt8](), st))

    var i18n = I18n(cat^)
    assert_equal(i18n.text_in(0, Key.named(keys, "greeting")), "Hi")
    assert_equal(i18n.text_in(1, Key.named(keys, "greeting")), "\u0645\u0631\u062d\u0628\u0627")
    assert_equal(i18n.text_in(1, Key.named(keys, "only_en")), String(LRI) + "Stay" + String(PDI))
    assert_equal(i18n.catalog.plural_name(PluralKey(0)), "")
    assert_equal(i18n.catalog.plural_name(PluralKey(1)), "")
    assert_equal(i18n.catalog.plural_name(PluralKey(U32_MAX)), "")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
