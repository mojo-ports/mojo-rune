# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/glob.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Cross-platform POSIX-style path glob matcher supporting `*`, `?`, `[...]`, and `**`."""


def segments(path: String) -> List[String]:
    """Segments as normalize_rel folds them: no empty, no '.', '..' folded where possible."""
    var parts = List[String]()
    var bytes = path.as_bytes()
    var n = len(bytes)
    var start = 0
    var i = 0
    while i <= n:
        if i == n or bytes[i] == 47 or bytes[i] == 92:
            var seg = String(path[byte=start:i])
            start = i + 1
            if seg == "" or seg == ".":
                pass
            elif seg == "..":
                if len(parts) > 0 and parts[len(parts) - 1] != "..":
                    _ = parts.pop()
                else:
                    parts.append(seg)
            else:
                parts.append(seg)
        i += 1
    return parts^


def normalize_rel(path: String) -> String:
    """Normalizes a relative path to POSIX forward slashes without a leading './'."""
    var out = String()
    var segs = segments(path)
    for i in range(len(segs)):
        if i > 0:
            out += "/"
        out += segs[i]
    return out^


def units(s: String) -> List[Int]:
    """Unicode scalar values of s, the units the matcher compares."""
    var out = List[Int]()
    for cp in s.codepoints():
        out.append(Int(cp.to_u32()))
    return out^


def match_single_unit(ch: Int, p: List[Int], off: Int) -> Int:
    """Consumed pattern units for one text unit at p[off:], or -1 when it does not match."""
    var first = p[off]
    if first == 63:  # '?'
        return 1
    if first == 91:  # '['
        var cls = match_class(ch, p, off)
        if cls[0]:
            return cls[2] if cls[1] else -1
    return 1 if ch == first else -1


def match_class(c: Int, p: List[Int], off: Int) -> Tuple[Bool, Bool, Int]:
    """(valid, matched, consumed) for a '[...]' class at p[off:]; valid is False when unclosed."""
    var rem = len(p) - off
    if rem < 3 or p[off] != 91:
        return (False, False, 0)
    var negated = p[off + 1] == 33 or p[off + 1] == 94  # '!' or '^'
    var start = 1 if negated else 0
    start += 1
    var close = -1
    var j = off + start + 1
    while j < len(p):
        if p[j] == 93:  # ']'
            close = j
            break
        j += 1
    if close < 0:
        return (False, False, 0)
    var hit = False
    var i = off + start
    while i < close:
        if i + 2 < close and p[i + 1] == 45:  # '-'
            if c >= p[i] and c <= p[i + 2]:
                hit = True
            i += 3
        else:
            if c == p[i]:
                hit = True
            i += 1
    return (True, hit != negated, close + 1 - off)


def match_units(t: List[Int], p: List[Int]) -> Bool:
    """Matches one segment's units against a pattern's with an iterative two-pointer scan."""
    var ti = 0
    var pi = 0
    var star_p = -1
    var star_t = 0
    while ti < len(t):
        if pi < len(p) and p[pi] == 42:
            while pi < len(p) and p[pi] == 42:
                pi += 1
            if pi == len(p):
                return True
            star_p = pi
            star_t = ti
        elif pi < len(p) and match_single_unit(t[ti], p, pi) >= 0:
            pi += match_single_unit(t[ti], p, pi)
            ti += 1
        elif star_p >= 0:
            star_t += 1
            ti = star_t
            pi = star_p
        else:
            return False
    while pi < len(p) and p[pi] == 42:
        pi += 1
    return pi == len(p)


def match_segment(text: String, pattern: String) -> Bool:
    return match_units(units(text), units(pattern))


def match_segments(path: List[String], pat: List[String]) -> Bool:
    var ti = 0
    var pi = 0
    var star_p = -1
    var star_t = 0
    while ti < len(path):
        if pi < len(pat) and pat[pi] == "**":
            while pi < len(pat) and pat[pi] == "**":
                pi += 1
            if pi == len(pat):
                return True
            star_p = pi
            star_t = ti
        elif pi < len(pat) and match_segment(path[ti], pat[pi]):
            ti += 1
            pi += 1
        elif star_p >= 0:
            star_t += 1
            ti = star_t
            pi = star_p
        else:
            return False
    while pi < len(pat) and pat[pi] == "**":
        pi += 1
    return pi == len(pat)


def matches(path: String, pattern: String) -> Bool:
    """True if path matches pattern segment-wise: '*', '?', '[...]' within one segment, '**' spans zero or more."""
    return match_segments(segments(path), segments(pattern))


def matches_any(path: String, patterns: List[String]) -> Bool:
    """True if path matches any glob in patterns."""
    var path_segs = segments(path)
    for pat in patterns:
        if match_segments(path_segs, segments(pat)):
            return True
    return False
