# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src/canvas/code.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Code in diagram labels, set in the app's monospace face: backtick spans, labels that read as
code as a whole, and file paths and identifiers inside prose.

Deviations: Rust `&str` slices are byte ranges `Run(start, end)` into the label's UTF-8 bytes;
`split` returns `Tuple[String, Code]`. Rust `char::is_whitespace` is reproduced for the
Unicode spaces (`_ws_len`). Rust `char::is_alphabetic` on non-ASCII bytes is approximated as
true for any non-ASCII, non-whitespace byte (only `reads_as_code` uses it). `Code` and
`mono_size` come from `canvas/model.mojo` (the Rust `pub(crate) use super::model`).
"""
from rune_mermaid.canvas.cut import Run
from rune_mermaid.canvas.model import Code, mono_size


# --- byte classes (the Rust CODE_LUT flags, ASCII only) ---------------------------------------


def _is_alnum(c: Int) -> Bool:
    return (c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122)


def _is_upper(c: Int) -> Bool:
    return c >= 65 and c <= 90


def _is_lower(c: Int) -> Bool:
    return c >= 97 and c <= 122


def _is_punct(c: Int) -> Bool:
    """`( ) [ ] { } = < > . : _ $ * + / & | !`."""
    return (
        c == 40 or c == 41 or c == 91 or c == 93 or c == 123 or c == 125 or c == 61
        or c == 60 or c == 62 or c == 46 or c == 58 or c == 95 or c == 36 or c == 42
        or c == 43 or c == 47 or c == 38 or c == 124 or c == 33
    )


def _is_ident(c: Int) -> Bool:
    return _is_alnum(c) or c == 95 or c == 36


def _is_path(c: Int) -> Bool:
    """Alphanumerics and `. _ - / @ ~ $ *`."""
    return _is_alnum(c) or c == 46 or c == 95 or c == 45 or c == 47 or c == 64 or c == 126 or c == 36 or c == 42


# --- whitespace and UTF-8 stepping -------------------------------------------------------------


def _ws_len(b: Span[UInt8, _], i: Int, hi: Int) -> Int:
    """Byte length of the whitespace char at `i` (0 if none), as Rust `char::is_whitespace`."""
    var c = Int(b[i])
    if c == 32 or (c >= 9 and c <= 13):
        return 1
    if c < 128:
        return 0
    if c == 0xC2 and i + 1 < hi:
        var c2 = Int(b[i + 1])
        if c2 == 0x85 or c2 == 0xA0:
            return 2
    if i + 2 < hi:
        var c1 = Int(b[i + 1])
        var c2 = Int(b[i + 2])
        if c == 0xE1 and c1 == 0x9A and c2 == 0x80:
            return 3
        if c == 0xE2 and c1 == 0x80 and ((c2 >= 0x80 and c2 <= 0x8A) or c2 == 0xA8 or c2 == 0xA9 or c2 == 0xAF):
            return 3
        if c == 0xE2 and c1 == 0x81 and c2 == 0x9F:
            return 3
        if c == 0xE3 and c1 == 0x80 and c2 == 0x80:
            return 3
    return 0


def _char_len(c: Int) -> Int:
    if c < 0x80:
        return 1
    if c >= 0xF0:
        return 4
    if c >= 0xE0:
        return 3
    if c >= 0xC0:
        return 2
    return 1


def _words(b: Span[UInt8, _], lo: Int, hi: Int) -> List[Run]:
    """The non-empty whitespace-separated words in `[lo, hi)` (Rust `split_whitespace`)."""
    var out = List[Run]()
    var i = lo
    var start = -1
    while i < hi:
        var w = _ws_len(b, i, hi)
        if w > 0:
            if start >= 0:
                out.append(Run(start, i))
                start = -1
            i += w
        else:
            if start < 0:
                start = i
            i += _char_len(Int(b[i]))
    if start >= 0:
        out.append(Run(start, hi))
    return out^


def _trim_ws(b: Span[UInt8, _], lo: Int, hi: Int) -> Run:
    """`[lo, hi)` without leading or trailing whitespace (Rust `trim`)."""
    var first = -1
    var end = lo
    var i = lo
    while i < hi:
        var w = _ws_len(b, i, hi)
        if w == 0:
            if first < 0:
                first = i
            i += _char_len(Int(b[i]))
            end = i
        else:
            i += w
    if first < 0:
        return Run(lo, lo)
    return Run(first, end)


def _find_bytes(b: Span[UInt8, _], lo: Int, hi: Int, nlo: Int, nhi: Int) -> Int:
    """The first index in `[lo, hi)` where the bytes `[nlo, nhi)` occur, or -1."""
    var n = nhi - nlo
    var p = lo
    while p + n <= hi:
        var ok = True
        for k in range(n):
            if b[p + k] != b[nlo + k]:
                ok = False
                break
        if ok:
            return p
        p += 1
    return -1


def _find_byte(b: Span[UInt8, _], lo: Int, hi: Int, c: UInt8) -> Int:
    for k in range(lo, hi):
        if b[k] == c:
            return k
    return -1


def _rfind_byte(b: Span[UInt8, _], lo: Int, hi: Int, c: UInt8) -> Int:
    var k = hi - 1
    while k >= lo:
        if b[k] == c:
            return k
        k -= 1
    return -1


# --- backtick spans ----------------------------------------------------------------------------


def _first_two_ticks(b: Span[UInt8, _], lo: Int, hi: Int) -> Tuple[Int, Int]:
    """Absolute index of the next backtick pair in `[lo, hi)`: (open, close), or (-1, -1)."""
    var open = _find_byte(b, lo, hi, 96)
    if open < 0:
        return (-1, -1)
    var close = _find_byte(b, open + 1, hi, 96)
    if close < 0:
        return (-1, -1)
    return (open, close)


def _ticked(b: Span[UInt8, _], open0: Int, close0: Int) -> Tuple[List[UInt8], List[Run]]:
    """Backtick pairs taken out, and the ranges between them; an unpaired one stays as written."""
    var hi = len(b)
    var out = List[UInt8]()
    var ranges = List[Run]()
    var pos = 0
    var open = open0
    var close = close0
    while True:
        for k in range(pos, open):
            out.append(b[k])
        var start = len(out)
        for k in range(open + 1, close):
            out.append(b[k])
        if len(out) > start:
            ranges.append(Run(start, len(out)))
        pos = close + 1
        var nxt = _first_two_ticks(b, pos, hi)
        if nxt[0] < 0:
            break
        open = nxt[0]
        close = nxt[1]
    for k in range(pos, hi):
        out.append(b[k])
    return (out^, ranges^)


# --- word classes ------------------------------------------------------------------------------


def _trim_both(b: Span[UInt8, _], lo0: Int, hi0: Int) -> Run:
    """Trims `"`, `'`, `,`, `;`, `?`, `!` from both ends of `[lo0, hi0)`."""
    var lo = lo0
    var hi = hi0
    while lo < hi:
        var c = Int(b[lo])
        if c == 34 or c == 39 or c == 44 or c == 59 or c == 63 or c == 33:
            lo += 1
        else:
            break
    while hi > lo:
        var c = Int(b[hi - 1])
        if c == 34 or c == 39 or c == 44 or c == 59 or c == 63 or c == 33:
            hi -= 1
        else:
            break
    return Run(lo, hi)


def _trim_end_set(b: Span[UInt8, _], r: Run, with_comma: Bool) -> Run:
    """Trims trailing `.` and `:` (and `,` too when `with_comma`)."""
    var hi = r.end
    while hi > r.start:
        var c = Int(b[hi - 1])
        if c == 46 or c == 58 or (with_comma and c == 44):
            hi -= 1
        else:
            break
    return Run(r.start, hi)


def _trim_word(b: Span[UInt8, _], lo: Int, hi: Int) -> Run:
    """A word without the punctuation prose wraps it in (a parenthesis it doesn't close, a
    trailing comma or full stop)."""
    var r = _trim_both(b, lo, hi)
    r = _trim_end_set(b, r, False)
    if r.end > r.start:
        var first = Int(b[r.start])
        var last = Int(b[r.end - 1])
        if first == 40 or first == 91 or last == 41 or last == 93:
            var opens = 0
            var closes = 0
            for k in range(r.start, r.end):
                var c = Int(b[k])
                if c == 40 or c == 91 or c == 123:
                    opens += 1
                elif c == 41 or c == 93 or c == 125:
                    closes += 1
            while opens > closes and r.end > r.start:
                var f = Int(b[r.start])
                if f != 40 and f != 91:
                    break
                r.start += 1
                opens -= 1
            while closes > opens and r.end > r.start:
                var l = Int(b[r.end - 1])
                if l != 41 and l != 93:
                    break
                r.end -= 1
                closes -= 1
    var out = r.end
    var s = r.start
    while out > s:
        var c = Int(b[out - 1])
        if c == 44 or c == 46 or c == 58:
            out -= 1
        else:
            break
    return Run(s, out)


def _ident(b: Span[UInt8, _], lo: Int, hi: Int) -> Bool:
    if hi <= lo or (Int(b[lo]) >= 48 and Int(b[lo]) <= 57):
        return False
    for k in range(lo, hi):
        if not _is_ident(Int(b[k])):
            return False
    return True


def _camel(b: Span[UInt8, _], lo: Int, hi: Int) -> Bool:
    """`lowerCamel`: two lower-case letters, then an upper-case one followed by a lower-case one."""
    if hi - lo < 5 or not _is_lower(Int(b[lo])) or not _is_lower(Int(b[lo + 1])):
        return False
    for k in range(lo, hi - 1):
        if _is_upper(Int(b[k])) and _is_lower(Int(b[k + 1])):
            return True
    return False


def _snake(b: Span[UInt8, _], lo: Int, hi: Int) -> Bool:
    for k in range(lo, hi - 2):
        if _is_alnum(Int(b[k])) and b[k + 1] == 95 and _is_alnum(Int(b[k + 2])):
            return True
    return False


def _path(b: Span[UInt8, _], lo: Int, hi: Int) -> Bool:
    """A file name or path (`host.ts`, `packages/core/src`, `/api/users`)."""
    for k in range(lo, hi):
        if not _is_path(Int(b[k])):
            return False
    var slash = _rfind_byte(b, lo, hi, 47)
    var fs = slash + 1 if slash >= lo else lo
    var named = False
    var dot = _rfind_byte(b, fs, hi, 46)
    if dot >= fs:
        var stem_lo = fs
        var stem_hi = dot
        var d2 = _rfind_byte(b, stem_lo, stem_hi, 46)
        var stem2_lo = d2 + 1 if d2 >= stem_lo else stem_lo
        var stem2_len = stem_hi - stem2_lo
        var ext_len = hi - (dot + 1)
        var stem_ok = stem2_len >= 2 or (stem2_len >= 1 and (Int(b[stem2_lo]) == 95 or Int(b[stem2_lo]) == 46))
        var ext_ok = ext_len >= 1 and ext_len <= 6 and (_is_upper(Int(b[dot + 1])) or _is_lower(Int(b[dot + 1])))
        if ext_ok:
            for k in range(dot + 1, hi):
                if not _is_alnum(Int(b[k])):
                    ext_ok = False
                    break
        named = stem_ok and ext_ok
    var slashes = 0
    for k in range(lo, hi):
        if b[k] == 47:
            slashes += 1
    var first = Int(b[lo])
    var rooted = first == 47 or first == 126 or first == 64
    if hi - lo >= 2 and first == 46 and b[lo + 1] == 47:
        rooted = True
    if hi - lo >= 3 and first == 46 and b[lo + 1] == 46 and b[lo + 2] == 47:
        rooted = True
    return named or (slashes >= 2 and not _has_double_slash(b, lo, hi)) or (rooted and slashes >= 1 and hi - lo > 2)


def _has_double_slash(b: Span[UInt8, _], lo: Int, hi: Int) -> Bool:
    for k in range(lo, hi - 1):
        if b[k] == 47 and b[k + 1] == 47:
            return True
    return False


def _code_word(b: Span[UInt8, _], lo: Int, hi: Int) -> Bool:
    """A file name or path, an identifier (`unavailableLayer`, `is_water`, `Self::new`) or a
    call (`fetch()`)."""
    if hi - lo < 2:
        return False
    var has_alpha = False
    for k in range(lo, hi):
        if _is_upper(Int(b[k])) or _is_lower(Int(b[k])):
            has_alpha = True
            break
    if not has_alpha:
        return False
    if hi - lo > 2 and b[hi - 2] == 40 and b[hi - 1] == 41:
        return _ident(b, lo, hi - 2)
    if _has_colons(b, lo, hi):
        return _all_parts_ident(b, lo, hi)
    if _path(b, lo, hi):
        return True
    return _ident(b, lo, hi) and (_camel(b, lo, hi) or _snake(b, lo, hi))


def _has_colons(b: Span[UInt8, _], lo: Int, hi: Int) -> Bool:
    for k in range(lo, hi - 1):
        if b[k] == 58 and b[k + 1] == 58:
            return True
    return False


def _all_parts_ident(b: Span[UInt8, _], lo: Int, hi: Int) -> Bool:
    """Rust `w.split("::").all(ident)`."""
    var pos = lo
    while True:
        var at = -1
        var k = pos
        while k + 1 < hi:
            if b[k] == 58 and b[k + 1] == 58:
                at = k
                break
            k += 1
        var end = at if at >= 0 else hi
        if not _ident(b, pos, end):
            return False
        if at < 0:
            return True
        pos = at + 2


def _has_mark(b: Span[UInt8, _], lo: Int, hi: Int) -> Bool:
    """A call (`name(`), an arrow, an assignment, a spread, an index or a type's brackets."""
    var prev2 = 0
    var prev1 = 0
    for k in range(lo, hi):
        var cur = Int(b[k])
        var hit = False
        if cur == 40:
            hit = _is_ident(prev1)
        elif cur == 62:
            hit = prev1 == 61
        elif cur == 32:
            hit = prev1 == 123 or (prev2 == 32 and prev1 == 61)
        elif cur == 46:
            hit = prev2 == 46 and prev1 == 46
        elif cur == 93:
            hit = prev1 == 91
        elif cur == 58:
            hit = prev1 == 58
        if hit:
            return True
        prev2 = prev1
        prev1 = cur
    return False


