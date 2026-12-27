# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/segmenter.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Platform-independent parts of the word segmenter: UTF-16 to UTF-8 offset mapping,
CFStringTokenizer boundary collection, dictionary-run detection (`complex_script_runs`),
UAX #14 dictionary boundary validation and `words_with_complex_segmenter`.

Deviations: the OS dictionary backends (macOS CFStringTokenizer, Linux ICU, Windows icu.dll,
web Intl.Segmenter) are not ported, so `dictionary_words` is always False and `words` is the
rune-unicode UAX #29 rule-based fallback. `words_with_complex_segmenter` takes a
`RunSegmenter` trait value instead of a closure. `word_ends` needs `tailor_word_ends` from
rune-text-types (step 44) and is not ported."""
from rune_unicode.enums import GeneralCategory, WordBreak, LineBreakClass
from rune_unicode.lib import script, general_category, word_break, line_break_class
from rune_unicode.script import Script
from rune_unicode.utf8 import cp_at, utf8_len, decode_all
from rune_unicode.word import word_break_boundaries


struct Decoded(Copyable):
    var cps: List[UInt32]
    var offs: List[Int]  # byte offset of each code point; offs[n] == byte length

    def __init__(out self, text: String):
        self.cps = List[UInt32]()
        self.offs = List[Int]()
        var b = text.as_bytes()
        var pos = 0
        while pos < len(b):
            self.cps.append(cp_at(b, pos))
            self.offs.append(pos)
            pos += utf8_len(b[pos])
        self.offs.append(len(b))

    def n(self) -> Int:
        return len(self.cps)


def utf16_len(cp: UInt32) -> Int:
    if cp >= 0x10000:
        return 2
    return 1


def utf16_to_utf8_offsets(text: String, units: List[Int]) -> List[Int]:
    """Ascending UTF-16 code-unit offsets into strictly ascending UTF-8 byte offsets.
    Offsets inside a surrogate pair, duplicates, and offsets past `text` are skipped."""
    var d = Decoded(text)
    var out = List[Int]()
    var unit = 0
    var w = 0  # next wanted index
    for i in range(d.n() + 1):
        var at = d.offs[i]
        while w < len(units) and units[w] <= unit:
            var cur = units[w]
            w += 1
            if cur == unit and not (len(out) > 0 and out[len(out) - 1] == at):
                out.append(at)
        if i < d.n():
            unit += utf16_len(d.cps[i])
        else:
            unit += 1  # sentinel '\0'
    return out^


def push_cf_token_boundaries(
    location: Int, length: Int, max_unit: Int, mut last: Int, mut units: List[Int]
):
    """Records the UTF-16 boundary offsets of one CFStringTokenizer token range."""
    if location < 0 or length <= 0:
        return
    var start = min(location, max_unit)
    if start > last:
        units.append(start)
        last = start
    var end: Int
    if length >= max_unit - start:
        end = max_unit
    else:
        end = start + length
    if end > last:
        units.append(end)
        last = end


def _marks_only(d: Decoded, upto: Int) -> Bool:
    for i in range(upto):
        if not general_category(d.cps[i]).is_mark():
            return False
    return True


def is_valid_dictionary_boundary(text: String, b: Int) -> Bool:
    """Whether byte offset `b` is a valid strictly interior dictionary break (UAX #14 LB9, LB21)."""
    var d = Decoded(text)
    var total = d.offs[d.n()]
    if b <= 0 or b >= total:
        return False
    var idx = -1
    for i in range(d.n()):
        if d.offs[i] == b:
            idx = i
            break
    if idx < 0:  # not a char boundary
        return False
    if _marks_only(d, idx):
        return False
    var lb = line_break_class(d.cps[idx])
    if (
        lb == LineBreakClass.Nonstarter
        or lb == LineBreakClass.CombiningMark
        or lb == LineBreakClass.ZWJ
    ):
        return False
    return True


def dictionary_language(sc: Script) -> Optional[String]:
    if sc == Script.Thai:
        return Optional[String]("th")
    if sc == Script.Lao:
        return Optional[String]("lo")
    if sc == Script.Khmer:
        return Optional[String]("km")
    if sc == Script.Myanmar:
        return Optional[String]("my")
    if sc == Script.Han or sc == Script.Hiragana or sc == Script.Katakana:
        return Optional[String]("ja")
    return Optional[String]()


def continues_run(ch: UInt32, sc: Script, category: GeneralCategory) -> Bool:
    return (
        sc == Script.Inherited
        or category.is_mark()
        or ch == 0x200C
        or ch == 0x200D
        or ch == 0x30FC
    )


def starts_complex_run(sc: Script, wb: WordBreak) -> Optional[String]:
    if (
        wb == WordBreak.Numeric
        or wb == WordBreak.Extend
        or wb == WordBreak.Format
        or wb == WordBreak.ZWJ
    ):
        return Optional[String]()
    return dictionary_language(sc)


@fieldwise_init
struct ComplexRun(Copyable, ImplicitlyCopyable):
    var start: Int
    var end: Int
    var lang: String


def complex_script_runs(text: String) -> List[ComplexRun]:
    """Contiguous `(start, end, language)` byte ranges whose scripts need a dictionary."""
    var runs = List[ComplexRun]()
    var d = Decoded(text)
    var ascii = True
    for i in range(d.n()):
        if d.cps[i] >= 0x80:
            ascii = False
            break
    if ascii:
        return runs^
    var open_start = -1
    var open_lang = String()
    for i in range(d.n()):
        var ch = d.cps[i]
        var at = d.offs[i]
        var sc = script(ch)
        var wb = word_break(ch)
        if open_start >= 0:
            var starts = starts_complex_run(sc, wb)
            if continues_run(ch, sc, general_category(ch)) or (
                starts and starts.value() == open_lang
            ):
                continue
            runs.append(ComplexRun(open_start, at, open_lang))
        var nxt = starts_complex_run(sc, wb)
        if nxt:
            open_start = at
            open_lang = nxt.value()
        else:
            open_start = -1
    if open_start >= 0:
        runs.append(ComplexRun(open_start, d.offs[d.n()], open_lang))
    return runs^


def slice_str(text: String, start: Int, end: Int) -> String:
    var b = text.as_bytes()
    return String(unsafe_from_utf8=b[start:end])


def katakana_edge_joins(run_slice: String, neighbor: Optional[UInt32], from_end: Bool) -> Bool:
    """Whether `run_slice` joins with an adjacent ExtendNumLet (WB13a/WB13b)."""
    if not neighbor:
        return False
    if word_break(neighbor.value()) != WordBreak.ExtendNumLet:
        return False
    var cps = decode_all(run_slice)
    if len(cps) == 0:
        return False
    if from_end:
        var i = len(cps) - 1
        while i >= 0:
            var wb = word_break(cps[i])
            if not (
                wb == WordBreak.Extend
                or wb == WordBreak.Format
                or wb == WordBreak.ZWJ
            ):
                return word_break(cps[i]) == WordBreak.Katakana
            i -= 1
        return False
    return word_break(cps[0]) == WordBreak.Katakana


trait RunSegmenter:
    def segment_run(mut self, run: String, lang: String, mut out: List[Int]) -> Bool:
        """Appends interior boundaries (offsets relative to `run`); False = run stays intact."""
        ...


def push_ascending(mut out: List[Int], pos: Int):
    if pos > 0 and (len(out) == 0 or out[len(out) - 1] < pos):
        out.append(pos)


def words_with_complex_segmenter[S: RunSegmenter](text: String, mut seg: S) -> List[Int]:
    """UAX #29 word end byte offsets; complex-script runs delegate their interior to `seg`."""
    var out = List[Int]()
    var total = text.byte_length()
    if total == 0:
        return out^
    var runs = complex_script_runs(text)
    if len(runs) == 0:
        var bs = word_break_boundaries(text)
        for i in range(len(bs)):
            if bs[i] > 0:
                out.append(bs[i])
        return out^

    var tb = text.as_bytes()
    var cursor = 0
    for ri in range(len(runs)):
        var start = runs[ri].start
        var end = runs[ri].end
        var lang = runs[ri].lang
        var run_slice = slice_str(text, start, end)
        if cursor < start:
            var prev = decode_all(slice_str(text, cursor, start))
            var join_before = katakana_edge_joins(
                run_slice, Optional[UInt32](prev[len(prev) - 1]), False
            )
            var gap = slice_str(text, cursor, start)
            var gb = word_break_boundaries(gap)
            var glen = gap.byte_length()
            for k in range(len(gb)):
                var b = gb[k]
                if b == 0 or (join_before and b == glen):
                    continue
                push_ascending(out, cursor + b)
        var rcps = decode_all(run_slice)
        if len(rcps) >= 2:
            var bounds = List[Int]()
            if seg.segment_run(run_slice, lang, bounds):
                var rlen = run_slice.byte_length()
                var rb = run_slice.as_bytes()
                for k in range(len(bounds)):
                    var rel = bounds[k]
                    if rel > 0 and rel < rlen and (Int(rb[rel]) & 0xC0) != 0x80:
                        push_ascending(out, start + rel)
        var join_after = False
        if end < total:
            join_after = katakana_edge_joins(
                run_slice, Optional[UInt32](cp_at(tb, end)), True
            )
        if not join_after:
            push_ascending(out, end)
        cursor = end

    if cursor < total:
        var tail = slice_str(text, cursor, total)
        var tbnd = word_break_boundaries(tail)
        for k in range(len(tbnd)):
            if tbnd[k] > 0:
                push_ascending(out, cursor + tbnd[k])
    if len(out) == 0 or out[len(out) - 1] != total:
        out.append(total)
    return out^


def dictionary_words(text: String, language: String, mut out: List[Int]) -> Bool:
    """No OS dictionary backend is ported: always False."""
    return False


def words(text: String) -> List[Int]:
    """Word end offsets using the rune-unicode UAX #29 rule-based fallback."""
    var out = List[Int]()
    var bs = word_break_boundaries(text)
    for i in range(len(bs)):
        if bs[i] > 0:
            out.append(bs[i])
    return out^
