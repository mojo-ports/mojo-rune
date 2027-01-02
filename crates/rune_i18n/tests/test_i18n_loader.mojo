# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/i18n_loader_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Upstream locale loader tests (all 4), ported as-is except where the thread rule applies.

Port notes: the `static` catalog and translator are one local `I18n` (its catalog is `i18n.catalog`); the
loader takes the translator and the reactive `TrackedState` per call. The custom fetcher is a closure
capturing the shared queue (`ArcPointer[List[LocaleFetchRequest]]`, the `Arc<Mutex<Vec<_>>>` of upstream;
single-threaded) and pushing each request. `tracked_reads(closure)` is `st.begin()` and
`st.end_frame_into(reads)`. `LazyState::Ready(n)` is `slot.state_now().as_ready()`, and
`LazyError::Load(s)` is `slot.error().value().as_load()`. `Duration::from_secs(10)` is `10_000_000_000` ns.
"""

from std.memory import ArcPointer
from std.testing import assert_equal, assert_false, assert_true, TestSuite
from rune_core.lazy.mod import Waker
from rune_core.lazy.types import LazyOptions
from rune_core.tracked.mod import Reads, TrackedState
from rune_i18n.catalog.mod import Catalog, Key, LocaleInfo
from rune_i18n.catalog.spans import Messages
from rune_i18n.i18n import I18n
from rune_i18n.loader import LocaleFetchRequest, LocaleFetcher, LocaleLoader
from rune_port_rt.dyn_fn import DynFn1, RcDynFn1

comptime U32_MAX = 4294967295
comptime LRI = "\u2066"
comptime PDI = "\u2069"
comptime AR_HELLO = "\u0645\u0631\u062d\u0628\u0627"
comptime AR_EG_LOCAL = "\u0645\u0635\u0631\u064a"


def _span(start: Int, length: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for shift in range(0, 32, 8):
        out.append(UInt8((start >> shift) & 0xFF))
    for shift in range(0, 32, 8):
        out.append(UInt8((length >> shift) & 0xFF))
    return out^


def _keys(*names: String) -> List[String]:
    var out = List[String]()
    for n in names:
        out.append(n)
    return out^


def _ar_locales() -> List[LocaleInfo]:
    var l = List[LocaleInfo]()
    l.append(LocaleInfo.new("en", "en", "English", False))
    l.append(LocaleInfo.new("ar", "ar", "\u0627\u0644\u0639\u0631\u0628\u064a\u0629", True))
    l.append(LocaleInfo.new("ar_eg", "ar-EG", "\u0627\u0644\u0639\u0631\u0628\u064a\u0629 (\u0645\u0635\u0631)", True))
    return l^


def _isolated(t: String) -> String:
    return String(LRI) + t + String(PDI)


def _fails_blob(mut cat: Catalog, locale: Int, text: String, spans: List[UInt8], mut st: TrackedState) -> Bool:
    try:
        cat.load_blob_owned(locale, text.copy(), spans.copy(), st)
        return False
    except:
        return True


def test_catalog_load_auto_invalidates_readers_and_skips_duplicate_bumps() raises:
    var st = TrackedState()
    var keys = _keys("greeting", "local")
    var messages = List[Messages]()
    var en_spans = _span(0, 5)
    en_spans.extend(_span(5, 5))
    messages.append(Messages.new("HelloLocal", en_spans^))
    messages.append(Messages.later())
    messages.append(Messages.later())
    var i18n = I18n(Catalog.new(keys.copy(), List[String](), List[List[Int]](), _ar_locales(), messages^))

    var greeting = Key.named(keys, "greeting")
    var local = Key.named(keys, "local")

    assert_true(i18n.set_locale(2, st))
    var missing = i18n.catalog.missing_chain(2)
    assert_equal(len(missing), 2)
    assert_equal(missing[0], 2)
    assert_equal(missing[1], 1)

    # Reading inside a tracked scope subscribes to BOTH I18n and Catalog without manual invalidate().
    st.begin()
    var before = i18n.text(local, st)
    var reads_child = Reads()
    st.end_frame_into(reads_child)
    assert_equal(before, _isolated("Local"))
    assert_false(reads_child.changed(st))

    var rev0 = i18n.locale_revision()
    i18n.catalog.load_json(2, '{"local": "' + String(AR_EG_LOCAL) + '"}', st)
    assert_equal(i18n.locale_revision(), rev0 + 1)
    assert_true(reads_child.changed(st))
    assert_equal(i18n.text(local, st), AR_EG_LOCAL)
    assert_equal(i18n.text(greeting, st), _isolated("Hello"))

    # Loading a parent locale (`ar`) after its child (`ar-EG`) also auto-invalidates child readers.
    st.begin()
    var before_parent = i18n.text(greeting, st)
    var reads_parent = Reads()
    st.end_frame_into(reads_parent)
    assert_equal(before_parent, _isolated("Hello"))
    assert_false(reads_parent.changed(st))

    var rev1 = i18n.locale_revision()
    var ar_spans = _span(0, String(AR_HELLO).byte_length())
    ar_spans.extend(_span(U32_MAX, 0))
    i18n.catalog.load_blob_owned(1, String(AR_HELLO), ar_spans^, st)
    assert_equal(i18n.locale_revision(), rev1 + 1)
    assert_true(reads_parent.changed(st))
    assert_equal(i18n.text(greeting, st), AR_HELLO)
    assert_equal(len(i18n.catalog.missing_chain(2)), 0)

    # Duplicate load of an already-present locale is a no-op with zero revision bump.
    st.begin()
    _ = i18n.text(greeting, st)
    var reads_after = Reads()
    st.end_frame_into(reads_after)
    var rev2 = i18n.locale_revision()
    i18n.catalog.load_json(1, '{"greeting": "ignored"}', st)
    assert_equal(i18n.locale_revision(), rev2)
    assert_false(reads_after.changed(st))

    # Untracked accessors must never record reactive dependencies.
    st.begin()
    _ = i18n.text_in(2, greeting)
    _ = i18n.locale_untracked()
    _ = i18n.locale_revision()
    _ = i18n.locale_token(st)
    _ = i18n.catalog.revision()
    _ = i18n.catalog.token(st)
    var untracked_reads = Reads()
    st.end_frame_into(untracked_reads)
    _ = i18n.set_locale(0, st)
    assert_false(untracked_reads.changed(st))


def test_load_blob_owned_validates_span_length_bounds_and_utf8_boundaries() raises:
    var st = TrackedState()
    var locales = List[LocaleInfo]()
    locales.append(LocaleInfo.new("en", "en", "English", False))
    locales.append(LocaleInfo.new("ja", "ja", "\u65e5\u672c\u8a9e", False))
    var messages = List[Messages]()
    messages.append(Messages.new("Word", _span(0, 4)))
    messages.append(Messages.later())
    var cat = Catalog.new(_keys("word"), List[String](), List[List[Int]](), locales^, messages^)
    var text = String("\u65e5\u672c\u8a9e")

    var rev = cat.revision()
    # Wrong span byte length
    assert_true(_fails_blob(cat, 1, text, List[UInt8](length=4, fill=0), st))
    # Out-of-bounds span
    assert_true(_fails_blob(cat, 1, text, _span(0, 99), st))
    # Mid-UTF-8 char boundary (each CJK char is 3 bytes)
    assert_true(_fails_blob(cat, 1, text, _span(1, 3), st))
    assert_true(_fails_blob(cat, 1, text, _span(0, 2), st))
    assert_false(cat.present(1))
    assert_equal(cat.revision(), rev)

    # Valid UTF-8 boundary span succeeds and bumps revision once.
    cat.load_blob_owned(1, text, _span(0, text.byte_length()), st)
    assert_true(cat.present(1))
    assert_equal(cat.revision(), rev + 1)


def _queue_fetcher(pending: ArcPointer[List[LocaleFetchRequest]]) -> LocaleFetcher:
    def push(req: LocaleFetchRequest) {var pending} -> Int:
        pending[].append(req.copy())
        return 0

    return LocaleFetcher(DynFn1[LocaleFetchRequest, Int](push))


def _four_locales() -> List[LocaleInfo]:
    var l = List[LocaleInfo]()
    l.append(LocaleInfo.new("en", "en", "English", False))
    l.append(LocaleInfo.new("ar", "ar", "\u0627\u0644\u0639\u0631\u0628\u064a\u0629", True))
    l.append(LocaleInfo.new("ar_eg", "ar-EG", "\u0627\u0644\u0639\u0631\u0628\u064a\u0629 (\u0645\u0635\u0631)", True))
    l.append(LocaleInfo.new("fr", "fr", "Fran\u00e7ais", False))
    return l^


def _take_first(pending: ArcPointer[List[LocaleFetchRequest]]) -> LocaleFetchRequest:
    return pending[].pop(0)


def test_locale_loader_fetches_fallback_chain_and_fences_superseded_attempts() raises:
    var st = TrackedState()
    var keys = _keys("greeting", "local")
    var en_spans = _span(0, 5)
    en_spans.extend(_span(5, 5))
    var messages = List[Messages]()
    messages.append(Messages.new("HelloLocal", en_spans^))
    messages.append(Messages.later_web("i18n/ar.1111222233334444.txt", "i18n/ar.aaaa222233334444.spans"))
    messages.append(Messages.later_web("i18n/ar_eg.5555666677778888.txt", "i18n/ar_eg.bbbb666677778888.spans"))
    messages.append(Messages.later_web("i18n/fr.9999aaaabbbbcccc.txt", "i18n/fr.ccccaaaabbbbcccc.spans"))
    var i18n = I18n(Catalog.new(keys.copy(), List[String](), List[List[Int]](), _four_locales(), messages^))

    var greeting = Key.named(keys, "greeting")
    var local = Key.named(keys, "local")
    var pending = ArcPointer[List[LocaleFetchRequest]](List[LocaleFetchRequest]())
    var waker = Waker()

    var loader = (
        LocaleLoader.new()
        .with_base_url("/static/")
        .with_options(LazyOptions().with_deadline(Optional[UInt64](10000000000)))
        .with_waker(waker)
        .with_fetcher(_queue_fetcher(pending))
    )

    # Request ar-EG: must request BOTH ar-EG and its missing parent ar, keeping active locale `en`.
    var step1 = loader.switch_to(i18n, 2, 0.0, st)
    assert_true(step1.changed)
    assert_true(loader.slot.is_loading())
    assert_equal(i18n.locale_untracked(), 0)

    var call1 = _take_first(pending)
    assert_equal(call1.target, 2)
    assert_equal(len(call1.requests), 2)
    assert_equal(call1.requests[0].locale, 2)
    assert_equal(call1.requests[0].text_url, "/static/i18n/ar_eg.5555666677778888.txt")
    assert_equal(call1.requests[1].locale, 1)
    assert_equal(call1.requests[1].spans_url, "/static/i18n/ar.aaaa222233334444.spans")

    # User switches to `fr` before `ar-EG` finishes -> supersedes attempt 1!
    _ = loader.switch_to(i18n, 3, 1.0, st)
    assert_true(loader.slot.is_loading())
    assert_false(call1.completer.is_current())

    # Late completion of attempt 1 must be dropped without waking or flipping to `ar-EG`.
    var wakes_before_stale = waker.fires()
    assert_false(call1.completer.resolve(2))
    assert_equal(waker.fires(), wakes_before_stale)
    _ = loader.poll(i18n, 1.5, st)
    assert_equal(i18n.locale_untracked(), 0)
    assert_true(loader.slot.is_loading())

    # Now complete attempt 2 (`fr`).
    var call2 = _take_first(pending)
    assert_equal(call2.target, 3)
    assert_equal(len(call2.requests), 1)
    i18n.catalog.load_json(3, '{"greeting": "Bonjour"}', st)
    assert_true(call2.completer.resolve(3))
    assert_true(waker.fires() > wakes_before_stale)

    var step2 = loader.poll(i18n, 2.0, st)
    assert_true(step2.changed)
    assert_equal(loader.slot.state_now().as_ready().value(), 3)
    assert_equal(i18n.locale_untracked(), 3)
    assert_equal(i18n.text(greeting, st), "Bonjour")

    # Failed fetch on `ar-EG` leaves locale on `fr`, then explicit `retry` succeeds and flips.
    _ = loader.switch_to(i18n, 2, 3.0, st)
    var call3 = _take_first(pending)
    assert_true(call3.completer.reject("network down"))
    var fail_step = loader.poll(i18n, 3.5, st)
    assert_true(fail_step.changed)
    assert_equal(loader.slot.error().value().as_load().value(), "network down")
    assert_equal(i18n.locale_untracked(), 3)

    var retry_step = loader.retry(i18n, 4.0, st)
    assert_true(retry_step.changed)
    var call4 = _take_first(pending)
    assert_equal(call4.target, 2)
    assert_equal(len(call4.requests), 2)
    i18n.catalog.load_json(1, '{"greeting": "' + String(AR_HELLO) + '"}', st)
    i18n.catalog.load_json(2, '{"local": "' + String(AR_EG_LOCAL) + '"}', st)
    assert_true(call4.completer.resolve(2))
    var ready_step = loader.poll(i18n, 4.5, st)
    assert_true(ready_step.changed)
    assert_equal(i18n.locale_untracked(), 2)
    assert_equal(i18n.text(greeting, st), AR_HELLO)
    assert_equal(i18n.text(local, st), AR_EG_LOCAL)

    # Switching back to already-present `en` flips immediately without invoking fetcher.
    var fast_step = loader.switch_to(i18n, 0, 5.0, st)
    assert_true(fast_step.changed)
    assert_equal(len(pending[]), 0)
    assert_equal(loader.slot.state_now().as_ready().value(), 0)
    assert_equal(i18n.locale_untracked(), 0)


def test_locale_loader_rejects_wrong_locale_or_incomplete_fallback_chain() raises:
    var st = TrackedState()
    var keys = _keys("greeting", "local")
    var en_spans = _span(0, 5)
    en_spans.extend(_span(5, 5))
    var messages = List[Messages]()
    messages.append(Messages.new("HelloLocal", en_spans^))
    messages.append(Messages.later())
    messages.append(Messages.later())
    messages.append(Messages.later())
    var i18n = I18n(Catalog.new(keys.copy(), List[String](), List[List[Int]](), _four_locales(), messages^))

    var pending = ArcPointer[List[LocaleFetchRequest]](List[LocaleFetchRequest]())
    var loader = LocaleLoader.new().with_fetcher(_queue_fetcher(pending))

    # 1. Custom fetcher resolves with the WRONG locale index (`3` instead of requested `2`).
    _ = loader.switch_to(i18n, 2, 0.0, st)
    var wrong = _take_first(pending)
    i18n.catalog.load_json(3, '{"greeting": "Bonjour"}', st)
    assert_true(wrong.completer.resolve(3))
    var step_wrong = loader.poll(i18n, 1.0, st)
    assert_true(step_wrong.changed)
    assert_true(loader.slot.is_failed())
    assert_equal(i18n.locale_untracked(), 0)
    assert_equal(loader.target().value(), 2)

    # 2. Retry loads child `ar-EG` (2) but omits parent `ar` (1), then resolves `2`.
    _ = loader.retry(i18n, 2.0, st)
    var partial = _take_first(pending)
    i18n.catalog.load_json(2, '{"local": "' + String(AR_EG_LOCAL) + '"}', st)
    assert_true(partial.completer.resolve(2))
    var step_partial = loader.poll(i18n, 3.0, st)
    assert_true(step_partial.changed)
    assert_true(loader.slot.is_failed())
    assert_equal(i18n.locale_untracked(), 0)

    # 3. Second retry loads the remaining missing parent `ar` (1) and now succeeds cleanly.
    _ = loader.retry(i18n, 4.0, st)
    var complete = _take_first(pending)
    assert_equal(complete.target, 2)
    assert_equal(len(complete.requests), 1)
    assert_equal(complete.requests[0].locale, 1)
    i18n.catalog.load_json(1, '{"greeting": "' + String(AR_HELLO) + '"}', st)
    assert_true(complete.completer.resolve(2))
    var step_ok = loader.poll(i18n, 5.0, st)
    assert_true(step_ok.changed)
    assert_equal(loader.slot.state_now().as_ready().value(), 2)
    assert_equal(i18n.locale_untracked(), 2)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