def _reads_as_code(b: Span[UInt8, _], lo: Int, hi: Int) -> Bool:
    """Whether the whole of `[lo, hi)` reads as code: it has a mark only code has, and more than
    half its words carry code punctuation."""
    var t = _trim_ws(b, lo, hi)
    if t.end <= t.start:
        return False
    var words = _words(b, t.start, t.end)
    var codeish = 0
    for w in words:
        for k in range(w.start, w.end):
            if _is_punct(Int(b[k])):
                codeish += 1
                break
    if len(words) == 1:
        var core = _trim_word(b, t.start, t.end)
        if _code_word(b, core.start, core.end):
            return True
        var alpha = False
        for k in range(t.start, t.end):
            var c = Int(b[k])
            if _is_upper(c) or _is_lower(c) or c >= 128:
                alpha = True
                break
        return _has_mark(b, t.start, t.end) and alpha
    return _has_mark(b, t.start, t.end) and codeish * 2 > len(words)


def _code_words(b: Span[UInt8, _], lo: Int, hi: Int) -> List[Run]:
    """The words of prose that are code on their own: file paths and identifiers."""
    var out = List[Run]()
    for word in _words(b, lo, hi):
        var core = _trim_word(b, word.start, word.end)
        if core.end <= core.start or not _code_word(b, core.start, core.end):
            continue
        var at = _find_bytes(b, word.start, word.end, core.start, core.end)
        var off = at if at >= 0 else word.start
        out.append(Run(off, off + (core.end - core.start)))
    return out^


# --- the public API ----------------------------------------------------------------------------


def split(s: String) -> Tuple[String, Code]:
    """`s` without the backticks that mark its code spans, and where its code is."""
    var b = s.as_bytes()
    var n = len(b)
    var pair = _first_two_ticks(b, 0, n)
    if pair[0] >= 0:
        var ticked = _ticked(b, pair[0], pair[1])
        if len(ticked[1]) > 0:
            var whole = len(ticked[1]) == 1 and ticked[1][0].start == 0 and ticked[1][0].end == len(ticked[0])
            return (String(unsafe_from_utf8=Span(ticked[0])), Code(ticked[1].copy(), whole))
    if _reads_as_code(b, 0, n):
        var ranges = List[Run]()
        ranges.append(Run(0, n))
        return (s, Code(ranges^, n > 0))
    var ranges = _code_words(b, 0, n)
    var whole = len(ranges) == 1 and ranges[0].start == 0 and ranges[0].end == n
    return (s, Code(ranges^, whole))


def reads_as_code(s: String) -> Bool:
    var b = s.as_bytes()
    return _reads_as_code(b, 0, len(b))
