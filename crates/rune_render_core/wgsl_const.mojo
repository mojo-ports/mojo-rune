# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-render-core/src/wgsl_const.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure inline WGSL `const <NAME>: &str = r#*"..."#*;` extraction (shared by build.rs and tests in Rust).

Port notes (part 107.3):
- Works on the UTF-8 bytes of the source. Rust `str::trim` / `trim_start` use Unicode White_Space; this
  port uses the ASCII whitespace set (space, tab, LF, FF, CR), which is what Rust source files contain.
- `extract_const` panics in Rust; here it raises Error with the same message text.
"""


def _is_ws(c: UInt8) -> Bool:
    # ASCII whitespace: space, tab, LF, form feed, CR.
    return c == 32 or c == 9 or c == 10 or c == 12 or c == 13


def _is_alpha(c: UInt8) -> Bool:
    return (c >= 65 and c <= 90) or (c >= 97 and c <= 122)


def _is_digit(c: UInt8) -> Bool:
    return c >= 48 and c <= 57


def _is_alnum(c: UInt8) -> Bool:
    return _is_alpha(c) or _is_digit(c)


def _is_ident_char(c: UInt8) -> Bool:
    return _is_alnum(c) or c == 95  # '_'


def _to_bytes(s: String) -> List[UInt8]:
    var out = List[UInt8](capacity=s.byte_length())
    for b in s.as_bytes():
        out.append(b)
    return out^


def _sub(b: List[UInt8], start: Int, end: Int) -> List[UInt8]:
    var out = List[UInt8](capacity=end - start)
    for i in range(start, end):
        out.append(b[i])
    return out^


def _text(b: List[UInt8], start: Int, end: Int) -> String:
    return String(unsafe_from_utf8=_sub(b, start, end))


def _starts(b: List[UInt8], i: Int, pat: String) -> Bool:
    var p = pat.as_bytes()
    if i < 0 or i + len(p) > len(b):
        return False
    for k in range(len(p)):
        if b[i + k] != p[k]:
            return False
    return True


def _eq(b: List[UInt8], lit: String) -> Bool:
    return len(b) == len(lit.as_bytes()) and _starts(b, 0, lit)


def _skip_ws(b: List[UInt8], start: Int) -> Int:
    var i = start
    while i < len(b) and _is_ws(b[i]):
        i += 1
    return i


def _trim(b: List[UInt8]) -> List[UInt8]:
    var s = _skip_ws(b, 0)
    var e = len(b)
    while e > s and _is_ws(b[e - 1]):
        e -= 1
    return _sub(b, s, e)


def _is_rust_ident(s: List[UInt8]) -> Bool:
    if len(s) == 0:
        return False
    if not (_is_alpha(s[0]) or s[0] == 95):
        return False
    for i in range(1, len(s)):
        if not _is_ident_char(s[i]):
            return False
    return True


def _is_valid_vis_restriction(inner: List[UInt8]) -> Bool:
    var t = _trim(inner)
    if _eq(t, "crate") or _eq(t, "super") or _eq(t, "self"):
        return True
    if not _starts(t, 0, "in"):
        return False
    var rest = _sub(t, 2, len(t))
    var path = _sub(rest, _skip_ws(rest, 0), len(rest))
    if len(path) == len(rest) or len(path) == 0:
        return False
    # Rust: path.split("::").map(str::trim)
    var segs = List[List[UInt8]]()
    var seg_start = 0
    var k = 0
    while k < len(path):
        if k + 1 < len(path) and path[k] == 58 and path[k + 1] == 58:  # "::"
            segs.append(_trim(_sub(path, seg_start, k)))
            k += 2
            seg_start = k
        else:
            k += 1
    segs.append(_trim(_sub(path, seg_start, len(path))))
    var first = segs[0].copy()
    if not (_eq(first, "crate") or _eq(first, "self") or _eq(first, "super")):
        return False
    for j in range(1, len(segs)):
        if not _is_rust_ident(segs[j]):
            return False
    return True


def _strip_visibility_prefix(b: List[UInt8], i: Int) -> Int:
    """Validates and skips an optional Rust visibility prefix starting at `i`.

    Returns the index just after the prefix (the suffix start), or -1 when the prefix is malformed.
    """
    if not _starts(b, i, "pub"):
        return i
    var after_pub = i + 3
    var after_ws = _skip_ws(b, after_pub)
    if after_ws < len(b) and b[after_ws] == 40:  # '('
        var close = -1
        for k in range(after_ws + 1, len(b)):
            if b[k] == 41:  # ')'
                close = k
                break
        if close < 0:
            return -1
        if not _is_valid_vis_restriction(_sub(b, after_ws + 1, close)):
            return -1
        var after_paren = _skip_ws(b, close + 1)
        return after_paren if after_paren > close + 1 else -1
    return after_ws if after_ws > after_pub else -1


def _skip_raw_string(b: List[UInt8], i: Int) -> Int:
    """If a raw string literal `r#*"..."#*` starts at `i`, returns the index just after it; else -1."""
    var n = len(b)
    var prev_ok = i == 0 or not _is_ident_char(b[i - 1]) or (
        b[i - 1] == 98 and (i == 1 or not _is_ident_char(b[i - 2]))  # 'b'
    )
    if b[i] != 114 or not prev_ok:  # 'r'
        return -1
    var h = 0
    while i + 1 + h < n and b[i + 1 + h] == 35:  # '#'
        h += 1
    if i + 1 + h >= n or b[i + 1 + h] != 34:  # '"'
        return -1
    var j = i + 2 + h
    while j < n:
        if b[j] == 34 and n - (j + 1) >= h:
            var all_hash = True
            for k in range(h):
                if b[j + 1 + k] != 35:
                    all_hash = False
                    break
            if all_hash:
                return j + 1 + h
        j += 1
    return n


def extract_const(src: String, name: String) raises -> String:
    """Extracts the body of `[pub[(...)]] const <name>: &str = r#*"..."#*;` from an inline WGSL Rust module.

    Skips line and nested block comments, string literals and char literals, and rejects malformed
    visibilities. Raises Error where the Rust version panics.
    """
    var b = _to_bytes(src)
    var needle = "const " + name + ": &str = r"
    var n = len(b)
    var i = 0
    var block_depth = 0
    var at_code_start = True
    var found = -1
    while i < n:
        if block_depth > 0:
            if _starts(b, i, "/*"):
                block_depth += 1
                i += 2
            elif _starts(b, i, "*/"):
                block_depth -= 1
                i += 2
            else:
                if b[i] == 10:
                    at_code_start = True
                i += 1
            continue
        if _starts(b, i, "//"):
            while i < n and b[i] != 10:
                i += 1
            continue
        if _starts(b, i, "/*"):
            block_depth = 1
            i += 2
            continue
        if b[i] == 10:
            at_code_start = True
            i += 1
            continue
        if _is_ws(b[i]):
            i += 1
            continue
        if at_code_start:
            var k = _strip_visibility_prefix(b, i)
            if k >= 0 and _starts(b, k, needle):
                found = k + len(needle.as_bytes())
                break
            at_code_start = False
        var nxt = _skip_raw_string(b, i)
        if nxt >= 0:
            i = nxt
        elif b[i] == 34:  # '"'
            i += 1
            while i < n:
                if b[i] == 92:  # '\\'
                    i = min(i + 2, n)
                elif b[i] == 34:
                    i += 1
                    break
                else:
                    i += 1
        elif b[i] == 39:  # '\''
            if i + 1 < n and b[i + 1] == 92 and i + 3 < n and b[i + 3] == 39:
                i += 4
            elif i + 2 < n and b[i + 2] == 39:
                i += 3
            else:
                i += 1
        else:
            i += 1
    if found < 0:
        raise Error("inline WGSL source missing `const " + name + ": &str = r`")
    var hashes = 0
    while found + hashes < n and b[found + hashes] == 35:
        hashes += 1
    if found + hashes >= n or b[found + hashes] != 34:
        raise Error("inline WGSL `" + name + "` missing opening quote")
    var body_start = found + hashes + 1
    var end_pat = String('"') + String("#") * hashes + ";"
    var end_bytes = end_pat.as_bytes()
    var e = body_start
    while e + len(end_bytes) <= n:
        if _starts(b, e, end_pat):
            return _text(b, body_start, e)
        e += 1
    raise Error("inline WGSL `" + name + "` missing closing `" + end_pat + "`")
