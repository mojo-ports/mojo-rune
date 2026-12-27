# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/collate/fallback.rs, crates/rune-text-fonts/src/fonts/collate.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure locale-aware natural collation, and `compare_names`.

Ordering is a strict weak order from two deterministic token streams per input (primary: digit
runs by value, Latin letters folded to base weights with language tailorings, fullwidth ASCII
folded to halfwidth, combining marks composed or skipped; secondary: forward accent comparison).
Callers break remaining ties with a code point comparison, giving a total order.

Deviation: upstream's `compare_names` asks the platform collator first (CoreFoundation on macOS,
`CompareStringEx` on Windows, `Intl.Collator` on the web, `libicui18n` / `strcoll_l` on Unix) and
uses this collator when none is available. Those are calls into OS libraries and are not ported;
`compare_names` here is always this collator. The streams are materialized into lists (upstream
iterates lazily with fixed buffers); the order is the same. Unix-only helpers
(`bcp47_to_icu_id`, `parse_posix_lang`, `posix_locale_candidates`, `push_lowercase`) are pure and
ported for their tests."""
from rune_text_fonts.collate_latin import (
    LANG_TURKISH,
    LM_NONE,
    LM_PAIR,
    LM_SINGLE,
    compose_latin,
    lang_from_tag,
    map_latin,
    mark_rank,
)

comptime T_CONTROL = 0
comptime T_PUNCT = 1
comptime T_NUMBER = 2
comptime T_LATIN = 3
comptime T_OTHER = 4


def cmp_int(a: Int, b: Int) -> Int:
    return -1 if a < b else (1 if a > b else 0)


def _decode(s: String) -> List[UInt32]:
    var out = List[UInt32]()
    for cp in s.codepoints():
        out.append(UInt32(Int(cp)))
    return out^


def _is_control(c: UInt32) -> Bool:
    return c < 0x20 or (c >= 0x7F and c <= 0x9F)


def _is_whitespace(c: UInt32) -> Bool:
    if c <= 0x20:
        return c == 0x20 or (c >= 9 and c <= 13)
    if c < 0x85:
        return False
    return (
        c == 0x85
        or c == 0xA0
        or c == 0x1680
        or (c >= 0x2000 and c <= 0x200A)
        or c == 0x2028
        or c == 0x2029
        or c == 0x202F
        or c == 0x205F
        or c == 0x3000
    )


def _is_ascii_punct(c: UInt32) -> Bool:
    return (c >= 33 and c <= 47) or (c >= 58 and c <= 64) or (c >= 91 and c <= 96) or (c >= 123 and c <= 126)


def _is_combining(c: UInt32) -> Bool:
    return c >= 0x300 and c <= 0x36F


def _is_ascii_alpha(c: UInt32) -> Bool:
    return (c >= 0x41 and c <= 0x5A) or (c >= 0x61 and c <= 0x7A)


def _fold_fullwidth(c: UInt32) -> UInt32:
    if c == 0x3000:
        return 0x20
    if c >= 0xFF01 and c <= 0xFF5E:
        return c - 0xFEE0
    return c


def _lowercase(c: UInt32) -> List[UInt32]:
    """`char::to_lowercase`."""
    var out = List[UInt32]()
    if c < 0x80:
        out.append(c + 32 if (c >= 0x41 and c <= 0x5A) else c)
        return out^
    if c == 0x130:
        out.append(0x69)
        out.append(0x307)
        return out^
    var s = String(chr(Int(c))).lower()
    for cp in s.codepoints():
        out.append(UInt32(Int(cp)))
    return out^


def cmp_digits(a: String, b: String) -> Int:
    """Two non-empty ASCII digit runs by numeric value, ignoring leading zeros."""
    var ba = a.as_bytes()
    var bb = b.as_bytes()
    var i = 0
    while i < len(ba) and ba[i] == 48:
        i += 1
    var j = 0
    while j < len(bb) and bb[j] == 48:
        j += 1
    var la = len(ba) - i
    var lb = len(bb) - j
    if la != lb:
        return -1 if la < lb else 1
    for k in range(la):
        if ba[i + k] != bb[j + k]:
            return -1 if ba[i + k] < bb[j + k] else 1
    return 0


struct _Cursor(Copyable):
    var cps: List[UInt32]
    var pos: Int

    def __init__(out self, var cps: List[UInt32]):
        self.cps = cps^
        self.pos = 0

    def next_composed(mut self) -> Optional[UInt32]:
        """Next scalar, folding fullwidth ASCII and composing an ASCII base with a following mark."""
        if self.pos >= len(self.cps):
            return None
        var c = _fold_fullwidth(self.cps[self.pos])
        self.pos += 1
        if _is_ascii_alpha(c) and self.pos < len(self.cps) and _is_combining(self.cps[self.pos]):
            var composed = compose_latin(c, self.cps[self.pos])
            if composed:
                self.pos += 1
                return composed
        return Optional[UInt32](c)

    def at_digit(self) -> Bool:
        return self.pos < len(self.cps) and self.cps[self.pos] >= 48 and self.cps[self.pos] <= 57


struct _Tok(Copyable):
    var rank: Int
    var val: Int
    var digits: String

    def __init__(out self, rank: Int, val: Int, digits: String = ""):
        self.rank = rank
        self.val = val
        self.digits = digits


def _cmp_tok(a: _Tok, b: _Tok) -> Int:
    if a.rank != b.rank:
        return -1 if a.rank < b.rank else 1
    if a.rank == T_NUMBER:
        return cmp_digits(a.digits, b.digits)
    return cmp_int(a.val, b.val)


def _primary(s: String, lang: Int) -> List[_Tok]:
    var cur = _Cursor(_decode(s))
    var out = List[_Tok]()
    while cur.pos < len(cur.cps):
        if cur.at_digit():
            var digits = String()
            while cur.at_digit():
                digits += chr(Int(cur.cps[cur.pos]))
                cur.pos += 1
            out.append(_Tok(T_NUMBER, 0, digits))
            continue
        var cc = cur.next_composed()
        if not cc:
            break
        var c = cc.value()
        if _is_combining(c):
            continue
        var m = map_latin(c, lang)
        if m.kind == LM_SINGLE:
            out.append(_Tok(T_LATIN, m.p1))
        elif m.kind == LM_PAIR:
            out.append(_Tok(T_LATIN, m.p1))
            out.append(_Tok(T_LATIN, m.p2))
        else:
            if _is_control(c):
                out.append(_Tok(T_CONTROL, Int(c)))
            elif _is_whitespace(c) or _is_ascii_punct(c):
                out.append(_Tok(T_PUNCT, Int(c)))
            else:
                for lc in _lowercase(c):
                    out.append(_Tok(T_OTHER, Int(lc)))
    return out^


def _secondary(s: String, lang: Int) -> List[Int]:
    var cur = _Cursor(_decode(s))
    var out = List[Int]()
    while cur.pos < len(cur.cps):
        if cur.at_digit():
            while cur.at_digit():
                cur.pos += 1
            out.append(0)
            continue
        var cc = cur.next_composed()
        if not cc:
            break
        var c = cc.value()
        if _is_combining(c):
            out.append(mark_rank(c))
            continue
        var m = map_latin(c, lang)
        if m.kind == LM_SINGLE:
            out.append(0)
            if m.sec != 0:
                out.append(m.sec)
        elif m.kind == LM_PAIR:
            out.append(0)
            out.append(0)
            if m.sec != 0:
                out.append(m.sec)
        else:
            if _is_control(c) or _is_whitespace(c) or _is_ascii_punct(c):
                out.append(0)
            else:
                for _ in _lowercase(c):
                    out.append(0)
    return out^


def compare(a: String, b: String, tag: Optional[String]) -> Int:
    """`-1`, `0` or `1`: `a` against `b`, case, width, leading zeros and NFC/NFD aside."""
    var lang = lang_from_tag(tag)
    var pa = _primary(a, lang)
    var pb = _primary(b, lang)
    var n = min(len(pa), len(pb))
    for i in range(n):
        var c = _cmp_tok(pa[i], pb[i])
        if c != 0:
            return c
    if len(pa) != len(pb):
        return -1 if len(pa) < len(pb) else 1
    var sa = _secondary(a, lang)
    var sb = _secondary(b, lang)
    n = min(len(sa), len(sb))
    for i in range(n):
        if sa[i] != sb[i]:
            return -1 if sa[i] < sb[i] else 1
    return cmp_int(len(sa), len(sb))


def cmp_str(a: String, b: String) -> Int:
    """Bytewise `str::cmp`."""
    var ba = a.as_bytes()
    var bb = b.as_bytes()
    var n = min(len(ba), len(bb))
    for i in range(n):
        if ba[i] != bb[i]:
            return -1 if ba[i] < bb[i] else 1
    return cmp_int(len(ba), len(bb))


def compare_names(a: String, b: String, tag: Optional[String]) -> Int:
    """`a` against `b` as names sort for a person in the interface language `tag`
    (`language::chosen_tag`); names the collator calls equal fall back to code points."""
    var c = compare(a, b, tag)
    if c != 0:
        return c
    return cmp_str(a, b)


def uses_turkish_case(tag: Optional[String]) -> Bool:
    return lang_from_tag(tag) == LANG_TURKISH


def push_lowercase(s: String, turkish: Bool, mut out: List[UInt8]):
    """The locale-aware lowercase UTF-8 encoding of `s`, appended to `out`."""
    var cps = _decode(s)
    var i = 0
    while i < len(cps):
        var c = cps[i]
        i += 1
        if turkish:
            if c == 0x49 and i < len(cps) and cps[i] == 0x307:
                i += 1
                out.append(UInt8(ord("i")))
                continue
            if c == 0x49:
                for b in String(chr(0x131)).as_bytes():
                    out.append(b)
                continue
            if c == 0x130:
                out.append(UInt8(ord("i")))
                continue
        if c < 0x80:
            out.append(UInt8(c + 32 if (c >= 0x41 and c <= 0x5A) else c))
        else:
            for lc in _lowercase(c):
                for b in String(chr(Int(lc))).as_bytes():
                    out.append(b)


def bcp47_to_icu_id(tag: String) -> Optional[List[UInt8]]:
    """A NUL-terminated ICU locale id (`en-US` becomes `en_US\0`); `None` for unsupported bytes."""
    var tb = tag.as_bytes()
    if len(tb) == 0:
        return None
    var out = List[UInt8]()
    for b in tb:
        var ok = (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122) or b == 45 or b == 95
        if not ok:
            return None
        out.append(95 if b == 45 else b)
    out.append(0)
    return Optional[List[UInt8]](out^)


def _split_first(s: String, seps: List[UInt8]) -> String:
    var out = List[UInt8]()
    for b in s.as_bytes():
        var is_sep = False
        for sp in seps:
            if sp == b:
                is_sep = True
        if is_sep:
            break
        out.append(b)
    return String(unsafe_from_utf8=out)


def parse_posix_lang(value: String) -> Optional[String]:
    """A BCP 47-like language subtag from a POSIX locale variable; `None` for empty, `C`, `POSIX`."""
    var trimmed = String(value.strip())
    if len(trimmed.as_bytes()) == 0:
        return None
    var base = _split_first(trimmed, [UInt8(46), UInt8(64)])
    var bb = base.as_bytes()
    if len(bb) == 0:
        return None
    var lower = String()
    for b in bb:
        lower += chr(Int(b) + 32) if (b >= 65 and b <= 90) else chr(Int(b))
    if lower == "c" or lower == "posix":
        return None
    var out = String()
    for b in bb:
        var ok = (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122) or b == 95 or b == 45
        if not ok:
            return None
        out += "-" if b == 95 else chr(Int(b))
    return Optional[String](out^)


def default_region(lang: String) -> Optional[String]:
    if len(lang.as_bytes()) != 2:
        return None
    var l = String()
    for b in lang.as_bytes():
        l += chr(Int(b) + 32) if (b >= 65 and b <= 90) else chr(Int(b))
    if lang == "ar":
        return Optional[String]("EG")
    if lang == "az":
        return Optional[String]("AZ")
    if lang == "bg":
        return Optional[String]("BG")
    if lang == "bs":
        return Optional[String]("BA")
    if lang == "ca":
        return Optional[String]("ES")
    if lang == "cs":
        return Optional[String]("CZ")
    if lang == "da":
        return Optional[String]("DK")
    if lang == "de":
        return Optional[String]("DE")
    if lang == "el":
        return Optional[String]("GR")
    if lang == "en":
        return Optional[String]("US")
    if lang == "es":
        return Optional[String]("ES")
    if lang == "et":
        return Optional[String]("EE")
    if lang == "fi":
        return Optional[String]("FI")
    if lang == "fr":
        return Optional[String]("FR")
    if lang == "he":
        return Optional[String]("IL")
    if lang == "hi":
        return Optional[String]("IN")
    if lang == "hr":
        return Optional[String]("HR")
    if lang == "hu":
        return Optional[String]("HU")
    if lang == "id":
        return Optional[String]("ID")
    if lang == "is":
        return Optional[String]("IS")
    if lang == "it":
        return Optional[String]("IT")
    if lang == "ja":
        return Optional[String]("JP")
    if lang == "ko":
        return Optional[String]("KR")
    if lang == "lt":
        return Optional[String]("LT")
    if lang == "lv":
        return Optional[String]("LV")
    if lang == "nb":
        return Optional[String]("NO")
    if lang == "no":
        return Optional[String]("NO")
    if lang == "nl":
        return Optional[String]("NL")
    if lang == "nn":
        return Optional[String]("NO")
    if lang == "pl":
        return Optional[String]("PL")
    if lang == "pt":
        return Optional[String]("PT")
    if lang == "ro":
        return Optional[String]("RO")
    if lang == "ru":
        return Optional[String]("RU")
    if lang == "sk":
        return Optional[String]("SK")
    if lang == "sl":
        return Optional[String]("SI")
    if lang == "sr":
        return Optional[String]("RS")
    if lang == "sv":
        return Optional[String]("SE")
    if lang == "th":
        return Optional[String]("TH")
    if lang == "tr":
        return Optional[String]("TR")
    if lang == "uk":
        return Optional[String]("UA")
    if lang == "vi":
        return Optional[String]("VN")
    if lang == "zh":
        return Optional[String]("CN")
    return None


def _push_pair(mut out: List[List[UInt8]], raw_lang: String, reg: Optional[String]):
    for suffix in [".UTF-8", ".utf8"]:
        var bytes = List[UInt8]()
        for b in raw_lang.as_bytes():
            bytes.append(b + 32 if (b >= 65 and b <= 90) else b)
        if reg:
            bytes.append(95)
            for b in reg.value().as_bytes():
                bytes.append(b)
        for b in String(suffix).as_bytes():
            bytes.append(b)
        bytes.append(0)
        var has = False
        for e in out:
            if e == bytes:
                has = True
        if not has:
            out.append(bytes^)


def posix_locale_candidates(tag: String) -> List[List[UInt8]]:
    """Candidate NUL-terminated POSIX UTF-8 locale names for a BCP 47 tag (for `newlocale`)."""
    var out = List[List[UInt8]]()
    var parts = List[String]()
    var cur = List[UInt8]()
    for b in tag.as_bytes():
        if b == 45 or b == 95:
            if len(cur) != 0:
                parts.append(String(unsafe_from_utf8=cur))
            cur = List[UInt8]()
        else:
            cur.append(b)
    if len(cur) != 0:
        parts.append(String(unsafe_from_utf8=cur))
    if len(parts) == 0:
        return out^
    var raw_lang = parts[0]
    for b in raw_lang.as_bytes():
        if not ((b >= 65 and b <= 90) or (b >= 97 and b <= 122)):
            return out^
    var region = Optional[String]()
    for k in range(1, len(parts)):
        var p = parts[k]
        var pb = p.as_bytes()
        if len(pb) == 2 and ((pb[0] >= 65 and pb[0] <= 90) or (pb[0] >= 97 and pb[0] <= 122)) and (
            (pb[1] >= 65 and pb[1] <= 90) or (pb[1] >= 97 and pb[1] <= 122)
        ):
            var up = String()
            for b in pb:
                up += chr(Int(b) - 32) if (b >= 97 and b <= 122) else chr(Int(b))
            region = Optional[String](up^)
            break
    if region:
        _push_pair(out, raw_lang, region)
    var dr = default_region(raw_lang)
    if dr:
        if (not region) or region.value() != dr.value():
            _push_pair(out, raw_lang, dr)
    _push_pair(out, raw_lang, None)
    return out^
