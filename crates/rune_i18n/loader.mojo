# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/loader.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Asynchronous locale switching over `rune_core.lazy.LazySlot` with fenced attempts.

`LocaleLoader` ensures every missing locale in the target's BCP 47 fallback chain is fetched and
validated into the `Catalog` before flipping `I18n.set_locale`, so the UI never flashes a
half-switched language.

Port notes: the loader does not hold `&'static I18n`. Every method that reaches the translator takes
`mut i18n: I18n` and the explicit `mut st: TrackedState` (the translator's reactive state). Deref to
`LazySlot` is the field `loader.slot` (`loader.slot.is_loading()`, `.state_now()`, `.error()`, ...).
The custom `LocaleFetcher` is `RcDynFn1[LocaleFetchRequest, Int]`: it receives the target locale, the
requests and the completer in one `LocaleFetchRequest` (the `&'static Catalog` of upstream is not passed:
the fetcher's owner loads into `i18n.catalog`) and returns `0`. The browser `fetch` transport
(`web_fetch`, `wasm32-unknown-unknown`) and the cancel-group counter are not ported: without a fetcher a
load is rejected with `no fetcher configured for missing locale N`. `Drop` has no counterpart.
"""

from rune_core.lazy.mod import LazyCompleter, LazySlot, Waker
from rune_core.lazy.types import Attempt, LazyEffect, LazyOptions, LazyStep
from rune_core.machine import Effects
from rune_core.tracked.mod import TrackedState
from rune_i18n.catalog.mod import Catalog
from rune_i18n.i18n import I18n
from rune_port_rt.dyn_fn import DynFn1, RcDynFn1


@fieldwise_init
struct LocaleFetchTarget(Copyable):
    """One missing locale blob pair (`<id>.<hash>.txt` and `<id>.<hash>.spans`) to fetch."""

    var locale: Int
    var id: String
    var text_url: String
    var spans_url: String


struct LocaleFetchRequest(Copyable):
    """What a `LocaleFetcher` is called with for one transition."""

    var target: Int
    var requests: List[LocaleFetchTarget]
    var completer: LazyCompleter[Int, String]

    def __init__(out self, target: Int, var requests: List[LocaleFetchTarget], completer: LazyCompleter[Int, String]):
        self.target = target
        self.requests = requests^
        self.completer = completer.copy()


comptime LocaleFetcher = RcDynFn1[LocaleFetchRequest, Int]


struct LocaleLoader(Movable):
    """On-demand locale loader wrapping `LazySlot[Int, String]`."""

    var slot: LazySlot[Int, String]
    var base_url: String
    var pending_target_value: Optional[Int]
    var fetcher: Optional[LocaleFetcher]

    def __init__(out self):
        self.slot = LazySlot[Int, String](LazyOptions())
        self.base_url = String()
        self.pending_target_value = None
        self.fetcher = None

    @staticmethod
    def new() -> LocaleLoader:
        return LocaleLoader()

    def with_options(var self, options: LazyOptions) -> LocaleLoader:
        self.slot.set_options(options)
        return self^

    def with_waker(var self, waker: Waker) -> LocaleLoader:
        self.slot.set_waker(waker)
        return self^

    def with_base_url(var self, base_url: String) -> LocaleLoader:
        self.base_url = base_url
        return self^

    def with_fetcher(var self, var fetcher: LocaleFetcher) -> LocaleLoader:
        self.fetcher = Optional[LocaleFetcher](fetcher^)
        return self^

    def set_waker(mut self, waker: Waker):
        self.slot.set_waker(waker)

    def clear_waker(mut self):
        self.slot.clear_waker()

    def target(self) -> Optional[Int]:
        """The locale index currently being loaded or awaiting `retry`, if any."""
        return self.pending_target_value

    def switch_to(mut self, mut i18n: I18n, locale: Int, now: Float64, mut st: TrackedState) -> LazyStep:
        """Begins switching `i18n` to `locale` at logical clock time `now`."""
        if locale < 0 or locale >= len(i18n.locales()):
            return self.fail_immediately("no locale " + String(locale), now, False)

        var missing = i18n.catalog.missing_chain(locale)
        if len(missing) == 0:
            return self.resolve_present(i18n, locale, now, st)

        self.pending_target_value = Optional[Int](locale)
        var step = self.slot.reload(now)
        var attempt = step.started_attempt()
        if attempt:
            self.launch(i18n, attempt.value(), locale, missing)
        return step^

    def poll(mut self, mut i18n: I18n, now: Float64, mut st: TrackedState) -> LazyStep:
        """Drains completed fetches and advances deadline/backoff timers at `now`. Flips the locale only
        when the active attempt resolved to the expected locale and its whole fallback chain is present."""
        var step = self.slot.poll(now)
        var resolved = self.slot.value()
        if step.changed and resolved:
            if not self.pending_target_value:
                return step^
            var expected = self.pending_target_value.value()
            if resolved.value() != expected:
                return self.fail_immediately(
                    "locale fetcher resolved locale " + String(resolved.value()) + ", expected " + String(expected),
                    now,
                    True,
                )
            var still_missing = i18n.catalog.missing_chain(expected)
            if len(still_missing) > 0:
                var listing = String("[")
                for i in range(len(still_missing)):
                    if i > 0:
                        listing += ", "
                    listing += String(still_missing[i])
                listing += "]"
                return self.fail_immediately(
                    "locale " + String(expected) + " finished loading with missing fallback locales " + listing,
                    now,
                    True,
                )
            _ = i18n.set_locale(expected, st)
            self.pending_target_value = None
            return step^
        var attempt = step.started_attempt()
        if attempt and self.pending_target_value:
            var target = self.pending_target_value.value()
            var missing = i18n.catalog.missing_chain(target)
            if len(missing) == 0:
                _ = i18n.set_locale(target, st)
                self.pending_target_value = None
                return self.slot.resolve(attempt.value(), target)
            self.launch(i18n, attempt.value(), target, missing)
            return step^
        return step^

    def retry(mut self, mut i18n: I18n, now: Float64, mut st: TrackedState) -> LazyStep:
        """Retries the last requested locale after a failure (or supersedes an in-flight load for it)."""
        if not self.pending_target_value:
            return LazyStep()
        var target = self.pending_target_value.value()
        var missing = i18n.catalog.missing_chain(target)
        if len(missing) == 0:
            return self.resolve_present(i18n, target, now, st)
        var step = self.slot.retry(now)
        var attempt = step.started_attempt()
        if attempt:
            self.launch(i18n, attempt.value(), target, missing)
        return step^

    def reset(mut self) -> LazyStep:
        """Back to `Idle`, superseding any in-flight attempt without changing the active locale."""
        self.pending_target_value = None
        return self.slot.reset()

    def resolve_present(mut self, mut i18n: I18n, locale: Int, now: Float64, mut st: TrackedState) -> LazyStep:
        var value = self.slot.value()
        if value and value.value() == locale and i18n.locale_untracked() == locale:
            self.pending_target_value = None
            return LazyStep()
        var had_timer = Bool(self.slot.next_wake_at())
        var start = self.slot.reload(now)
        var attempt = start.started_attempt()
        if attempt:
            _ = i18n.set_locale(locale, st)
            self.pending_target_value = None
            var step = self.slot.resolve(attempt.value(), locale)
            if not had_timer:
                step.effects = Effects[LazyEffect].none()
            return step^
        return start^

    def fail_immediately(mut self, err: String, now: Float64, keep_target: Bool) -> LazyStep:
        if not keep_target:
            self.pending_target_value = None
        var had_timer = Bool(self.slot.next_wake_at())
        var start = self.slot.reload(now)
        var attempt = start.started_attempt()
        if attempt:
            var prev = self.slot.options()
            self.slot.set_options(prev.copy().with_max_retries(0))
            var step = self.slot.fail(attempt.value(), err, now)
            self.slot.set_options(prev)
            if not had_timer:
                step.effects = Effects[LazyEffect].none()
            return step^
        return start^

    def launch(mut self, i18n: I18n, attempt: Attempt, target: Int, missing: List[Int]):
        var completer = self.slot.completer(attempt)
        var requests = self.build_requests(i18n.catalog, missing)
        if self.fetcher:
            _ = self.fetcher.value()(LocaleFetchRequest(target, requests^, completer))
            return
        _ = completer.reject("no fetcher configured for missing locale " + String(target))

    def build_requests(self, catalog: Catalog, missing: List[Int]) -> List[LocaleFetchTarget]:
        var locales = catalog.locales()
        var out = List[LocaleFetchTarget]()
        for idx in missing:
            if idx < 0 or idx >= len(locales):
                continue
            var info = locales[idx]
            var txt_rel: String
            var spans_rel: String
            var assets = catalog.web_assets(idx)
            if assets:
                txt_rel = assets.value().text_path
                spans_rel = assets.value().spans_path
            else:
                txt_rel = "i18n/" + info.id() + ".txt"
                spans_rel = "i18n/" + info.id() + ".spans"
            out.append(
                LocaleFetchTarget(
                    idx, info.id(), join_url(self.base_url, txt_rel), join_url(self.base_url, spans_rel)
                )
            )
        return out^


def _trim_end_slashes(s: String) -> String:
    var bs = List[UInt8](s.as_bytes())
    var n = len(bs)
    while n > 0 and bs[n - 1] == 47:
        n -= 1
    return String(unsafe_from_utf8=List[UInt8](bs[0:n]))


def _trim_start_slashes(s: String) -> String:
    var bs = List[UInt8](s.as_bytes())
    var i = 0
    while i < len(bs) and bs[i] == 47:
        i += 1
    return String(unsafe_from_utf8=List[UInt8](bs[i : len(bs)]))


def join_url(base: String, rel: String) -> String:
    if base.byte_length() == 0:
        return rel
    return _trim_end_slashes(base) + "/" + _trim_start_slashes(rel)
