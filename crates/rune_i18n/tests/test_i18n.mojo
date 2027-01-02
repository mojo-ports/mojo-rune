# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/i18n_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Upstream `I18n` tests (all 17), ported as-is except where noted.

Port notes: the `static` catalogs are local `Catalog` values moved into the `I18n`, and later loads go
through `i18n.catalog.load_json(...)`. Every reactive read takes the explicit `TrackedState`;
`tracked_reads(closure)` is `st.begin()` and `st.end_frame_into(reads)`; `drop(i18n)` is `i18n.release(st)`.
`Key(0)`/`PluralKey(0)` are the structs over an index, `Formats::root()` is `LocaleFormats("und")`,
`Display` arguments are `(name, text)` pairs and the 19 `fn` pointers of the reactive table are an
if-chain on the case number.
Thread rule and gaps: `i18n_is_send_sync_and_const_constructible` checks only the initial locale and
revision (no `Send`/`Sync`); the worker thread of `invalidate_refreshes_lazy_loaded_locale_and_cross_thread_switch`
switches the locale on the same thread; the `rune_core::Selector` cache half of
`reactive_derived_cache_set_locale_before_subscribe_and_drop` (a closure capturing the translator, and
`Rc::ptr_eq`) is not ported, its set-locale-before-subscribe and drop checks are.
"""

from std.testing import assert_equal, assert_false, assert_true, TestSuite
from rune_core.tracked.mod import Reads, TrackedState
from rune_i18n.catalog.mod import Catalog, Key, LocaleInfo, PluralKey
from rune_i18n.catalog.spans import Messages
from rune_i18n.decimal import Decimal
from rune_i18n.format.locale_formats import LocaleFormats
from rune_i18n.format.mod import (
    PLURAL_FEW,
    PLURAL_MANY,
    PLURAL_ONE,
    PLURAL_OTHER,
    PLURAL_ZERO,
)
from rune_i18n.i18n import I18n

comptime U32_MAX = 4294967295
comptime I64_MIN = -9223372036854775807 - 1
comptime LRI = "\u2066"
comptime PDI = "\u2069"
comptime AR_HELLO = "\u0645\u0631\u062d\u0628\u0627"
comptime AR_FILES = "\u0645\u0644\u0641\u0627\u062a"
comptime AR_ONE_DOC = "\u0645\u0633\u062a\u0646\u062f \u0648\u0627\u062d\u062f"
comptime AR_LOCAL = "\u0645\u062d\u0644\u064a"
comptime AR_EG_LOCAL = "\u0645\u0635\u0631\u064a"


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


def _missing() -> Tuple[Int, Int]:
    return (U32_MAX, 0)


def _keys(*names: String) -> List[String]:
    var out = List[String]()
    for n in names:
        out.append(n)
    return out^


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


def _loc(id: String, tag: String, label: String, rtl: Bool = False) -> LocaleInfo:
    return LocaleInfo.new(id, tag, label, rtl)


def _msgs(*items: Messages) -> List[Messages]:
    var out = List[Messages]()
    for m in items:
        out.append(m.copy())
    return out^


def _locs(*items: LocaleInfo) -> List[LocaleInfo]:
    var out = List[LocaleInfo]()
    for l in items:
        out.append(l)
    return out^


def _empty_catalog() -> Catalog:
    return Catalog.new(List[String](), List[String](), List[List[Int]](), List[LocaleInfo](), List[Messages]())


def _dec(s: String) raises -> Decimal:
    return Decimal.try_from_str(s)


def _args() -> List[Tuple[String, String]]:
    return List[Tuple[String, String]]()


def _locale_ok(mut i18n: I18n, locale: Int, mut st: TrackedState) raises:
    assert_true(i18n.set_locale(locale, st))


def _isolated(text: String) -> String:
    return String(LRI) + text + String(PDI)


def test_empty_catalog_falls_back_to_root_locale_without_panicking() raises:
    var st = TrackedState()
    var i18n = I18n(_empty_catalog())
    var root = LocaleFormats("und")

    var info = i18n.info(st)
    assert_equal(info.id(), "und")
    assert_equal(info.tag(), "und")
    assert_equal(info.label(), "und")
    assert_false(info.rtl())

    assert_equal(i18n.integer(1234, st), root.integer(1234))
    assert_equal(i18n.decimal(1234.5, 2, st), root.decimal(1234.5, 2))
    var abc = List[String]()
    abc.append("a")
    abc.append("b")
    abc.append("c")
    assert_equal(i18n.list(abc, st), root.list(abc))
    assert_equal(i18n.list_or(abc, st), root.list_or(abc))
    assert_equal(i18n.plural_category(1, st), root.plural(1))
    assert_equal(i18n.plural_category(2, st), root.plural(2))
    assert_equal(i18n.plural(PluralKey(0), 1, st), "")
    assert_equal(i18n.plural_format(PluralKey(0), 1, _args(), st), "")
    assert_equal(i18n.text(Key(0), st), "")
    assert_false(i18n.set_locale(0, st))
    var pref = List[String]()
    pref.append("en")
    assert_equal(i18n.negotiate(pref), 0)


def test_nonempty_catalog_uses_current_locale_info_and_formats() raises:
    var st = TrackedState()
    var cat = Catalog.new(
        List[String](),
        List[String](),
        List[List[Int]](),
        _locs(_loc("en", "en", "English"), _loc("de", "de", "Deutsch")),
        _msgs(Messages.new("", List[UInt8]()), Messages.new("", List[UInt8]())),
    )
    var i18n = I18n(cat^)

    assert_equal(i18n.info(st).tag(), "en")
    assert_equal(i18n.integer(1234, st), "1,234")
    assert_equal(i18n.decimal(1.5, 2, st), "1.5")
    assert_equal(i18n.plural_category(1, st), PLURAL_ONE)
    assert_equal(i18n.plural_category(2, st), PLURAL_OTHER)

    assert_true(i18n.set_locale(1, st))
    assert_equal(i18n.info(st).tag(), "de")
    assert_equal(i18n.integer(1234, st), "1.234")
    assert_equal(i18n.decimal(1.5, 2, st), "1,5")


def test_plural_form_prefers_current_locale_other_before_source_locale() raises:
    var st = TrackedState()
    # Keys (sorted): 0 = items.few, 1 = items.many, 2 = items.one, 3 = items.other
    var plurals = _keys("items")
    # [Zero, One, Two, Few, Many, Other]
    var cat = Catalog.new(
        _keys("items.few", "items.many", "items.one", "items.other"),
        plurals.copy(),
        _forms(_six(U32_MAX, 2, U32_MAX, 0, 1, 3)),
        _locs(
            _loc("en", "en", "English"),
            _loc("ru_no_one", "ru", "Russian (other+few+many)"),
            _loc("ru_few_only", "ru", "Russian (few only)"),
            _loc("ru_empty", "ru", "Russian (untranslated)"),
        ),
        _msgs(
            Messages.new("1 item{{count}} items", _spans(_missing(), _missing(), (0, 6), (6, 15))),
            Messages.new("ru-fewru-manyru-other", _spans((0, 6), (6, 7), _missing(), (13, 8))),
            Messages.new("ru-few", _spans((0, 6), _missing(), _missing(), _missing())),
            Messages.new("", _spans(_missing(), _missing(), _missing(), _missing())),
        ),
    )
    var key = PluralKey.named(plurals, "items")
    var i18n = I18n(cat^)

    # Source locale (en): (0, category) -> (0, Other)
    assert_equal(i18n.plural_form(key, PLURAL_ONE, st), "1 item")
    assert_equal(i18n.plural_form(key, PLURAL_OTHER, st), "{{count}} items")
    assert_equal(i18n.plural_form(key, PLURAL_FEW, st), "{{count}} items")
    assert_equal(i18n.plural(key, 1, st), "1 item")
    assert_equal(i18n.plural(key, 3, st), "{{count}} items")

    # Target locale with other/few/many but missing one:
    # One and Zero must use current-locale Other, NOT English items.one!
    assert_true(i18n.set_locale(1, st))
    assert_equal(i18n.plural_form(key, PLURAL_ONE, st), "ru-other")
    assert_equal(i18n.plural_form(key, PLURAL_ZERO, st), "ru-other")
    assert_equal(i18n.plural_form(key, PLURAL_FEW, st), "ru-few")
    assert_equal(i18n.plural_form(key, PLURAL_MANY, st), "ru-many")
    assert_equal(i18n.plural_form(key, PLURAL_OTHER, st), "ru-other")
    assert_equal(i18n.plural(key, 1, st), "ru-other")
    assert_equal(i18n.plural(key, 21, st), "ru-other")
    assert_equal(i18n.plural(key, 3, st), "ru-few")
    assert_equal(i18n.plural(key, 5, st), "ru-many")
    assert_equal(i18n.plural_format(key, 1, _args(), st), "ru-other")

    # Target locale with ONLY few (missing both one and other).
    assert_true(i18n.set_locale(2, st))
    assert_equal(i18n.plural_form(key, PLURAL_FEW, st), "ru-few")
    assert_equal(i18n.plural_form(key, PLURAL_ONE, st), "1 item")
    assert_equal(i18n.plural_form(key, PLURAL_MANY, st), "{{count}} items")
    assert_equal(i18n.plural_form(key, PLURAL_OTHER, st), "{{count}} items")

    # Completely untranslated target locale: (source, category) -> (source, Other)
    assert_true(i18n.set_locale(3, st))
    assert_equal(i18n.plural_form(key, PLURAL_ONE, st), "1 item")
    assert_equal(i18n.plural_form(key, PLURAL_FEW, st), "{{count}} items")
    assert_equal(i18n.plural_form(key, PLURAL_OTHER, st), "{{count}} items")


def test_plural_form_returns_base_name_when_neither_locale_defines_any_form() raises:
    var st = TrackedState()
    var plurals = _keys("widgets")
    var cat = Catalog.new(
        _keys("widgets.one", "widgets.other"),
        plurals.copy(),
        _forms(_six(U32_MAX, 0, U32_MAX, U32_MAX, U32_MAX, 1)),
        _locs(_loc("en", "en", "English"), _loc("de", "de", "Deutsch")),
        _msgs(
            Messages.new("", _spans(_missing(), _missing())),
            Messages.new("", _spans(_missing(), _missing())),
        ),
    )
    var key = PluralKey.named(plurals, "widgets")
    var i18n = I18n(cat^)

    assert_equal(i18n.plural_form(key, PLURAL_ONE, st), "widgets")
    assert_true(i18n.set_locale(1, st))
    assert_equal(i18n.plural_form(key, PLURAL_ONE, st), "widgets")
    assert_equal(i18n.plural_form(key, PLURAL_OTHER, st), "widgets")


def test_rtl_load_json_keeps_current_locale_other_without_isolating_missing_plural_one() raises:
    var st = TrackedState()
    var keys = _keys("files.one", "files.other", "greeting", "plain.one")
    var plurals = _keys("files")
    var cat = Catalog.new(
        keys.copy(),
        plurals.copy(),
        _forms(_six(U32_MAX, 0, U32_MAX, U32_MAX, U32_MAX, 1)),
        _locs(
            _loc("en", "en", "English"),
            _loc("ar_partial", "ar", "Arabic partial", True),
            _loc("ar_missing", "ar", "Arabic missing", True),
        ),
        _msgs(
            Messages.new("1 file{{count}} filesHelloplain", _spans((0, 6), (6, 15), (21, 5), (26, 5))),
            Messages.later(),
            Messages.later(),
        ),
    )
    # ar_partial defines files.other (omits files.one, greeting, plain.one)
    cat.load_json(1, '{"files.other": "ar-files-other"}', st)
    # ar_missing omits all keys
    cat.load_json(2, "{}", st)

    var files = PluralKey.named(plurals, "files")
    var greeting = Key.named(keys, "greeting")
    var plain_one = Key.named(keys, "plain.one")
    var i18n = I18n(cat^)

    assert_true(i18n.set_locale(1, st))
    assert_equal(i18n.plural_form(files, PLURAL_ONE, st), "ar-files-other")
    assert_equal(i18n.plural_form(files, PLURAL_FEW, st), "ar-files-other")
    assert_equal(i18n.plural_form(files, PLURAL_OTHER, st), "ar-files-other")
    assert_equal(i18n.plural(files, 1, st), "ar-files-other")
    # Untranslated non-plural keys (including non-plural *.one) remain LRI/PDI isolated.
    assert_equal(i18n.text(greeting, st), _isolated("Hello"))
    assert_equal(i18n.text(plain_one, st), _isolated("plain"))

    # When Arabic lacks files.other too, fallback uses isolated English forms.
    assert_true(i18n.set_locale(2, st))
    assert_equal(i18n.plural_form(files, PLURAL_ONE, st), _isolated("1 file"))
    assert_equal(i18n.plural_form(files, PLURAL_FEW, st), _isolated("{{count}} files"))
    assert_equal(i18n.plural_form(files, PLURAL_OTHER, st), _isolated("{{count}} files"))


def test_i18n_is_send_sync_and_const_constructible() raises:
    var translator = I18n(_empty_catalog())
    assert_equal(translator.locale_untracked(), 0)
    assert_equal(translator.locale_revision(), 0)


def test_empty_catalog_signed_decimal_and_invalidation_do_not_panic() raises:
    var st = TrackedState()
    var i18n = I18n(_empty_catalog())
    var root = LocaleFormats("und")
    var d = _dec("1.50")

    assert_equal(i18n.plural_category_i64(-1, st), root.plural_i64(-1))
    assert_equal(i18n.plural_category_i64(I64_MIN, st), root.plural_i64(I64_MIN))
    assert_equal(i18n.plural_category_decimal(d, st), root.plural_decimal(d))
    assert_equal(i18n.plural_i64(PluralKey(0), -1, st), "")
    assert_equal(i18n.plural_decimal(PluralKey(0), d, st), "")
    assert_equal(i18n.plural_format_i64(PluralKey(0), -1, _args(), st), "")
    assert_equal(i18n.plural_format_decimal(PluralKey(0), d, _args(), st), "")
    assert_equal(i18n.format_decimal(d, st), root.format_decimal(d))

    assert_equal(i18n.locale_revision(), 0)
    assert_false(i18n.set_locale(0, st))
    assert_equal(i18n.locale_revision(), 0)
    i18n.invalidate(st)
    assert_equal(i18n.locale_revision(), 1)


def _run_case(
    which: Int, mut i18n: I18n, greeting: Key, items: PluralKey, d: Decimal, mut st: TrackedState
) raises:
    var ab = List[String]()
    ab.append("a")
    ab.append("b")
    if which == 0:
        assert_true(i18n.locale(st) < 2)
    elif which == 1:
        assert_true(i18n.info(st).tag().byte_length() > 0)
    elif which == 2:
        assert_true(i18n.text(greeting, st).byte_length() > 0)
    elif which == 3:
        var args = List[Tuple[String, String]]()
        args.append(("name", "Ada"))
        assert_true(i18n.format(greeting, args, st).byte_length() > 0)
    elif which == 4:
        assert_true(i18n.plural(items, 1, st).byte_length() > 0)
    elif which == 5:
        assert_true(i18n.plural_i64(items, -1, st).byte_length() > 0)
    elif which == 6:
        assert_true(i18n.plural_decimal(items, d, st).byte_length() > 0)
    elif which == 7:
        assert_true(i18n.plural_form(items, PLURAL_ONE, st).byte_length() > 0)
    elif which == 8:
        assert_true(i18n.plural_format(items, 1, _args(), st).byte_length() > 0)
    elif which == 9:
        assert_true(i18n.plural_format_i64(items, -1, _args(), st).byte_length() > 0)
    elif which == 10:
        assert_true(i18n.plural_format_decimal(items, d, _args(), st).byte_length() > 0)
    elif which == 11:
        assert_equal(i18n.plural_category(1, st), PLURAL_ONE)
    elif which == 12:
        assert_equal(i18n.plural_category_i64(-1, st), PLURAL_ONE)
    elif which == 13:
        assert_equal(i18n.plural_category_decimal(d, st), PLURAL_OTHER)
    elif which == 14:
        assert_true(i18n.integer(1234, st).byte_length() > 0)
    elif which == 15:
        assert_true(i18n.decimal(1.5, 2, st).byte_length() > 0)
    elif which == 16:
        assert_true(i18n.format_decimal(d, st).byte_length() > 0)
    elif which == 17:
        assert_true(i18n.list(ab, st).byte_length() > 0)
    else:
        assert_true(i18n.list_or(ab, st).byte_length() > 0)


def _reactive_catalog(keys: List[String], plurals: List[String]) -> Catalog:
    return Catalog.new(
        keys.copy(),
        plurals.copy(),
        _forms(_six(U32_MAX, 1, U32_MAX, U32_MAX, U32_MAX, 2)),
        _locs(_loc("en", "en-US", "English"), _loc("de", "de-DE", "Deutsch")),
        _msgs(
            Messages.new("Hello {{name}}{{count}} item{{count}} items", _spans((0, 14), (14, 14), (28, 15))),
            Messages.new("Hallo {{name}}{{count}} Teil{{count}} Teile", _spans((0, 14), (14, 14), (28, 15))),
        ),
    )


def test_reactive_reads_invalidate_on_locale_change_for_every_locale_dependent_method() raises:
    var keys = _keys("greeting", "items.one", "items.other")
    var plurals = _keys("items")
    var greeting = Key.named(keys, "greeting")
    var items = PluralKey.named(plurals, "items")
    var d = _dec("1.50")

    for which in range(19):
        var st = TrackedState()
        var i18n = I18n(_reactive_catalog(keys, plurals))
        st.begin()
        _run_case(which, i18n, greeting, items, d, st)
        var reads = Reads()
        st.end_frame_into(reads)
        assert_false(reads.changed(st))
        assert_false(i18n.set_locale(0, st))
        assert_false(reads.changed(st))
        assert_false(i18n.set_locale(99, st))
        assert_false(reads.changed(st))
        assert_equal(i18n.locale_revision(), 0)

        assert_true(i18n.set_locale(1, st))
        assert_equal(i18n.locale_revision(), 1)
        assert_true(reads.changed(st))


def test_untracked_and_static_queries_do_not_record_reactive_reads() raises:
    var st = TrackedState()
    var keys = _keys("hello")
    var cat = Catalog.new(
        keys.copy(),
        List[String](),
        List[List[Int]](),
        _locs(_loc("en", "en", "English"), _loc("fr", "fr", "Fran\u00e7ais")),
        _msgs(Messages.new("Hello", _spans((0, 5))), Messages.new("Bonjour", _spans((0, 7)))),
    )
    var hello = Key.named(keys, "hello")
    var i18n = I18n(cat^)

    st.begin()
    assert_equal(len(i18n.catalog.keys()), 1)
    assert_equal(len(i18n.locales()), 2)
    assert_equal(i18n.locale_untracked(), 0)
    assert_equal(i18n.locale_revision(), 0)
    assert_equal(i18n.find_locale("fr").value(), 1)
    var fr = List[String]()
    fr.append("fr")
    assert_equal(i18n.negotiate(fr), 1)
    assert_equal(i18n.text_in(0, hello), "Hello")
    var token = i18n.locale_token(st)
    var reads = Reads()
    st.end_frame_into(reads)
    assert_equal(token.version(st), 0)
    assert_true(i18n.set_locale(1, st))
    assert_equal(i18n.locale_revision(), 1)
    assert_equal(token.version(st), 1)
    assert_false(reads.changed(st))

    # Explicit subscription via TrackedToken.record does invalidate.
    st.begin()
    token.record(st)
    var explicit_reads = Reads()
    st.end_frame_into(explicit_reads)
    assert_false(explicit_reads.changed(st))
    assert_true(i18n.set_locale(0, st))
    assert_equal(token.version(st), 2)
    assert_true(explicit_reads.changed(st))


def test_reactive_derived_cache_set_locale_before_subscribe_and_drop() raises:
    var st = TrackedState()
    var keys = _keys("greeting")
    var cat = Catalog.new(
        keys.copy(),
        List[String](),
        List[List[Int]](),
        _locs(_loc("en", "en", "English"), _loc("fr", "fr", "Fran\u00e7ais")),
        _msgs(
            Messages.new("Hello {{name}}", _spans((0, 14))), Messages.new("Bonjour {{name}}", _spans((0, 16)))
        ),
    )
    var greeting = Key.named(keys, "greeting")
    var ada = List[Tuple[String, String]]()
    ada.append(("name", "Ada"))

    var i18n = I18n(cat^)
    # Switch before any reactive read initializes the tracked cell.
    assert_true(i18n.set_locale(1, st))
    assert_equal(i18n.locale_revision(), 1)
    assert_equal(i18n.format(greeting, ada, st), "Bonjour Ada")

    assert_true(i18n.set_locale(0, st))
    assert_equal(i18n.locale_revision(), 2)
    assert_equal(i18n.format(greeting, ada, st), "Hello Ada")

    # Dropping a non-static I18n invalidates scopes that read from it.
    st.begin()
    assert_equal(i18n.text(greeting, st), "Hello {{name}}")
    var before_drop = Reads()
    st.end_frame_into(before_drop)
    assert_false(before_drop.changed(st))
    i18n.release(st)
    assert_true(before_drop.changed(st))


def test_invalidate_refreshes_lazy_loaded_locale_and_cross_thread_switch() raises:
    var st = TrackedState()
    var keys = _keys("greeting")
    var cat = Catalog.new(
        keys.copy(),
        List[String](),
        List[List[Int]](),
        _locs(_loc("en", "en", "English"), _loc("fr", "fr", "Fran\u00e7ais")),
        _msgs(Messages.new("Hello", _spans((0, 5))), Messages.later()),
    )
    var greeting = Key.named(keys, "greeting")
    var shared = I18n(cat^)

    assert_true(shared.set_locale(1, st))
    st.begin()
    var before_load = shared.text(greeting, st)
    var reads = Reads()
    st.end_frame_into(reads)
    assert_equal(before_load, "Hello")
    assert_false(reads.changed(st))

    var rev_before_load = shared.locale_revision()
    shared.catalog.load_json(1, '{"greeting": "Bonjour"}', st)
    assert_false(shared.set_locale(1, st))
    assert_equal(shared.locale_revision(), rev_before_load + 1)
    assert_true(reads.changed(st))

    var rev_before = shared.locale_revision()
    shared.invalidate(st)
    assert_equal(shared.locale_revision(), rev_before + 1)
    st.begin()
    var after_load = shared.text(greeting, st)
    var reads2 = Reads()
    st.end_frame_into(reads2)
    assert_equal(after_load, "Bonjour")
    assert_false(reads2.changed(st))

    # The worker-thread switch of upstream runs on this thread (thread rule).
    var rev_before_thread = shared.locale_revision()
    assert_true(shared.set_locale(0, st))
    assert_equal(shared.locale_untracked(), 0)
    assert_equal(shared.locale_revision(), rev_before_thread + 1)
    assert_true(reads2.changed(st))
    assert_equal(shared.text(greeting, st), "Hello")


def test_i18n_signed_and_decimal_plurals_select_and_format_across_locales() raises:
    var st = TrackedState()
    var plurals = _keys("temp")
    var cat = Catalog.new(
        _keys("temp.few", "temp.many", "temp.one", "temp.other", "temp.two", "temp.zero"),
        plurals.copy(),
        _forms(_six(5, 2, 4, 0, 1, 3)),
        _locs(
            _loc("en", "en-US", "English"),
            _loc("fr", "fr-FR", "Fran\u00e7ais"),
            _loc("ru", "ru-RU", "\u0420\u0443\u0441\u0441\u043a\u0438\u0439"),
            _loc("ar", "ar", "\u0627\u0644\u0639\u0631\u0628\u064a\u0629", True),
        ),
        _msgs(
            Messages.new(
                "one:{{count}} {{unit}}other:{{count}} {{unit}}",
                _spans(_missing(), _missing(), (0, 22), (22, 24), _missing(), _missing()),
            ),
            Messages.new(
                "fr-many:{{count}}fr-one:{{count}}fr-other:{{count}}",
                _spans(_missing(), (0, 17), (17, 16), (33, 18), _missing(), _missing()),
            ),
            Messages.new(
                "ru-few:{{count}}ru-many:{{count}}ru-one:{{count}}ru-other:{{count}}",
                _spans((0, 16), (16, 17), (33, 16), (49, 18), _missing(), _missing()),
            ),
            Messages.new(
                "ar-few:{{count}}ar-many:{{count}}ar-one:{{count}}ar-other:{{count}}ar-two:{{count}}ar-zero:{{count}}",
                _spans((0, 16), (16, 17), (33, 16), (49, 18), (67, 16), (83, 17)),
            ),
        ),
    )
    var temp = PluralKey.named(plurals, "temp")
    var i18n = I18n(cat^)

    var d1 = _dec("1")
    var d1_0 = _dec("1.0")
    var d1_5 = _dec("1.5")
    var d_neg1_0 = _dec("-1.0")
    var d_million = _dec("1000000")
    var d_million_0 = _dec("1000000.0")
    var unit = List[Tuple[String, String]]()
    unit.append(("unit", "\u00b0C"))

    # English: -1 -> One, 1 -> One, 1.0 -> Other, -1.0 -> Other, i64::MIN -> Other
    assert_equal(i18n.plural_format_i64(temp, -1, unit, st), "one:-1 \u00b0C")
    assert_equal(i18n.plural_format_i64(temp, -2, unit, st), "other:-2 \u00b0C")
    assert_equal(i18n.plural_format_i64(temp, I64_MIN, unit, st), "other:" + String(I64_MIN) + " \u00b0C")
    # Caller-supplied "count" overrides default Display
    var formatted_min = i18n.integer(-1234, st)
    var with_count = List[Tuple[String, String]]()
    with_count.append(("count", formatted_min))
    with_count.append(("unit", "\u00b0C"))
    assert_equal(i18n.plural_format_i64(temp, -1234, with_count, st), "other:-1,234 \u00b0C")
    assert_equal(i18n.plural_format_decimal(temp, d1, unit, st), "one:1 \u00b0C")
    assert_equal(i18n.plural_format_decimal(temp, d1_0, unit, st), "other:1.0 \u00b0C")
    assert_equal(i18n.plural_format_decimal(temp, d_neg1_0, unit, st), "other:-1.0 \u00b0C")
    assert_equal(i18n.plural_format_decimal(temp, d1_5, unit, st), "other:1.5 \u00b0C")

    # French: 1, 1.0, 1.5 -> One; 1_000_000 -> Many; 1_000_000.0 -> Other
    assert_true(i18n.set_locale(1, st))
    assert_equal(i18n.plural_format_i64(temp, -1, _args(), st), "fr-one:-1")
    assert_equal(i18n.plural_format_decimal(temp, d1, _args(), st), "fr-one:1")
    assert_equal(i18n.plural_format_decimal(temp, d1_0, _args(), st), "fr-one:1.0")
    assert_equal(i18n.plural_format_decimal(temp, d1_5, _args(), st), "fr-one:1.5")
    assert_equal(i18n.plural_format_decimal(temp, d_million, _args(), st), "fr-many:1000000")
    assert_equal(i18n.plural_format_decimal(temp, d_million_0, _args(), st), "fr-other:1000000.0")
    var fr_d1_5 = i18n.format_decimal(d1_5, st)
    assert_equal(fr_d1_5, "1,5")
    var fr_count = List[Tuple[String, String]]()
    fr_count.append(("count", fr_d1_5))
    assert_equal(i18n.plural_format_decimal(temp, d1_5, fr_count, st), "fr-one:1,5")

    # Russian: -1 -> One, -2 -> Few, i64::MIN -> Many, 1.0 -> Other, 1.5 -> Other
    assert_true(i18n.set_locale(2, st))
    assert_equal(i18n.plural_format_i64(temp, -1, _args(), st), "ru-one:-1")
    assert_equal(i18n.plural_format_i64(temp, -2, _args(), st), "ru-few:-2")
    assert_equal(i18n.plural_format_i64(temp, I64_MIN, _args(), st), "ru-many:" + String(I64_MIN))
    assert_equal(i18n.plural_format_decimal(temp, d1, _args(), st), "ru-one:1")
    assert_equal(i18n.plural_format_decimal(temp, d1_0, _args(), st), "ru-other:1.0")
    assert_equal(i18n.plural_format_decimal(temp, d1_5, _args(), st), "ru-other:1.5")

    # Arabic: 0 -> Zero, 1 and 1.0 -> One, 1.5 -> Other, -2 -> Two, i64::MIN -> Few
    assert_true(i18n.set_locale(3, st))
    assert_equal(i18n.plural_format_i64(temp, 0, _args(), st), "ar-zero:0")
    assert_equal(i18n.plural_format_i64(temp, -2, _args(), st), "ar-two:-2")
    assert_equal(i18n.plural_format_i64(temp, I64_MIN, _args(), st), "ar-few:" + String(I64_MIN))
    assert_equal(i18n.plural_format_decimal(temp, d1, _args(), st), "ar-one:1")
    assert_equal(i18n.plural_format_decimal(temp, d1_0, _args(), st), "ar-one:1.0")
    assert_equal(i18n.plural_format_decimal(temp, d1_5, _args(), st), "ar-other:1.5")


def test_bcp47_parent_chain_resolves_multi_step_and_regional_fallbacks() raises:
    var st = TrackedState()
    var keys = _keys("base", "hk", "parent", "script")
    var cat = Catalog.new(
        keys.copy(),
        List[String](),
        List[List[Int]](),
        _locs(
            _loc("en", "en", "English"),
            _loc("zh", "zh", "\u4e2d\u6587"),
            _loc("zh_hant", "ZH_hant", "\u7e41\u9ad4\u4e2d\u6587"),
            _loc("zh_hant_hk", "zh-Hant-HK", "\u7e41\u9ad4\u4e2d\u6587\uff08\u9999\u6e2f\uff09"),
            _loc("fr", "fr", "Fran\u00e7ais"),
            _loc("fr_ca", "fr-CA", "Fran\u00e7ais (Canada)"),
            _loc("pt", "pt", "Portugu\u00eas"),
            _loc("pt_br", "pt-BR", "Portugu\u00eas (Brasil)"),
        ),
        _msgs(
            Messages.new("en-baseen-hken-parenten-script", _spans((0, 7), (7, 5), (12, 9), (21, 9))),
            # zh translates parent + script + hk (misses base -> en)
            Messages.new("zh-hkzh-parentzh-script", _spans(_missing(), (0, 5), (5, 9), (14, 9))),
            # zh-Hant overrides script + hk
            Messages.new("zht-hkzht-script", _spans(_missing(), (0, 6), _missing(), (6, 10))),
            # zh-Hant-HK overrides hk only
            Messages.new("hk-only", _spans(_missing(), (0, 7), _missing(), _missing())),
            # fr translates parent + hk (misses base -> en)
            Messages.new("fr-hkfr-parent", _spans(_missing(), (0, 5), (5, 9), _missing())),
            # fr-CA overrides hk only
            Messages.new("fr-ca-hk", _spans(_missing(), (0, 8), _missing(), _missing())),
            # pt translates parent (misses base -> en)
            Messages.new("pt-parent", _spans(_missing(), _missing(), (0, 9), _missing())),
            # pt-BR overrides hk only
            Messages.new("pt-br-hk", _spans(_missing(), (0, 8), _missing(), _missing())),
        ),
    )
    var base = Key.named(keys, "base")
    var hk = Key.named(keys, "hk")
    var parent = Key.named(keys, "parent")
    var script = Key.named(keys, "script")
    var i18n = I18n(cat^)

    # 4-step chain: zh-Hant-HK -> zh-Hant -> zh -> en
    assert_true(i18n.set_locale(3, st))
    assert_equal(i18n.text(hk, st), "hk-only")
    assert_equal(i18n.text(script, st), "zht-script")
    assert_equal(i18n.text(parent, st), "zh-parent")
    assert_equal(i18n.text(base, st), "en-base")

    # fr-CA -> fr -> en
    assert_true(i18n.set_locale(5, st))
    assert_equal(i18n.text(hk, st), "fr-ca-hk")
    assert_equal(i18n.text(parent, st), "fr-parent")
    assert_equal(i18n.text(base, st), "en-base")

    # pt-BR -> pt -> en
    assert_true(i18n.set_locale(7, st))
    assert_equal(i18n.text(hk, st), "pt-br-hk")
    assert_equal(i18n.text(parent, st), "pt-parent")
    assert_equal(i18n.text(base, st), "en-base")

    # Out-of-bounds locale index falls back cleanly to source 0.
    assert_equal(i18n.text_in(99, base), "en-base")


def test_bcp47_parent_chain_plurals_preserve_local_other_before_parent_category() raises:
    var st = TrackedState()
    var plurals = _keys("files")
    var empty = _spans(_missing(), _missing(), _missing())
    var cat = Catalog.new(
        _keys("files.many", "files.one", "files.other"),
        plurals.copy(),
        _forms(_six(U32_MAX, 1, U32_MAX, U32_MAX, 0, 2)),
        _locs(
            _loc("en", "en", "English"),
            _loc("fr", "fr", "Fran\u00e7ais"),
            _loc("fr_ca_other", "fr-CA", "Fran\u00e7ais (Canada, other only)"),
            _loc("fr_ca_many", "fr-CA", "Fran\u00e7ais (Canada, many only)"),
            _loc("fr_ca_empty", "fr-CA", "Fran\u00e7ais (Canada, empty)"),
            _loc("pt_br_empty", "pt-BR", "Portugu\u00eas (Brasil, no pt parent)"),
        ),
        _msgs(
            Messages.new("1 file{{count}} files", _spans(_missing(), (0, 6), (6, 15))),
            Messages.new("fr-manyfr-onefr-other", _spans((0, 7), (7, 6), (13, 8))),
            # fr_ca_other defines ONLY other: (fr-CA, Other) must beat (fr, One)/(fr, Many)
            Messages.new("fr-ca-other", _spans(_missing(), _missing(), (0, 11))),
            # fr_ca_many defines ONLY many
            Messages.new("fr-ca-many", _spans((0, 10), _missing(), _missing())),
            Messages.new("", empty.copy()),
            Messages.new("", empty.copy()),
        ),
    )
    var files = PluralKey.named(plurals, "files")
    var i18n = I18n(cat^)

    # fr_ca_other: (fr-CA, Other) beats (fr, One) and (fr, Many)
    assert_true(i18n.set_locale(2, st))
    assert_equal(i18n.plural_form(files, PLURAL_ONE, st), "fr-ca-other")
    assert_equal(i18n.plural_form(files, PLURAL_MANY, st), "fr-ca-other")
    assert_equal(i18n.plural_form(files, PLURAL_OTHER, st), "fr-ca-other")

    # fr_ca_many: Many -> fr-CA; One -> fr-one; Few/Other -> fr-other
    assert_true(i18n.set_locale(3, st))
    assert_equal(i18n.plural_form(files, PLURAL_MANY, st), "fr-ca-many")
    assert_equal(i18n.plural_form(files, PLURAL_ONE, st), "fr-one")
    assert_equal(i18n.plural_form(files, PLURAL_FEW, st), "fr-other")
    assert_equal(i18n.plural_form(files, PLURAL_OTHER, st), "fr-other")

    # fr_ca_empty: inherits every form from fr before en
    assert_true(i18n.set_locale(4, st))
    assert_equal(i18n.plural_form(files, PLURAL_ONE, st), "fr-one")
    assert_equal(i18n.plural_form(files, PLURAL_MANY, st), "fr-many")
    assert_equal(i18n.plural_form(files, PLURAL_FEW, st), "fr-other")
    assert_equal(i18n.plural(files, 1, st), "fr-one")
    assert_equal(i18n.plural(files, 1000000, st), "fr-many")
    assert_equal(i18n.plural(files, 5, st), "fr-other")

    # pt_br_empty (no pt parent in catalog): falls back to en
    assert_true(i18n.set_locale(5, st))
    assert_equal(i18n.plural_form(files, PLURAL_ONE, st), "1 file")
    assert_equal(i18n.plural_form(files, PLURAL_OTHER, st), "{{count}} files")


def test_rtl_load_json_inherits_rtl_parent_without_isolation_and_isolates_ltr_fallback() raises:
    var st = TrackedState()
    var keys = _keys("docs.one", "docs.other", "farewell", "files.one", "files.other", "greeting", "local")
    var plurals = _keys("docs", "files")
    var cat = Catalog.new(
        keys.copy(),
        plurals.copy(),
        _forms(_six(U32_MAX, 0, U32_MAX, U32_MAX, U32_MAX, 1), _six(U32_MAX, 3, U32_MAX, U32_MAX, U32_MAX, 4)),
        _locs(
            _loc("en", "en", "English"),
            _loc("ar", "ar", "\u0627\u0644\u0639\u0631\u0628\u064a\u0629", True),
            _loc("ar_eg", "ar-EG", "\u0627\u0644\u0639\u0631\u0628\u064a\u0629 (\u0645\u0635\u0631)", True),
            _loc("pa", "pa", "\u0a2a\u0a70\u0a1c\u0a3e\u0a2c\u0a40"),
            _loc("pa_arab", "pa-Arab", "\u067e\u0646\u062c\u0627\u0628\u06cc", True),
            _loc("pa_arab_pk", "pa-Arab-PK", "\u067e\u0646\u062c\u0627\u0628\u06cc (\u067e\u0627\u06a9\u0633\u062a\u0627\u0646)", True),
        ),
        _msgs(
            Messages.new(
                "1 doc{{count}} docsGoodbye1 file{{count}} filesHelloLocal",
                _spans((0, 5), (5, 14), (19, 7), (26, 6), (32, 15), (47, 5), (52, 5)),
            ),
            Messages.later(),
            Messages.later(),
            Messages.later(),
            Messages.later(),
            Messages.later(),
        ),
    )
    # ar defines greeting, files.other (omits files.one), docs.one (omits docs.other), omits farewell
    cat.load_json(
        1, '{"greeting": "' + String(AR_HELLO) + '", "files.other": "' + String(AR_FILES) + '", "docs.one": "' + String(AR_ONE_DOC) + '"}', st
    )
    # ar-EG overrides local only; inherits greeting/files/docs from ar and farewell from en
    cat.load_json(2, '{"local": "' + String(AR_LOCAL) + '"}', st)
    # Mixed-direction chain: pa (LTR) defines greeting, pa-Arab (RTL) defines local only,
    # pa-Arab-PK (RTL) defines nothing.
    cat.load_json(3, '{"greeting": "pa-hello", "files.other": "pa-files"}', st)
    cat.load_json(4, '{"local": "pa-arab-local"}', st)
    cat.load_json(5, "{}", st)

    var greeting = Key.named(keys, "greeting")
    var farewell = Key.named(keys, "farewell")
    var local = Key.named(keys, "local")
    var files = PluralKey.named(plurals, "files")
    var docs = PluralKey.named(plurals, "docs")
    var i18n = I18n(cat^)

    # ar-EG (RTL -> RTL parent ar): NO spurious LRI/PDI wrapping for ar-provided keys!
    assert_true(i18n.set_locale(2, st))
    assert_equal(i18n.text(local, st), AR_LOCAL)
    assert_equal(i18n.text(greeting, st), AR_HELLO)
    # Missing from both ar-EG and ar -> falls back to LTR source en WITH LRI/PDI wrapping.
    assert_equal(i18n.text(farewell, st), _isolated("Goodbye"))
    assert_equal(i18n.plural_form(files, PLURAL_ONE, st), AR_FILES)
    assert_equal(i18n.plural_form(files, PLURAL_OTHER, st), AR_FILES)
    assert_equal(i18n.plural_form(docs, PLURAL_ONE, st), AR_ONE_DOC)
    assert_equal(i18n.plural_form(docs, PLURAL_OTHER, st), _isolated("{{count}} docs"))
    assert_equal(i18n.plural_form(docs, PLURAL_FEW, st), _isolated("{{count}} docs"))

    # Mixed-direction chain: pa-Arab-PK (RTL) -> pa-Arab (RTL) -> pa (LTR) -> en (LTR)
    assert_true(i18n.set_locale(5, st))
    assert_equal(i18n.text(local, st), "pa-arab-local")
    assert_equal(i18n.text(greeting, st), _isolated("pa-hello"))
    assert_equal(i18n.plural_form(files, PLURAL_ONE, st), _isolated("pa-files"))
    assert_equal(i18n.plural_form(files, PLURAL_OTHER, st), _isolated("pa-files"))
    assert_equal(i18n.text(farewell, st), _isolated("Goodbye"))


def test_rtl_source_locale_never_injects_ltr_isolation_into_rtl_child() raises:
    var st = TrackedState()
    var keys = _keys("greeting", "local")
    var hello_len = String(AR_HELLO).byte_length()
    var base = "\u0623\u0633\u0627\u0633\u064a"
    var cat = Catalog.new(
        keys.copy(),
        List[String](),
        List[List[Int]](),
        _locs(
            _loc("ar", "ar", "\u0627\u0644\u0639\u0631\u0628\u064a\u0629", True),
            _loc("ar_eg", "ar-EG", "\u0627\u0644\u0639\u0631\u0628\u064a\u0629 (\u0645\u0635\u0631)", True),
        ),
        _msgs(
            Messages.new(
                String(AR_HELLO) + base, _spans((0, hello_len), (hello_len, String(base).byte_length()))
            ),
            Messages.later(),
        ),
    )
    cat.load_json(1, '{"local": "' + String(AR_EG_LOCAL) + '"}', st)
    var greeting = Key.named(keys, "greeting")
    var local = Key.named(keys, "local")
    var i18n = I18n(cat^)
    assert_true(i18n.set_locale(1, st))
    assert_equal(i18n.text(local, st), AR_EG_LOCAL)
    assert_equal(i18n.text(greeting, st), AR_HELLO)


def test_rtl_load_json_is_order_independent_for_child_before_parent_and_mixed_direction_chains() raises:
    var st = TrackedState()
    var keys = _keys("docs.one", "docs.other", "farewell", "files.one", "files.other", "local", "save")
    var plurals = _keys("docs", "files")
    var cat = Catalog.new(
        keys.copy(),
        plurals.copy(),
        _forms(_six(U32_MAX, 0, U32_MAX, U32_MAX, U32_MAX, 1), _six(U32_MAX, 3, U32_MAX, U32_MAX, U32_MAX, 4)),
        _locs(
            _loc("en", "en", "English"),
            _loc("ar", "ar", "\u0627\u0644\u0639\u0631\u0628\u064a\u0629", True),
            _loc("ar_eg", "ar-EG", "\u0627\u0644\u0639\u0631\u0628\u064a\u0629 (\u0645\u0635\u0631)", True),
            _loc("pa", "pa", "\u0a2a\u0a70\u0a1c\u0a3e\u0a2c\u0a40"),
            _loc("pa_arab", "pa-Arab", "\u067e\u0646\u062c\u0627\u0628\u06cc", True),
            _loc("pa_arab_pk", "pa-Arab-PK", "\u067e\u0646\u062c\u0627\u0628\u06cc (\u067e\u0627\u06a9\u0633\u062a\u0627\u0646)", True),
            _loc("ar_blob", "ar-SA", "\u0627\u0644\u0639\u0631\u0628\u064a\u0629 (\u0627\u0644\u0633\u0639\u0648\u062f\u064a\u0629)", True),
        ),
        _msgs(
            Messages.new(
                "1 doc{{count}} docsGoodbye1 file{{count}} filesLocalSave",
                _spans((0, 5), (5, 14), (19, 7), (26, 6), (32, 15), (47, 5), (52, 4)),
            ),
            Messages.later(),
            Messages.later(),
            Messages.later(),
            Messages.later(),
            Messages.later(),
            Messages.later(),
        ),
    )
    var farewell = Key.named(keys, "farewell")
    var local = Key.named(keys, "local")
    var save = Key.named(keys, "save")
    var docs = PluralKey.named(plurals, "docs")
    var files = PluralKey.named(plurals, "files")
    var i18n = I18n(cat^)

    # Reverse order: load RTL child ar-EG BEFORE its RTL parent ar.
    i18n.catalog.load_json(2, '{"local": "' + String(AR_LOCAL) + '"}', st)
    assert_true(i18n.set_locale(2, st))
    assert_equal(i18n.text(local, st), AR_LOCAL)
    assert_equal(i18n.text(save, st), _isolated("Save"))
    assert_equal(i18n.text(farewell, st), _isolated("Goodbye"))
    assert_equal(i18n.plural_form(files, PLURAL_ONE, st), _isolated("1 file"))
    assert_equal(i18n.plural_form(files, PLURAL_OTHER, st), _isolated("{{count}} files"))
    assert_equal(i18n.plural_form(docs, PLURAL_ONE, st), _isolated("1 doc"))
    assert_equal(i18n.plural_form(docs, PLURAL_OTHER, st), _isolated("{{count}} docs"))
    assert_equal(i18n.text_in(0, save), "Save")

    # Once RTL parent ar loads, ar-EG must inherit ar immediately with no stale LRI/PDI shadow.
    var ar_save = "\u062d\u0641\u0638"
    i18n.catalog.load_json(
        1, '{"save": "' + ar_save + '", "files.other": "' + String(AR_FILES) + '", "docs.one": "' + String(AR_ONE_DOC) + '"}', st
    )
    assert_equal(i18n.text(local, st), AR_LOCAL)
    assert_equal(i18n.text(save, st), ar_save)
    assert_equal(i18n.text(farewell, st), _isolated("Goodbye"))
    assert_equal(i18n.plural_form(files, PLURAL_ONE, st), AR_FILES)
    assert_equal(i18n.plural_form(files, PLURAL_OTHER, st), AR_FILES)
    assert_equal(i18n.plural_form(docs, PLURAL_ONE, st), AR_ONE_DOC)
    assert_equal(i18n.plural_form(docs, PLURAL_OTHER, st), _isolated("{{count}} docs"))
    assert_equal(i18n.plural_form(docs, PLURAL_FEW, st), _isolated("{{count}} docs"))

    # Bottom-up mixed-direction chain: pa-Arab-PK (RTL) -> pa-Arab (RTL) -> pa (LTR) -> en (LTR).
    i18n.catalog.load_json(5, "{}", st)
    assert_true(i18n.set_locale(5, st))
    assert_equal(i18n.text(local, st), _isolated("Local"))
    assert_equal(i18n.text(save, st), _isolated("Save"))

    i18n.catalog.load_json(4, '{"local": "pa-arab-local"}', st)
    assert_equal(i18n.text(local, st), "pa-arab-local")
    assert_equal(i18n.text(save, st), _isolated("Save"))

    i18n.catalog.load_json(3, '{"save": "pa-save", "files.other": "pa-files"}', st)
    assert_equal(i18n.text(local, st), "pa-arab-local")
    assert_equal(i18n.text(save, st), _isolated("pa-save"))
    assert_equal(i18n.plural_form(files, PLURAL_ONE, st), _isolated("pa-files"))
    assert_equal(i18n.plural_form(files, PLURAL_OTHER, st), _isolated("pa-files"))
    assert_equal(i18n.text(farewell, st), _isolated("Goodbye"))
    assert_equal(i18n.text_in(3, save), "pa-save")

    # Build-time RTL blob with pre-baked LRI/PDI is never double-wrapped.
    var blob_text = _isolated("Save")
    var blob_spans = _spans(
        _missing(), _missing(), _missing(), _missing(), _missing(), _missing(), (0, blob_text.byte_length())
    )
    i18n.catalog.load_blob(6, blob_text, blob_spans, st)
    assert_equal(i18n.text_in(6, save), _isolated("Save"))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
