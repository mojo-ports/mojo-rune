# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-transfer/src/drag_out/promise/name.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Promised-file leaf name sanitizing and case-insensitive deduplication.

`sanitize_promise_name` turns a caller's name into one safe leaf: NUL, control and bidi override
characters are dropped, directory prefixes are removed, Windows-illegal characters become `_`,
Windows device names get a `_` prefix, and the result fits 255 UTF-8 bytes and 255 UTF-16 units
with the extension kept when possible. `unique_sanitized_names` adds ` (2)`, ` (3)`, ... before the
extension when names collide, compared case-insensitively.

Deviations:
- Names are handled as code points (`List[Int]`), decoded from UTF-8 with `utf8_decode_at`.
- The case-folding key for deduplication lowercases ASCII only (Rust uses full Unicode
  `to_lowercase` for non-ASCII names).
- The `is_single_normal_component` check of the Rust code is not repeated: after the separator
  and dot handling above, a name can only fail it when it is empty or all dots, and both cases
  already return the fallback.
"""

from std.collections import Set

from rune_transfer.clipboard.html import (
    is_control_cp,
    is_unicode_whitespace,
    push_utf8,
    utf8_decode_at,
)

comptime MAX_FILENAME_UNITS = 255
comptime MAX_PRESERVED_EXT_BYTES = 64
comptime FALLBACK_FILENAME = "file"


def _cps(s: String) -> List[Int]:
    """Decodes a String into its code points."""
    var b = List[UInt8]()
    b.extend(s.as_bytes())
    var out = List[Int]()
    var i = 0
    while i < len(b):
        var r = utf8_decode_at(b, i)
        out.append(r[0])
        i += r[1]
    return out^


def _str(cps: List[Int], lo: Int, hi: Int) -> String:
    """Encodes code points `[lo, hi)` as a String."""
    var b = List[UInt8]()
    for k in range(lo, hi):
        push_utf8(b, cps[k])
    return String(StringSpan(unsafe_from_utf8=b))


def _cat(a: List[Int], b: List[Int]) -> List[Int]:
    var out = List[Int]()
    out.extend(a.copy())
    out.extend(b.copy())
    return out^


def _cp_bytes(cp: Int) -> Int:
    if cp < 0x80:
        return 1
    if cp < 0x800:
        return 2
    if cp < 0x10000:
        return 3
    return 4


def _cp_units(cp: Int) -> Int:
    return 2 if cp >= 0x10000 else 1


def _bytes_len(cps: List[Int], lo: Int, hi: Int) -> Int:
    var n = 0
    for k in range(lo, hi):
        n += _cp_bytes(cps[k])
    return n


def _units_len(cps: List[Int], lo: Int, hi: Int) -> Int:
    var n = 0
    for k in range(lo, hi):
        n += _cp_units(cps[k])
    return n


def _is_bidi_control(cp: Int) -> Bool:
    return (
        cp == 0x061C
        or cp == 0x200E
        or cp == 0x200F
        or (cp >= 0x202A and cp <= 0x202E)
        or (cp >= 0x2066 and cp <= 0x2069)
    )


def _is_trim_char(cp: Int) -> Bool:
    """Rust `c.is_whitespace() || c == '.'`."""
    return is_unicode_whitespace(cp) or cp == 46


def _all_dots(cps: List[Int], lo: Int, hi: Int) -> Bool:
    for k in range(lo, hi):
        if cps[k] != 46:
            return False
    return True


def _is_windows_reserved(cps: List[Int], lo: Int, hi: Int) -> Bool:
    """Whether the stem before the first '.' (trailing whitespace ignored) is a reserved device
    name, compared case-insensitively. Covers the superscript COM and LPT forms.
    """
    var stem_hi = lo
    while stem_hi < hi and cps[stem_hi] != 46:
        stem_hi += 1
    while stem_hi > lo and is_unicode_whitespace(cps[stem_hi - 1]):
        stem_hi -= 1
    var n = stem_hi - lo
    # Superscript one, two and three are U+00B9, U+00B2, U+00B3: 2 bytes each in UTF-8, so the
    # 5-byte stems "COM\u{b9}" are 4 code points.
    if n == 4:
        var c0 = cps[lo] | 0x20
        var c1 = cps[lo + 1] | 0x20
        var c2 = cps[lo + 2] | 0x20
        var sup = cps[lo + 3]
        if (
            c0 == 0x63
            and c1 == 0x6F
            and c2 == 0x6D
            and (sup == 0xB9 or sup == 0xB2 or sup == 0xB3)
        ):
            return True  # COM1 to COM3 written with superscripts
        if (
            c0 == 0x6C
            and c1 == 0x70
            and c2 == 0x74
            and (sup == 0xB9 or sup == 0xB2 or sup == 0xB3)
        ):
            return True  # LPT1 to LPT3 written with superscripts
    if n < 3 or n > 7:
        return False
    var upper = List[Int]()
    for k in range(lo, stem_hi):
        var c = cps[k]
        if c >= 0x80:
            return False
        if c >= 0x61 and c <= 0x7A:
            c -= 32
        upper.append(c)
    var s = _str(upper, 0, len(upper))
    return (
        s == "CON"
        or s == "PRN"
        or s == "AUX"
        or s == "NUL"
        or s == "CONIN$"
        or s == "CONOUT$"
        or s == "COM1"
        or s == "COM2"
        or s == "COM3"
        or s == "COM4"
        or s == "COM5"
        or s == "COM6"
        or s == "COM7"
        or s == "COM8"
        or s == "COM9"
        or s == "LPT1"
        or s == "LPT2"
        or s == "LPT3"
        or s == "LPT4"
        or s == "LPT5"
        or s == "LPT6"
        or s == "LPT7"
        or s == "LPT8"
        or s == "LPT9"
    )


def _prefix_reserved(cps: List[Int]) -> List[Int]:
    var out = List[Int]()
    out.append(95)  # '_'
    out.extend(cps.copy())
    return out^


def _truncate_prefix_count(
    cps: List[Int], lo: Int, hi: Int, max_bytes: Int, max_units: Int
) -> Int:
    """Number of leading code points of `cps[lo:hi]` that fit both limits."""
    var bytes = 0
    var units = 0
    for k in range(lo, hi):
        var cb = _cp_bytes(cps[k])
        var cu = _cp_units(cps[k])
        if bytes + cb > max_bytes or units + cu > max_units:
            return k - lo
        bytes += cb
        units += cu
    return hi - lo


def _split_stem_ext(cps: List[Int]) -> Tuple[Int, Int]:
    """Returns the split index: the stem is `cps[:i]`, the extension `cps[i:]`. `i == len(cps)`
    means no extension. The extension includes its leading '.' and must be 2 to 64 bytes.
    """
    var n = len(cps)
    var dot = n
    var k = n - 1
    while k >= 0:
        if cps[k] == 46:
            dot = k
            break
        k -= 1
    if dot < n and dot > 0:
        var ext_bytes = _bytes_len(cps, dot, n)
        if n - dot > 1 and ext_bytes <= MAX_PRESERVED_EXT_BYTES:
            return (dot, n)
    return (n, n)


def _truncate_filename(cps: List[Int], max_units: Int) -> List[Int]:
    """Rust `truncate_filename`: keep the extension when the stem can still hold something.
    """
    var total = _bytes_len(cps, 0, len(cps))
    if total <= max_units:
        return cps.copy()
    var split = _split_stem_ext(cps)
    var stem_end = split[0]
    var n = len(cps)
    var ext_bytes = _bytes_len(cps, stem_end, n)
    var ext_units = _units_len(cps, stem_end, n)
    if stem_end < n and ext_bytes < max_units and ext_units < max_units:
        var keep = _truncate_prefix_count(
            cps, 0, stem_end, max_units - ext_bytes, max_units - ext_units
        )
        if keep > 0:
            return _cat(_slice(cps, 0, keep), _slice(cps, stem_end, n))
    var keep_all = _truncate_prefix_count(cps, 0, n, max_units, max_units)
    return _slice(cps, 0, keep_all)


def _slice(cps: List[Int], lo: Int, hi: Int) -> List[Int]:
    var out = List[Int]()
    for k in range(lo, hi):
        out.append(cps[k])
    return out^


def _trim_end(cps: List[Int]) -> Int:
    """Length after trimming trailing whitespace and dots."""
    var end = len(cps)
    while end > 0 and _is_trim_char(cps[end - 1]):
        end -= 1
    return end


def _finish(cps: List[Int]) -> Optional[List[Int]]:
    """Trims the end of a truncated name. Returns None when nothing valid remains.
    """
    var end = _trim_end(cps)
    if end == 0 or _all_dots(cps, 0, end):
        return None
    return _slice(cps, 0, end)


def sanitize_promise_name(raw: String) -> String:
    """Sanitizes a caller-provided promised filename into a single safe leaf filename.
    """
    var stripped = List[Int]()
    for cp in _cps(raw):
        if not is_control_cp(cp) and not _is_bidi_control(cp):
            stripped.append(cp)
    # Drop trailing separators, then keep what follows the last '/' or '\'.
    var end = len(stripped)
    while end > 0 and (stripped[end - 1] == 47 or stripped[end - 1] == 92):
        end -= 1
    var start = 0
    for k in range(end):
        if stripped[k] == 47 or stripped[k] == 92:
            start = k + 1
    # Replace Windows-illegal characters: < > : " | ? *
    var leaf = List[Int]()
    for k in range(start, end):
        var c = stripped[k]
        if (
            c == 60
            or c == 62
            or c == 58
            or c == 34
            or c == 124
            or c == 63
            or c == 42
        ):
            leaf.append(95)
        else:
            leaf.append(c)
    # Trim leading whitespace and trailing whitespace or dots.
    var lo = 0
    while lo < len(leaf) and is_unicode_whitespace(leaf[lo]):
        lo += 1
    var hi = len(leaf)
    while hi > lo and _is_trim_char(leaf[hi - 1]):
        hi -= 1
    if hi == lo or _all_dots(leaf, lo, hi):
        return String(FALLBACK_FILENAME)
    var trimmed = _slice(leaf, lo, hi)
    if _is_windows_reserved(trimmed, 0, len(trimmed)):
        trimmed = _prefix_reserved(trimmed)
    var name = _truncate_filename(trimmed, MAX_FILENAME_UNITS)
    var fin = _finish(name)
    if not fin:
        return String(FALLBACK_FILENAME)
    var final = fin.value().copy()
    if _is_windows_reserved(final, 0, len(final)):
        var guarded = _truncate_filename(
            _prefix_reserved(final), MAX_FILENAME_UNITS
        )
        var fin2 = _finish(guarded)
        if not fin2:
            return String(FALLBACK_FILENAME)
        final = fin2.value().copy()
    return _str(final, 0, len(final))


def _lower_key(s: String) -> String:
    """Unicode lowercase key for case-insensitive comparison."""
    return s.lower()


def _format_with_suffix(
    stem: List[Int], suffix: String, ext: List[Int]
) -> List[Int]:
    var suffix_cps = _cps(suffix)
    var tail_bytes = _bytes_len(suffix_cps, 0, len(suffix_cps)) + _bytes_len(
        ext, 0, len(ext)
    )
    var tail_units = _units_len(suffix_cps, 0, len(suffix_cps)) + _units_len(
        ext, 0, len(ext)
    )
    var avail_bytes = (
        MAX_FILENAME_UNITS - tail_bytes if MAX_FILENAME_UNITS
        > tail_bytes else 0
    )
    var avail_units = (
        MAX_FILENAME_UNITS - tail_units if MAX_FILENAME_UNITS
        > tail_units else 0
    )
    var keep = _truncate_prefix_count(
        stem, 0, len(stem), avail_bytes, avail_units
    )
    var out = _slice(stem, 0, keep)
    out.extend(suffix_cps.copy())
    out.extend(ext.copy())
    return out^


def unique_sanitized_names(names: List[String]) -> List[String]:
    """Collision-free leaf names in input order. A repeat gets ` (2)`, ` (3)`, ... before its
    extension, compared case-insensitively, and each name stays within 255 bytes and units.
    """
    var seen = Set[String]()
    var out = List[String]()
    for base in names:
        var key = _lower_key(base)
        if key not in seen:
            seen.add(key)
            out.append(base)
            continue
        var cps = _cps(base)
        var split = _split_stem_ext(cps)
        var stem = _slice(cps, 0, split[0])
        var ext = _slice(cps, split[0], len(cps))
        var n = 2
        while True:
            var cand_cps = _format_with_suffix(
                stem, " (" + String(n) + ")", ext
            )
            var candidate = _str(cand_cps, 0, len(cand_cps))
            var ckey = _lower_key(candidate)
            if ckey not in seen:
                seen.add(ckey)
                out.append(candidate)
                break
            n += 1
    return out^
