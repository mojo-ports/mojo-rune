# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-spell/src/substitutions.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Platform text-substitution preferences (macOS System Settings > Keyboard > Text Input) and
user-defined text replacements, with deterministic overrides for headless tests.

Rust keeps the overrides in thread-locals and restores them when a guard drops; here they live in
`SubstState` (owned by `Spell`) and each guard is handed back to `restore_*`. The platform half
(`NSSpellChecker`) is asked by `Spell` when no override is set.
"""


@fieldwise_init
struct SystemSubstitutionPrefs(Copyable, ImplicitlyCopyable, Equatable):
    """System-wide automatic text-substitution preferences reported by the OS."""

    var smart_quotes: Bool
    var smart_dashes: Bool
    var text_replacement: Bool
    var smart_period: Bool

    def __init__(out self):
        self.smart_quotes = False
        self.smart_dashes = False
        self.text_replacement = False
        self.smart_period = False

    def __eq__(self, o: SystemSubstitutionPrefs) -> Bool:
        return (
            self.smart_quotes == o.smart_quotes
            and self.smart_dashes == o.smart_dashes
            and self.text_replacement == o.text_replacement
            and self.smart_period == o.smart_period
        )

    def __ne__(self, o: SystemSubstitutionPrefs) -> Bool:
        return not (self == o)


@fieldwise_init
struct Replacement(Copyable, ImplicitlyCopyable, Equatable):
    """A `(shortcut, replacement)` pair."""

    var replace: String
    var with_: String

    def __eq__(self, o: Replacement) -> Bool:
        return self.replace == o.replace and self.with_ == o.with_

    def __ne__(self, o: Replacement) -> Bool:
        return not (self == o)


@fieldwise_init
struct DefaultItem(Copyable, ImplicitlyCopyable):
    """An `NSUserDictionaryReplacementItems` entry: `(replace, with, enabled)`."""

    var replace: String
    var with_: String
    var on: Bool


@fieldwise_init
struct Quotes(Copyable, ImplicitlyCopyable, Equatable):
    """`[double_open, double_close, single_open, single_close]`."""

    var q0: String
    var q1: String
    var q2: String
    var q3: String

    def __eq__(self, o: Quotes) -> Bool:
        return self.q0 == o.q0 and self.q1 == o.q1 and self.q2 == o.q2 and self.q3 == o.q3

    def __ne__(self, o: Quotes) -> Bool:
        return not (self == o)


def _contains(list: List[String], s: String) -> Bool:
    for i in range(len(list)):
        if list[i] == s:
            return True
    return False


def merge_replacement_pairs(defaults: List[DefaultItem], checker: List[Replacement]) -> List[Replacement]:
    """Merges `NSUserDefaults`'s `NSUserDictionaryReplacementItems` with
    `NSSpellChecker.userReplacementsDictionary`.

    Disabled items from `defaults` suppress stale entries with the same shortcut in `checker`; enabled
    `defaults` entries take precedence over `checker`; empty shortcuts and no-op pairs
    (`replace == with`) are ignored."""
    var disabled = List[String]()
    var seen = List[String]()
    var outs = List[Replacement]()
    for i in range(len(defaults)):
        var it = defaults[i]
        if it.replace.byte_length() == 0:
            continue
        if not it.on:
            disabled.append(it.replace)
            continue
        if it.replace == it.with_:
            continue
        if not _contains(seen, it.replace):
            seen.append(it.replace)
            outs.append(Replacement(it.replace, it.with_))
    for i in range(len(checker)):
        var it = checker[i]
        if it.replace.byte_length() == 0 or it.replace == it.with_ or _contains(disabled, it.replace):
            continue
        if not _contains(seen, it.replace):
            seen.append(it.replace)
            outs.append(Replacement(it.replace, it.with_))
    return outs^


@fieldwise_init
struct TestReplacementsGuard(Movable):
    var prev_has: Bool
    var prev: List[Replacement]


@fieldwise_init
struct TestSubstitutionPrefsGuard(Movable):
    var prev_has: Bool
    var prev: SystemSubstitutionPrefs


@fieldwise_init
struct TestQuotesGuard(Movable):
    var prev_has: Bool
    var prev: Quotes


struct SubstState(Movable):
    """The test overrides plus the cached system replacements (`TEST_*`, `CACHED_REPLACEMENTS`)."""

    var replacements_has: Bool
    var replacements: List[Replacement]
    var prefs_has: Bool
    var prefs: SystemSubstitutionPrefs
    var quotes_has: Bool
    var quotes: Quotes
    var cached_has: Bool
    var cached: List[Replacement]

    def __init__(out self):
        self.replacements_has = False
        self.replacements = List[Replacement]()
        self.prefs_has = False
        self.prefs = SystemSubstitutionPrefs()
        self.quotes_has = False
        self.quotes = Quotes(String(), String(), String(), String())
        self.cached_has = False
        self.cached = List[Replacement]()

    def with_test_replacements(mut self, var items: List[Replacement]) -> TestReplacementsGuard:
        var g = TestReplacementsGuard(self.replacements_has, self.replacements.copy())
        self.replacements_has = True
        self.replacements = items^
        return g^

    def restore_replacements(mut self, var g: TestReplacementsGuard):
        self.replacements_has = g.prev_has
        swap(self.replacements, g.prev)

    def with_test_substitution_prefs(mut self, prefs: SystemSubstitutionPrefs) -> TestSubstitutionPrefsGuard:
        var g = TestSubstitutionPrefsGuard(self.prefs_has, self.prefs)
        self.prefs_has = True
        self.prefs = prefs
        return g^

    def restore_prefs(mut self, var g: TestSubstitutionPrefsGuard):
        self.prefs_has = g.prev_has
        self.prefs = g.prev

    def with_test_quotes(mut self, quotes: Quotes) -> TestQuotesGuard:
        var g = TestQuotesGuard(self.quotes_has, self.quotes)
        self.quotes_has = True
        self.quotes = quotes
        return g^

    def restore_quotes(mut self, var g: TestQuotesGuard):
        self.quotes_has = g.prev_has
        self.quotes = g.prev

    def refresh_user_replacements(mut self):
        """Clears any cached system text replacements so the next `user_replacements` re-reads them."""
        self.cached_has = False
        self.cached = List[Replacement]()
