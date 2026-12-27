# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-spell/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The platform's spell checker for text fields that ask for it: AppKit's `NSSpellChecker` on macOS,
installed system Hunspell dictionaries on Linux, none elsewhere (Windows `ISpellChecker`, Android and the
browser `spell.wasm` backends are not ported). A field's misspelled words get a red marker under them and
their suggestions in its menu.

Where the platform checks one language at a time (Linux), an app picks the dictionaries:
`available_languages`, `set_languages`. A word is misspelled when every chosen dictionary says so, as
Chromium's multilingual checking does. macOS picks each text's language itself.

Upstream keeps its state in process statics and thread-locals; this single-threaded port keeps it in one
`Spell` value the app owns. Differences from upstream, all from single-threading and the absence of
closures and trait objects:
- no checker thread (`worker.rs`), `Wake`, `asked`/inbox queues or procwatch gauges: words are checked
  synchronously, so `by_words` always completes (`whole == True`);
- `misspelled(text, wake)` has no `wake`; on macOS it always takes upstream's synchronous path;
- the test checker override is a list of words (see `spell_revision`);
- `pause::observe`/`tick` are `Spell` methods supplying `arrivals()`.
"""

from rune_spell.spell_linux import LinuxBackend
import rune_spell.spell_macos as spell_macos
from rune_spell.spell_pause import Watch, TickResult
import rune_spell.spell_pause as spell_pause
from rune_spell.spell_revision import RevisionState, TestOverrideGuard
from rune_spell.spell_sort import by_cached_str_key
from rune_spell.spell_substitutions import (
    Quotes,
    Replacement,
    SubstState,
    SystemSubstitutionPrefs,
)
from rune_spell.spell_tags import dialect_name, resolve_languages
from rune_spell.spell_util import (
    ByteRange,
    contains_str,
    has_checkable_word,
    hash_range,
    hash_str,
    is_checkable_range,
    split_whitespace_in,
    slice_str,
    split_whitespace,
    trim_str,
)

comptime MAX_SUGGESTIONS = 5
"""The most suggestions a field's menu offers, as Chromium's."""
comptime MAX_WORDS = 8192
"""The most words `Words` keeps before it starts over."""
comptime RESET_CAPACITY = 256
comptime CHECKED_MAX_ENTRIES = 256

comptime PLATFORM_NONE = 0
comptime PLATFORM_LINUX = 1
comptime PLATFORM_MACOS = 2


struct CheckedCache(Movable):
    """Cache of checked whole-text misspelled ranges for one dictionary generation."""

    var generation: UInt64
    var entries: Dict[UInt64, List[ByteRange]]

    def __init__(out self):
        self.generation = 0
        self.entries = Dict[UInt64, List[ByteRange]]()

    def insert(mut self, key: UInt64, var found: List[ByteRange]):
        self.entries[key] = found^

    def reset(mut self, generation: UInt64):
        self.generation = generation
        self.entries = Dict[UInt64, List[ByteRange]]()

    def clear_overflow(mut self) -> Bool:
        if len(self.entries) <= CHECKED_MAX_ENTRIES:
            return False
        self.entries = Dict[UInt64, List[ByteRange]]()
        return True


struct Words(Movable):
    """Each checked word's misspelled parts for one generation: a key typed into a long draft checks the
    one word it changed, not the draft. Parts are byte ranges in the word (`known`) or in the line
    (`lines`, keyed by the line's `FxHasher` digest)."""

    var generation: UInt64
    var known: Dict[String, List[ByteRange]]
    var lines: Dict[UInt64, List[ByteRange]]

    def __init__(out self):
        self.generation = 0
        self.known = Dict[String, List[ByteRange]]()
        self.lines = Dict[UInt64, List[ByteRange]]()

    def reset(mut self, generation: UInt64):
        self.generation = generation
        self.known = Dict[String, List[ByteRange]]()
        self.lines = Dict[UInt64, List[ByteRange]]()

    def insert_known(mut self, var word: String, var parts: List[ByteRange]):
        self.known[word^] = parts^

    def insert_line(mut self, key: UInt64, var parts: List[ByteRange]):
        self.lines[key] = parts^

    def clear_lines_if_over(mut self):
        if len(self.lines) <= MAX_WORDS:
            return
        self.lines = Dict[UInt64, List[ByteRange]]()

    def clear_known_if_over(mut self, incoming: Int):
        if len(self.known) + incoming <= MAX_WORDS:
            return
        self.known = Dict[String, List[ByteRange]]()

    def take_done(mut self, current: UInt64):
        """Starts over when the generation moved (there is no checker thread to take answers from)."""
        if self.generation != current:
            self.reset(current)


@fieldwise_init
struct LineInfo(Copyable, ImplicitlyCopyable):
    var at: Int
    var end: Int
    var key: UInt64


@fieldwise_init
struct WordTok(Copyable, ImplicitlyCopyable):
    """A checkable word of a line and where it starts in it."""

    var off: Int
    var end: Int


def words_of(line: String) -> List[WordTok]:
    """`line`'s checkable words and where each starts in it."""
    return words_in(line, 0, line.byte_length())


def words_in(text: String, lo: Int, hi: Int) -> List[WordTok]:
    """The checkable words of `text[lo..hi]`, offsets relative to `lo`."""
    var outs = List[WordTok]()
    var toks = split_whitespace_in(text, lo, hi)
    for i in range(len(toks)):
        if is_checkable_range(text, lo + toks[i].a, lo + toks[i].b):
            outs.append(WordTok(toks[i].a, toks[i].b))
    return outs^


def _sort_strings(mut v: List[String]):
    by_cached_str_key(v, v.copy())


def _dedup_sorted(v: List[String]) -> List[String]:
    var outs = List[String]()
    for i in range(len(v)):
        if i == 0 or v[i] != v[i - 1]:
            outs.append(v[i])
    return outs^


struct Spell(Movable):
    """All of the crate's state (see the module docs)."""

    var platform: Int
    var linux: LinuxBackend
    var chosen: List[String]
    var generation_n: UInt64
    var lang_gen: UInt64
    var lang_cache: List[String]
    var checked: CheckedCache
    var words: Words
    var rev: RevisionState
    var subst: SubstState
    var thread_arrivals: UInt64
    var async_arrived: UInt64

    def __init__(out self, platform: Int):
        self.platform = platform
        self.linux = LinuxBackend.system()
        self.chosen = List[String]()
        self.generation_n = 0
        self.lang_gen = UInt64(0xFFFFFFFFFFFFFFFF)
        self.lang_cache = List[String]()
        self.checked = CheckedCache()
        self.words = Words()
        self.rev = RevisionState()
        self.subst = SubstState()
        self.thread_arrivals = 0
        self.async_arrived = 0

    @staticmethod
    def system() -> Spell:
        """The checker of the platform this program runs on."""
        comptime if spell_macos.IS_MACOS:
            return Spell(PLATFORM_MACOS)
        elif _is_linux():
            return Spell(PLATFORM_LINUX)
        else:
            return Spell(PLATFORM_NONE)

    @staticmethod
    def with_linux(var backend: LinuxBackend) -> Spell:
        """A Linux Hunspell checker over `backend` (tests use synthetic directories)."""
        var s = Spell(PLATFORM_LINUX)
        s.linux = backend^
        return s^

    # ---- platform dispatch -------------------------------------------------------------------

    def _p_available(mut self) -> List[String]:
        if self.platform == PLATFORM_LINUX:
            return self.linux.available()
        return List[String]()

    def _p_preferred(self) -> List[String]:
        if self.platform == PLATFORM_LINUX:
            return self.linux.preferred()
        return List[String]()

    def _p_misspelled(mut self, text: String) -> List[ByteRange]:
        if self.platform == PLATFORM_LINUX:
            var active = self.languages()
            return self.linux.misspelled(self.generation_n, active, text, self.generation_n)
        if self.platform == PLATFORM_MACOS:
            return spell_macos.misspelled(text)
        return List[ByteRange]()

    def _p_suggest(mut self, word: String) -> List[String]:
        if self.platform == PLATFORM_LINUX:
            var active = self.languages()
            return self.linux.suggest(self.generation_n, active, word, self.generation_n)
        if self.platform == PLATFORM_MACOS:
            return spell_macos.suggest(word)
        return List[String]()

    def _p_learn(mut self, word: String):
        if self.platform == PLATFORM_LINUX:
            self.linux.learn(word)
        elif self.platform == PLATFORM_MACOS:
            spell_macos.learn(word)

    # ---- languages ---------------------------------------------------------------------------

    def generation(self) -> UInt64:
        """The current generation, for a thread's checkers to know when to start over."""
        return self.generation_n

    def available_languages(mut self) -> List[String]:
        """The dictionaries a field's Spellcheck Languages menu offers, as language tags (`en-US`)."""
        var found = self._p_available()
        var keys = List[String]()
        for i in range(len(found)):
            keys.append(language_name(found[i]))
        by_cached_str_key(found, keys)
        return found^

    def languages(mut self) -> List[String]:
        """The dictionaries checking text now: those `set_languages` chose that the platform has, else one
        per system language, with US English added when none of them is English."""
        if self.lang_gen == self.generation_n:
            return self.lang_cache.copy()
        var available = self._p_available()
        self.lang_cache = resolve_languages(available, self.chosen, self._p_preferred())
        self.lang_gen = self.generation_n
        return self.lang_cache.copy()

    def set_languages(mut self, tags: List[String]):
        """Check with these dictionaries. None, or none the platform has, follows the system languages."""
        if len(self.chosen) == len(tags):
            var same = True
            for i in range(len(tags)):
                if self.chosen[i] != tags[i]:
                    same = False
                    break
            if same:
                return
        self.chosen = tags.copy()
        self.generation_n += 1

    # ---- checking ----------------------------------------------------------------------------

    def misspelled(mut self, text: String) -> List[ByteRange]:
        """The byte ranges of `text`'s misspelled words."""
        var ov = self.rev.test_misspelled(text)
        if ov:
            return ov.take()
        if not has_checkable_word(text):
            return List[ByteRange]()
        var key = hash_str(text)
        if self.checked.generation != self.generation_n:
            self.checked.reset(self.generation_n)
        var cached = self.checked.entries.get(key)
        if cached:
            return cached.take()
        _ = self.checked.clear_overflow()
        var found: List[ByteRange]
        var whole: Bool
        if self.platform == PLATFORM_LINUX:
            var r = self._by_words(text)
            found = r.found.copy()
            whole = r.whole
        else:
            found = self._p_misspelled(text)
            whole = True
        if whole:
            self.checked.insert(key, found.copy())
        return found^

    def _check_words(mut self, words: List[String]) -> List[List[ByteRange]]:
        """`words`' misspelled parts, as byte ranges in each word, from one call to the checker."""
        var batch = String()
        for i in range(len(words)):
            if i > 0:
                batch += "\n"
            batch += words[i]
        var found = self._p_misspelled(batch)
        var outs = List[List[ByteRange]]()
        var start = 0
        for wi in range(len(words)):
            var end = start + words[wi].byte_length()
            var parts = List[ByteRange]()
            for fi in range(len(found)):
                if found[fi].a >= start and found[fi].b <= end:
                    parts.append(ByteRange(found[fi].a - start, found[fi].b - start))
            outs.append(parts^)
            start = end + 1
        return outs^

    def _by_words(mut self, text: String) -> ByWords:
        """`text`'s misspelled words, from each line's and word's cached answers, and whether every word
        had one. Words are what whitespace separates: the checker marks nothing across it. A line's
        answer is kept once all its words have one."""
        var current = self.generation_n
        if self.words.generation != current:
            self.words.reset(current)
        self.words.take_done(current)
        self.words.clear_lines_if_over()
        var tb = text.as_bytes()
        var lines = List[LineInfo]()
        var ls = 0
        for i in range(len(tb) + 1):
            if i == len(tb) or tb[i] == 10:
                lines.append(LineInfo(ls, i, hash_range(text, ls, i)))
                ls = i + 1
        var open = List[Int]()
        for li in range(len(lines)):
            if lines[li].key not in self.words.lines:
                open.append(li)
        var fresh = List[String]()
        var line_words = List[List[WordTok]]()
        var line_wds = List[List[String]]()
        var is_open = List[Bool](length=len(lines), fill=False)
        for oi in range(len(open)):
            is_open[open[oi]] = True
        for li in range(len(lines)):
            if not is_open[li]:
                line_words.append(List[WordTok]())
                line_wds.append(List[String]())
                continue
            var toks = words_in(text, lines[li].at, lines[li].end)
            var wds = List[String](capacity=len(toks))
            for wi in range(len(toks)):
                wds.append(slice_str(text, lines[li].at + toks[wi].off, lines[li].at + toks[wi].end))
            line_words.append(toks^)
            line_wds.append(wds^)
        for oi in range(len(open)):
            var li = open[oi]
            for wi in range(len(line_wds[li])):
                if line_wds[li][wi] not in self.words.known:
                    fresh.append(line_wds[li][wi])
        _sort_strings(fresh)
        fresh = _dedup_sorted(fresh)
        if len(fresh) > 0:
            self.words.clear_known_if_over(len(fresh))
            var res = self._check_words(fresh)
            for i in range(len(fresh)):
                self.words.insert_known(fresh[i], res[i].copy())
        var whole = True
        for oi in range(len(open)):
            var li = open[oi]
            var parts = List[ByteRange]()
            var complete = True
            for wi in range(len(line_wds[li])):
                var off = line_words[li][wi].off
                var kn = self.words.known.get(line_wds[li][wi])
                if kn:
                    var k = kn.take()
                    for pi in range(len(k)):
                        parts.append(ByteRange(off + k[pi].a, off + k[pi].b))
                else:
                    complete = False
                    break
            if complete:
                self.words.insert_line(lines[li].key, parts^)
            else:
                whole = False
        var found = List[ByteRange]()
        for li in range(len(lines)):
            var at = lines[li].at
            var lk = self.words.lines.get(lines[li].key)
            if lk:
                var p = lk.take()
                for pi in range(len(p)):
                    found.append(ByteRange(at + p[pi].a, at + p[pi].b))
            else:
                for wi in range(len(line_wds[li])):
                    var off = line_words[li][wi].off
                    var kn = self.words.known.get(line_wds[li][wi])
                    if kn:
                        var k = kn.take()
                        for pi in range(len(k)):
                            found.append(ByteRange(at + off + k[pi].a, at + off + k[pi].b))
        self.words.clear_lines_if_over()
        self.words.clear_known_if_over(0)
        return ByWords(found^, whole)

    def misspelled_at(mut self, text: String, at: Int) -> Optional[ByteRange]:
        """The misspelled word of `text` at UTF-8 byte offset `at` (inside the word or at its end)."""
        if at > text.byte_length():
            return None
        var r = self.misspelled(text)
        for i in range(len(r)):
            if r[i].a <= at and at <= r[i].b:
                return r[i]
        return None

    def suggest(mut self, word: String) -> List[String]:
        """The platform spell checker's replacement suggestions for misspelled `word`, best first
        (capped at 5). Empty where no checker or dictionary is available."""
        if not has_checkable_word(word):
            return List[String]()
        var found = self._p_suggest(word)
        var outs = List[String]()
        for i in range(len(found)):
            if found[i] != word and len(outs) < MAX_SUGGESTIONS:
                outs.append(found[i])
        return outs^

    def learn(mut self, word_in: String):
        """Adds `word` to the user's dictionary so the checker no longer marks it as misspelled and
        invalidates cached results."""
        var word = trim_str(word_in)
        if word.byte_length() == 0:
            return
        if not self.rev.has_test_override():
            self._p_learn(word)
        self.generation_n += 1
        var next = self.generation_n
        self.checked.reset(next)
        self.words.reset(next)
        self.rev.note_learned()

    def rest(mut self):
        """Idle rest: drops the caches and, on Linux, the loaded dictionaries (learned words are kept)."""
        var current = self.generation_n
        self.checked.reset(current)
        self.words.reset(current)
        if self.platform == PLATFORM_LINUX:
            self.linux.rest_clear()

    # ---- arrivals, revision, pause -----------------------------------------------------------

    def arrivals(self) -> UInt64:
        """How many times marked words arrived from a checker (native async arrivals on macOS)."""
        return self.thread_arrivals + self.async_arrived

    def note_async_arrival(mut self):
        self.async_arrived += 1

    def revision(self) -> UInt64:
        return self.rev.revision(self.generation_n, self.arrivals())

    def observe(
        mut self, mut watch: Watch, path: String, text: String, range_a: Int, range_b: Int, now: Float64
    ) -> Optional[Int]:
        return spell_pause.observe(watch, path, text, range_a, range_b, now, self.arrivals())

    def tick(mut self, mut watch: Watch, now: Float64) -> TickResult:
        return spell_pause.tick(watch, now, self.arrivals())

    # ---- substitutions -----------------------------------------------------------------------

    def system_substitution_prefs(self) -> SystemSubstitutionPrefs:
        if self.subst.prefs_has:
            return self.subst.prefs
        if self.platform == PLATFORM_MACOS:
            return spell_macos.system_substitution_prefs()
        return SystemSubstitutionPrefs()

    def user_replacements(mut self) -> List[Replacement]:
        if self.subst.replacements_has:
            return self.subst.replacements.copy()
        if self.platform == PLATFORM_MACOS:
            if not self.subst.cached_has:
                self.subst.cached = spell_macos.user_replacements()
                self.subst.cached_has = True
            return self.subst.cached.copy()
        return List[Replacement]()

    def refresh_user_replacements(mut self):
        self.subst.refresh_user_replacements()

    def user_quotes(self, language: String) -> Optional[Quotes]:
        if self.subst.quotes_has:
            return self.subst.quotes
        if self.platform == PLATFORM_MACOS:
            return spell_macos.user_quotes(language)
        return None


@fieldwise_init
struct ByWords(Movable):
    var found: List[ByteRange]
    var whole: Bool


def _is_linux() -> Bool:
    from std.sys import CompilationTarget

    return CompilationTarget.is_linux()


def language_name(tag: String) -> String:
    """A language tag's English name as a browser's `Intl.DisplayNames` gives it: `en-US` is
    "American English"; other tags are their own name (the Linux/macOS platform names)."""
    var d = dialect_name(tag)
    if d:
        return d.take()
    return tag


def language_name_in(tag: String, locale: String) -> Optional[String]:
    """No ICU is available here (only Windows provides ICU display names upstream)."""
    return None


def sort_names_in(mut names: List[String], locale: String):
    """Sorts `names` by their lowercased names (no platform provides locale-aware sorting here)."""
    from rune_hunspell.hunspell_case import to_lowercase_str
    from rune_hunspell.hunspell_util import SV

    var keys = List[String]()
    for i in range(len(names)):
        keys.append(to_lowercase_str(SV.of(names[i])).to_string())
        _ = names[i].byte_length()
    by_cached_str_key(names, keys)
