# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/from_url/path.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Native path and `file:` URL validation for `from_url` (part 73.6), rejecting Windows UNC shares and
Win32/NT/DOS device paths.

Deviations: Mojo has no `PathBuf`, so `file_path` returns the path as a `String`. The `#[cfg(windows)]`
drive-letter rule (`file:///C:/x`) is not ported: this port targets macOS and Linux only, where the
Rust code is the unix branch and does not strip the leading slash. Error text keeps the Rust
`ImageError(...)` form. Non-ASCII bytes are handled as bytes, as in the Rust code.
"""


def _ascii(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for c in s.as_bytes():
        out.append(c)
    return out^


def _is_sep(c: UInt8) -> Bool:
    return c == 47 or c == 92  # '/' and '\\'


def _lower(c: UInt8) -> UInt8:
    if c >= 65 and c <= 90:
        return c + 32
    return c


def _stem_is(b: List[UInt8], start: Int, length: Int, word: String) -> Bool:
    """ASCII case-insensitive equality of `b[start:start+length]` with `word` (lowercase)."""
    var w = word.as_bytes()
    if length != len(w):
        return False
    for i in range(length):
        if _lower(b[start + i]) != w[i]:
            return False
    return True


def _segment_is_reserved(b: List[UInt8], start: Int, end: Int) -> Bool:
    """One path segment: its stem (text before the first '.') is a reserved DOS device name."""
    var stem_end = start
    while stem_end < end and b[stem_end] != 46:  # '.'
        stem_end += 1
    var stem_len = stem_end - start
    if _stem_is(b, start, stem_len, "con") or _stem_is(b, start, stem_len, "prn"):
        return True
    if _stem_is(b, start, stem_len, "aux") or _stem_is(b, start, stem_len, "nul"):
        return True
    if stem_len == 4 and b[start + 3] >= 49 and b[start + 3] <= 57:  # '1'..'9'
        if _stem_is(b, start, 3, "com") or _stem_is(b, start, 3, "lpt"):
            return True
    return False


def is_unc_or_device_path(path: String) -> Bool:
    """True for Windows UNC network paths (`\\\\host\\share`, `//host/share`, mixed `/\\`, `\\/`),
    Win32/NT device paths (`\\\\.\\...`, `\\\\?\\...`, `\\??\\...`), or reserved DOS device segments
    (`CON`, `PRN`, `AUX`, `NUL`, `COM1`-`COM9`, `LPT1`-`LPT9`)."""
    var b = _ascii(path)
    var n = len(b)
    if n >= 2 and _is_sep(b[0]) and _is_sep(b[1]):
        return True
    if n >= 4 and _is_sep(b[0]) and b[1] == 63 and b[2] == 63 and _is_sep(b[3]):
        return True
    var start = 0
    for i in range(n + 1):
        if i == n or _is_sep(b[i]):
            if _segment_is_reserved(b, start, i):
                return True
            start = i + 1
    return False


def _hex_value(c: UInt8) -> Int:
    if c >= 48 and c <= 57:
        return Int(c) - 48
    var l = Int(_lower(c))
    if l >= 97 and l <= 102:
        return l - 97 + 10
    return -1


def _percent_decode(b: List[UInt8], start: Int) -> Optional[String]:
    """Rust `percent_decode`: `%XX` pairs decoded, the result must be valid UTF-8."""
    var out = List[UInt8]()
    var i = start
    var n = len(b)
    while i < n:
        if b[i] != 37:  # '%'
            out.append(b[i])
            i += 1
            continue
        if i + 2 >= n:
            return Optional[String]()
        var hi = _hex_value(b[i + 1])
        var lo = _hex_value(b[i + 2])
        if hi < 0 or lo < 0:
            return Optional[String]()
        out.append(UInt8(hi * 16 + lo))
        i += 3
    try:
        return Optional[String](String(from_utf8=out))
    except:
        return Optional[String]()


def file_path(url: String) raises -> String:
    """The file a native `url` names: a path with no scheme, or a `file:` URL.

    Rejects Windows UNC network shares and device paths both bare and in `file:` URLs. Any other
    scheme raises (on native targets the bytes are fetched and passed to `ImageCache::load`)."""
    var ub = _ascii(url)
    var n = len(ub)
    var colon = -1
    for i in range(n):
        if ub[i] == 58:  # ':'
            colon = i
            break
    # A one-letter "scheme" is a Windows drive, so the scheme must be longer than one byte.
    var has_scheme = colon > 1 and ((ub[0] >= 65 and ub[0] <= 90) or (ub[0] >= 97 and ub[0] <= 122))
    if has_scheme:
        for i in range(colon):
            var c = ub[i]
            var ok = (c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122)
            ok = ok or c == 43 or c == 45 or c == 46  # '+', '-', '.'
            if not ok:
                has_scheme = False
                break
    if not has_scheme:
        if is_unc_or_device_path(url):
            raise Error("ImageError(\"" + url + ": UNC and device paths are disallowed\")")
        return url

    var unsupported = Error(
        "ImageError(\"" + url + ": only web fetches URLs; on native fetch the bytes and call ImageCache::load\")"
    )
    if not _stem_is(ub, 0, colon, "file"):
        raise unsupported^
    var p = colon + 1
    if p + 2 <= n and ub[p] == 47 and ub[p + 1] == 47:  # "//"
        p += 2
        if p + 10 <= n and _stem_is(ub, p, 9, "localhost") and ub[p + 9] == 47:
            p += 9
    if p >= n or ub[p] != 47:
        raise unsupported^
    var decoded = _percent_decode(ub, p)
    if not decoded:
        raise Error("ImageError(\"" + url + ": not a valid file URL\")")
    var path = decoded.value()
    if is_unc_or_device_path(path):
        raise Error("ImageError(\"" + url + ": UNC and device paths are disallowed\")")
    return path
