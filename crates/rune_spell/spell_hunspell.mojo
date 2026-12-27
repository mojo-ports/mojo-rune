# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-spell/src/hunspell.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared Hunspell dictionary decoding, word filtering, checking and suggestions used by the Linux
backend (`spell_linux.mojo`, direct `hunspell_lib`).

The Rust `misspelled_with` takes a `FnMut(&str) -> bool`; closures are not available, so it is
generic over the `WordPredicate` trait (static dispatch, no trait objects).
"""

from rune_hunspell.hunspell_case import is_uppercase_cp
from rune_hunspell.hunspell_check import CheckScratch
from rune_hunspell.hunspell_lib import Dictionary
from rune_hunspell.hunspell_util import SV
from rune_spell.spell_util import (
    ByteRange,
    is_alphabetic_cp,
    slice_str,
    split_whitespace,
    str_eq_ignore_ascii_case,
)
from rune_unicode.word import WordSegment, split_word_bound_indices


@fieldwise_init
struct Encoding(Copyable, ImplicitlyCopyable, Equatable):
    var v: Int

    comptime Utf8 = Encoding(0)
    comptime Iso8859_1 = Encoding(1)
    comptime Iso8859_15 = Encoding(2)
    comptime Other = Encoding(3)

    def __eq__(self, o: Encoding) -> Bool:
        return self.v == o.v

    def __ne__(self, o: Encoding) -> Bool:
        return self.v != o.v


comptime MAX_WORD_CACHE_ENTRIES = 2048
"""Maximum unique checked words cached per `misspelled_with` call, so repeated words are checked
once without unbounded per-call memory growth on adversarial documents."""


trait WordPredicate:
    """`is_correct` returns true when any active dictionary accepts the word."""

    def is_correct(mut self, word: String) -> Bool:
        ...


def _has_skip_char(chunk: String) -> Bool:
    """Paths, URLs, addresses and code are not prose."""
    var b = chunk.as_bytes()
    var n = len(b)
    for i in range(n):
        var c = b[i]
        if (
            c == 47  # /
            or c == 64  # @
            or c == 96  # `
            or c == 95  # _
            or c == 92  # \
            or c == 61  # =
            or c == 60  # <
            or c == 62  # >
            or c == 123  # {
            or c == 125  # }
        ):
            return True
        if c == 58 and i + 1 < n and b[i + 1] == 58:  # ::
            return True
    return False


def _all_ascii_letters(s: String) -> Bool:
    var b = s.as_bytes()
    if len(b) == 0:
        return False
    for i in range(len(b)):
        var c = b[i]
        if not ((c >= 65 and c <= 90) or (c >= 97 and c <= 122)):
            return False
    return True


def misspelled_with[P: WordPredicate](text: String, mut pred: P) -> List[ByteRange]:
    """Misspelled word byte ranges in `text` using a caller-supplied deterministic word predicate."""
    var outs = List[ByteRange]()
    var cache = Dict[String, Bool]()
    var chunks = split_whitespace(text)
    for ci in range(len(chunks)):
        var chunk_at = chunks[ci].a
        var chunk = slice_str(text, chunks[ci].a, chunks[ci].b)
        if _has_skip_char(chunk):
            continue
        # A chunk of ASCII letters only is a single UAX #29 word: skip the segmenter.
        var segs: List[WordSegment]
        if _all_ascii_letters(chunk):
            segs = List[WordSegment]()
            segs.append(WordSegment(0, chunk))
        else:
            segs = split_word_bound_indices(chunk)
        for si in range(len(segs)):
            ref word = segs[si].text
            if not checked(word):
                continue
            var ok: Bool
            var cached = cache.get(word)
            if cached:
                ok = cached.value()
            else:
                ok = pred.is_correct(word)
                if len(cache) < MAX_WORD_CACHE_ENTRIES:
                    cache[word] = ok
            if not ok:
                var at = segs[si].start
                outs.append(ByteRange(chunk_at + at, chunk_at + at + word.byte_length()))
    return outs^


struct DictsPredicate(Movable, WordPredicate):
    """Checks a word against every dictionary (`dicts.iter().any(check_with_scratch)`)."""

    var dicts: List[Dictionary]
    var scratch: CheckScratch

    def __init__(out self, var dicts: List[Dictionary]):
        self.dicts = dicts^
        self.scratch = CheckScratch()

    def is_correct(mut self, word: String) -> Bool:
        for i in range(len(self.dicts)):
            if self.dicts[i].check_with_scratch(SV.of(word), self.scratch):
                _ = word.byte_length()
                return True
        _ = word.byte_length()
        return False


@fieldwise_init
struct MisspelledResult(Movable):
    var found: List[ByteRange]
    var dicts: List[Dictionary]


def misspelled(var dicts: List[Dictionary], text: String) -> MisspelledResult:
    """Misspelled word byte ranges in `text`: a word is misspelled when every active dictionary
    rejects it. Returns the dictionaries back with the ranges (they are moved through the
    predicate, as Rust borrows them)."""
    if len(dicts) == 0:
        return MisspelledResult(List[ByteRange](), dicts^)
    var pred = DictsPredicate(dicts^)
    var found = misspelled_with(text, pred)
    var back = List[Dictionary]()
    swap(back, pred.dicts)
    return MisspelledResult(found^, back^)


def checked(word: String) -> Bool:
    """A word worth checking: letters (an apostrophe inside), at least two, no digits, and no
    capital after its first letter (an acronym or an identifier)."""
    if _all_ascii_letters(word):
        var b = word.as_bytes()
        if len(b) < 2:
            return False
        for i in range(1, len(b)):
            if b[i] >= 65 and b[i] <= 90:
                return False
        return True
    var letters = 0
    var cps = SV.of(word).chars()
    for i in range(len(cps)):
        var c = cps[i]
        if is_alphabetic_cp(c):
            letters += 1
        elif c != 39 and c != 0x2019:
            return False
        if i > 0 and is_uppercase_cp(c):
            return False
    _ = word.byte_length()
    return letters >= 2


def suggest(dicts: List[Dictionary], word: String) -> List[String]:
    """Suggestions for `word` across `dicts`, deduplicated in dictionary order."""
    var outs = List[String]()
    var found = List[String]()
    for di in range(len(dicts)):
        dicts[di].suggest(SV.of(word), found)
        for i in range(len(found)):
            var dup = False
            for k in range(len(outs)):
                if outs[k] == found[i]:
                    dup = True
                    break
            if not dup:
                outs.append(found[i])
    _ = word.byte_length()
    return outs^


def escape_dic_word(word: String) -> String:
    """Escapes a plain word for `Dictionary::add`, where `/` starts flags and `\\` escapes."""
    var b = word.as_bytes()
    var out_b = List[UInt8](capacity=len(b) + 2)
    for i in range(len(b)):
        if b[i] == 47 or b[i] == 92:
            out_b.append(92)
        out_b.append(b[i])
    return String(unsafe_from_utf8=Span(out_b))


@fieldwise_init
struct DecodedPair(Movable):
    var ok: Bool
    var aff: String
    var dic: String


def is_valid_utf8(b: Span[UInt8, _]) -> Bool:
    """`std::str::from_utf8(b).is_ok()`."""
    var n = len(b)
    var i = 0
    while i < n:
        var c = b[i]
        if c < 0x80:
            i += 1
            continue
        var need: Int
        var lo: UInt8 = 0x80
        var hi: UInt8 = 0xBF
        if c >= 0xC2 and c <= 0xDF:
            need = 1
        elif c == 0xE0:
            need = 2
            lo = 0xA0
        elif c >= 0xE1 and c <= 0xEC:
            need = 2
        elif c == 0xED:
            need = 2
            hi = 0x9F
        elif c >= 0xEE and c <= 0xEF:
            need = 2
        elif c == 0xF0:
            need = 3
            lo = 0x90
        elif c >= 0xF1 and c <= 0xF3:
            need = 3
        elif c == 0xF4:
            need = 3
            hi = 0x8F
        else:
            return False
        if i + need >= n:
            return False
        if b[i + 1] < lo or b[i + 1] > hi:
            return False
        for k in range(2, need + 1):
            if b[i + k] < 0x80 or b[i + k] > 0xBF:
                return False
        i += need + 1
    return True


def decode_pair(aff: List[UInt8], dic: List[UInt8]) -> DecodedPair:
    """Decodes a Hunspell `.aff` / `.dic` byte pair honoring the `.aff` `SET` directive (UTF-8 with
    optional BOM, ISO-8859-1, and ISO-8859-15)."""
    var enc = detect_encoding(aff)
    var a = decode_bytes(aff, enc)
    if not a:
        return DecodedPair(False, String(), String())
    var d = decode_bytes(dic, enc)
    if not d:
        return DecodedPair(False, String(), String())
    return DecodedPair(True, a.take(), d.take())


def parse(aff: List[UInt8], dic: List[UInt8]) -> Optional[Dictionary]:
    """Decodes and parses a Hunspell `.aff` / `.dic` byte pair into a `Dictionary`."""
    var pair = decode_pair(aff, dic)
    if not pair.ok:
        return None
    try:
        var d = Dictionary.new(SV.of(pair.aff), SV.of(pair.dic))
        _ = pair.aff.byte_length()
        _ = pair.dic.byte_length()
        return d^
    except:
        _ = pair.aff.byte_length()
        _ = pair.dic.byte_length()
        return None


def _is_ws(b: UInt8) -> Bool:
    return b == 32 or b == 9 or b == 10 or b == 12 or b == 13


def detect_encoding(aff_all: List[UInt8]) -> Encoding:
    var n = len(aff_all)
    var start0 = 0
    if n >= 3 and aff_all[0] == 0xEF and aff_all[1] == 0xBB and aff_all[2] == 0xBF:
        start0 = 3
    var pos = start0
    while pos <= n:
        # one line [pos, e)
        var e = pos
        while e < n and aff_all[e] != 10:
            e += 1
        var le = e
        if le > pos and aff_all[le - 1] == 13:
            le -= 1
        var s = pos
        while s < le and _is_ws(aff_all[s]):
            s += 1
        if s < le and aff_all[s] != 35:
            # split tokens
            var toks = List[Tuple[Int, Int]]()
            var i = s
            while i < le and len(toks) < 2:
                while i < le and _is_ws(aff_all[i]):
                    i += 1
                if i >= le:
                    break
                var j = i
                while j < le and not _is_ws(aff_all[j]):
                    j += 1
                toks.append((i, j))
                i = j
            if len(toks) > 0:
                var kw = String(unsafe_from_utf8=Span(aff_all)[toks[0][0] : toks[0][1]])
                if str_eq_ignore_ascii_case(kw, "SET"):
                    if len(toks) < 2:
                        return Encoding.Utf8
                    var eb = Span(aff_all)[toks[1][0] : toks[1][1]]
                    if not is_valid_utf8(eb):
                        return Encoding.Other
                    var name = String(unsafe_from_utf8=eb)
                    if str_eq_ignore_ascii_case(name, "UTF-8") or str_eq_ignore_ascii_case(name, "UTF8"):
                        return Encoding.Utf8
                    if (
                        str_eq_ignore_ascii_case(name, "ISO8859-1")
                        or str_eq_ignore_ascii_case(name, "ISO-8859-1")
                        or str_eq_ignore_ascii_case(name, "ISO_8859-1")
                        or str_eq_ignore_ascii_case(name, "LATIN1")
                    ):
                        return Encoding.Iso8859_1
                    if (
                        str_eq_ignore_ascii_case(name, "ISO8859-15")
                        or str_eq_ignore_ascii_case(name, "ISO-8859-15")
                        or str_eq_ignore_ascii_case(name, "ISO_8859-15")
                        or str_eq_ignore_ascii_case(name, "LATIN9")
                    ):
                        return Encoding.Iso8859_15
                    return Encoding.Other
        pos = e + 1
    return Encoding.Utf8


def _push_cp(mut outb: List[UInt8], cp: UInt32):
    if cp < 0x80:
        outb.append(UInt8(cp))
    elif cp < 0x800:
        outb.append(UInt8(0xC0 | (cp >> 6)))
        outb.append(UInt8(0x80 | (cp & 0x3F)))
    elif cp < 0x10000:
        outb.append(UInt8(0xE0 | (cp >> 12)))
        outb.append(UInt8(0x80 | ((cp >> 6) & 0x3F)))
        outb.append(UInt8(0x80 | (cp & 0x3F)))
    else:
        outb.append(UInt8(0xF0 | (cp >> 18)))
        outb.append(UInt8(0x80 | ((cp >> 12) & 0x3F)))
        outb.append(UInt8(0x80 | ((cp >> 6) & 0x3F)))
        outb.append(UInt8(0x80 | (cp & 0x3F)))


def _latin9(b: UInt8) -> UInt32:
    if b == 0xA4:
        return 0x20AC
    if b == 0xA6:
        return 0x0160
    if b == 0xA8:
        return 0x0161
    if b == 0xB4:
        return 0x017D
    if b == 0xB8:
        return 0x017E
    if b == 0xBC:
        return 0x0152
    if b == 0xBD:
        return 0x0153
    if b == 0xBE:
        return 0x0178
    return UInt32(b)


def decode_bytes(bytes: List[UInt8], enc: Encoding) -> Optional[String]:
    if enc == Encoding.Utf8 or enc == Encoding.Other:
        var off = 0
        if len(bytes) >= 3 and bytes[0] == 0xEF and bytes[1] == 0xBB and bytes[2] == 0xBF:
            off = 3
        var sp = Span(bytes)[off:]
        if not is_valid_utf8(sp):
            return None
        return String(unsafe_from_utf8=sp)
    var outb = List[UInt8](capacity=len(bytes) * 2)
    for i in range(len(bytes)):
        if enc == Encoding.Iso8859_1:
            _push_cp(outb, UInt32(bytes[i]))
        else:
            _push_cp(outb, _latin9(bytes[i]))
    return String(unsafe_from_utf8=Span(outb))
