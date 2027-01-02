# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/i18n.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The app-wide translator over a generated `Catalog`.

Port notes: upstream keeps the locale in an atomic and reactive reads in thread-locals; here the locale
and revision are plain fields, and every method that records a reactive read (`locale`, `text`,
`format`, `plural*`, ...) takes the explicit state `mut st: TrackedState`. `&'static Catalog` becomes an
owned `Catalog` field (`i18n.catalog`, mutated through `i18n.catalog.load_json(...)`). `impl Display`
arguments are pre-rendered `(name, text)` string pairs. Plural categories are the `PLURAL_*` integers.
`locale_revision` wraps on `UInt64` overflow. `DateLocaleSource` is the method `date_locale_data`.
"""

from rune_core.hour_cycle import HourCycle
from rune_core.locale import DateFieldFormat, DateLocaleData, DecimalSymbols, NameWidth, Weekday
from rune_core.tracked.mod import Tracked, TrackedState, TrackedToken
from rune_i18n.catalog.mod import Catalog, Key, LocaleInfo, PluralKey
from rune_i18n.decimal import Decimal
from rune_i18n.format.datetime import DateSkeleton, RelativeNumeric, TimeZone
from rune_i18n.format.locale_formats import LocaleFormats
from rune_i18n.format.mod import PLURAL_OTHER
from rune_i18n.icu.mod import Arg, render
from rune_i18n.locale import negotiate
from rune_i18n.template import render_with_fallback


def root_locale() -> LocaleInfo:
    return LocaleInfo("und", "und", "und", False)


struct I18n(Movable):
    var catalog: Catalog
    var current: Int
    var revision: Int
    var tracked: Optional[Tracked[Int]]
    var formats_all: List[LocaleFormats]
    var root_formats: LocaleFormats

    def __init__(out self, var catalog: Catalog):
        self.formats_all = List[LocaleFormats]()
        for l in catalog.locale_list:
            self.formats_all.append(LocaleFormats(l.tag()))
        self.root_formats = LocaleFormats("und")
        self.catalog = catalog^
        self.current = 0
        self.revision = 0
        self.tracked = None

    @staticmethod
    def new(var catalog: Catalog) -> I18n:
        return I18n(catalog^)

    def locales(self) -> List[LocaleInfo]:
        return self.catalog.locales()

    def locale(mut self, mut st: TrackedState) -> Int:
        """The current locale's index, recording a reactive read inside a tracked scope."""
        self.record_read(st)
        return self.current

    def locale_untracked(self) -> Int:
        return self.current

    def locale_revision(self) -> Int:
        """Bumped when `set_locale` changes the locale or `invalidate` is called (plus the catalog's)."""
        return self.revision + self.catalog.revision()

    def release(mut self, mut st: TrackedState):
        """Drops this translator's reactive cell (upstream `Drop`), invalidating scopes that read it."""
        if self.tracked:
            var cell = self.tracked.take()
            cell^.release(st)

    def locale_token(mut self, mut st: TrackedState) -> TrackedToken:
        if not self.tracked:
            self.tracked = Optional[Tracked[Int]](Tracked[Int](0, st))
        return self.tracked.value().token()

    def invalidate(mut self, mut st: TrackedState):
        self.revision += 1
        if self.tracked:
            self.tracked.value().touch(st)

    def info(mut self, mut st: TrackedState) -> LocaleInfo:
        var locs = self.locales()
        var i = self.locale(st)
        if i >= 0 and i < len(locs):
            return locs[i]
        if len(locs) > 0:
            return locs[0]
        return root_locale()

    def find_locale(self, id: String) -> Optional[Int]:
        var locs = self.locales()
        for i in range(len(locs)):
            if locs[i].id() == id:
                return Optional[Int](i)
        return None

    def set_locale(mut self, locale: Int, mut st: TrackedState) -> Bool:
        """Makes `locale` current. Returns whether it changed; an index past the locales is ignored."""
        if locale < 0 or locale >= len(self.catalog.locale_list):
            return False
        if self.current == locale:
            return False
        self.current = locale
        self.invalidate(st)
        return True

    def negotiate(self, preferred: List[String]) -> Int:
        var tags = List[String]()
        for l in self.locales():
            tags.append(l.tag())
        var r = negotiate(preferred, tags)
        if r:
            return r.value()
        return 0

    def text(mut self, key: Key, mut st: TrackedState) -> String:
        return self.text_in(self.locale(st), key)

    def text_in(self, locale: Int, key: Key) -> String:
        var m = self._get(locale, key.index())
        if m:
            return m.value()
        var keys = self.catalog.keys()
        if key.index() >= 0 and key.index() < len(keys):
            return keys[key.index()]
        return String()

    def format(mut self, key: Key, args: List[Tuple[String, String]], mut st: TrackedState) -> String:
        var t = self.text(key, st)
        return render_with_fallback(t, args, List[Tuple[String, String]]())

    def plural(mut self, key: PluralKey, count: UInt64, mut st: TrackedState) -> String:
        var locale = self.locale(st)
        var category = self._formats_for(locale).plural(count)
        return self.plural_form_in(locale, key, category)

    def plural_i64(mut self, key: PluralKey, count: Int, mut st: TrackedState) -> String:
        var locale = self.locale(st)
        var category = self._formats_for(locale).plural_i64(count)
        return self.plural_form_in(locale, key, category)

    def plural_decimal(mut self, key: PluralKey, count: Decimal, mut st: TrackedState) -> String:
        var locale = self.locale(st)
        var category = self._formats_for(locale).plural_decimal(count)
        return self.plural_form_in(locale, key, category)

    def plural_form(mut self, key: PluralKey, category: Int, mut st: TrackedState) -> String:
        return self.plural_form_in(self.locale(st), key, category)

    def plural_format(
        mut self, key: PluralKey, count: UInt64, args: List[Tuple[String, String]], mut st: TrackedState
    ) -> String:
        return _render_plural(self.plural(key, count, st), String(count), args)

    def plural_format_i64(
        mut self, key: PluralKey, count: Int, args: List[Tuple[String, String]], mut st: TrackedState
    ) -> String:
        return _render_plural(self.plural_i64(key, count, st), String(count), args)

    def plural_format_decimal(
        mut self, key: PluralKey, count: Decimal, args: List[Tuple[String, String]], mut st: TrackedState
    ) -> String:
        return _render_plural(self.plural_decimal(key, count, st), count.text, args)

    def plural_category(mut self, count: UInt64, mut st: TrackedState) -> Int:
        return self._formats(st).plural(count)

    def plural_category_i64(mut self, count: Int, mut st: TrackedState) -> Int:
        return self._formats(st).plural_i64(count)

    def plural_category_decimal(mut self, count: Decimal, mut st: TrackedState) -> Int:
        return self._formats(st).plural_decimal(count)

    def integer(mut self, n: Int, mut st: TrackedState) -> String:
        return self._formats(st).integer(n)

    def decimal(mut self, n: Float64, max_fraction: Int, mut st: TrackedState) raises -> String:
        return self._formats(st).decimal(n, max_fraction)

    def format_decimal(mut self, value: Decimal, mut st: TrackedState) -> String:
        return self._formats(st).format_decimal(value)

    def list(mut self, items: List[String], mut st: TrackedState) -> String:
        return self._formats(st).list(items)

    def list_or(mut self, items: List[String], mut st: TrackedState) -> String:
        return self._formats(st).list_or(items)

    def decimal_symbols(mut self, mut st: TrackedState) -> DecimalSymbols:
        return self._formats(st).decimal_symbols()

    def date_field_format(mut self, mut st: TrackedState) -> DateFieldFormat:
        return self._formats(st).date_field_format()

    def hour_cycle(mut self, mut st: TrackedState) -> HourCycle:
        return self._formats(st).hour_cycle()

    def format_args(mut self, key: Key, args: List[Arg], mut st: TrackedState) -> String:
        var locale = self.locale(st)
        var template = self.text_in(locale, key)
        return render(template, self._formats_for(locale), args)

    def ordinal(mut self, count: UInt64, mut st: TrackedState) -> Int:
        return self._formats(st).ordinal(count)

    def ordinal_i64(mut self, count: Int, mut st: TrackedState) -> Int:
        return self._formats(st).ordinal_i64(count)

    def date(mut self, epoch_ms: Int, skeleton: DateSkeleton, tz: TimeZone, mut st: TrackedState) -> String:
        return self._formats(st).date_time(epoch_ms, skeleton, tz)

    def time(mut self, epoch_ms: Int, skeleton: DateSkeleton, tz: TimeZone, mut st: TrackedState) -> String:
        return self._formats(st).date_time(epoch_ms, skeleton, tz)

    def date_time(mut self, epoch_ms: Int, skeleton: DateSkeleton, tz: TimeZone, mut st: TrackedState) -> String:
        return self._formats(st).date_time(epoch_ms, skeleton, tz)

    def relative(mut self, value: Int, unit: Int, numeric: RelativeNumeric, mut st: TrackedState) -> String:
        return self._formats(st).relative(value, unit, numeric)

    def month_names(mut self, width: NameWidth, mut st: TrackedState) -> List[String]:
        return self._formats(st).month_names(width)

    def weekday_names(mut self, width: NameWidth, mut st: TrackedState) -> List[String]:
        return self._formats(st).weekday_names(width)

    def day_periods(mut self, mut st: TrackedState) -> Tuple[String, String]:
        return self._formats(st).day_periods()

    def first_day_of_week(mut self, mut st: TrackedState) -> Weekday:
        return self._formats(st).first_day_of_week()

    def date_locale_data(mut self, mut st: TrackedState) -> DateLocaleData:
        return self._formats(st).date_locale_data()

    def record_read(mut self, mut st: TrackedState):
        if st.is_recording():
            self.locale_token(st).record(st)
            self.catalog.token(st).record(st)

    def plural_form_in(self, locale: Int, key: PluralKey, category: Int) -> String:
        var forms = self.catalog.plural_forms(key)
        var req_rtl = self.catalog.is_rtl(locale)
        for anc in self.catalog.fallback_chain(locale):
            var got = self._pick(forms, req_rtl, anc, category)
            if not got and category != PLURAL_OTHER:
                got = self._pick(forms, req_rtl, anc, PLURAL_OTHER)
            if got:
                return got.value()
        return self.catalog.plural_name(key)

    def _pick(self, forms: List[Optional[Int]], req_rtl: Bool, anc: Int, cat: Int) -> Optional[String]:
        var k = forms[cat]
        if not k:
            return None
        return self._get_in_for(req_rtl, anc, k.value())

    def _get_in_for(self, req_rtl: Bool, anc: Int, key: Int) -> Optional[String]:
        if req_rtl and not self.catalog.is_rtl(anc):
            return self.catalog.get_message_isolated(anc, key)
        return self.catalog.get_message(anc, key)

    def _get(self, locale: Int, key: Int) -> Optional[String]:
        var req_rtl = self.catalog.is_rtl(locale)
        for anc in self.catalog.fallback_chain(locale):
            var m = self._get_in_for(req_rtl, anc, key)
            if m:
                return m
        return None

    def _formats(mut self, mut st: TrackedState) -> LocaleFormats:
        var locale = self.locale(st)
        return self._formats_for(locale)

    def _formats_for(self, locale: Int) -> LocaleFormats:
        if len(self.formats_all) == 0:
            return self.root_formats.copy()
        if locale >= 0 and locale < len(self.formats_all):
            return self.formats_all[locale].copy()
        return self.formats_all[0].copy()


def _render_plural(template: String, count: String, args: List[Tuple[String, String]]) -> String:
    var fb = List[Tuple[String, String]]()
    fb.append(("count", count))
    return render_with_fallback(template, args, fb)
