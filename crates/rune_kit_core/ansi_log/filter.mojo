# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-kit-core/src/ansi_log/filter.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Structured log helpers: OSC 8 hyperlinks, severity levels, timestamp detection and bare file-path
detection. All offsets are UTF-8 byte offsets, as in the Rust original."""


@fieldwise_init
struct AnsiLink(Copyable, Movable):
    var start: Int
    var end: Int
    var uri: String


enum LogLevel(Copyable, ImplicitlyCopyable):
    case Trace
    case Debug
    case Info
    case Warn
    case Error
    case Fatal

    def rank(self) -> Int:
        """Derive order of the Rust enum: Trace < Debug < Info < Warn < Error < Fatal."""
        match self:
            case LogLevel.Trace:
                return 0
            case LogLevel.Debug:
                return 1
            case LogLevel.Info:
                return 2
            case LogLevel.Warn:
                return 3
            case LogLevel.Error:
                return 4
            case LogLevel.Fatal:
                return 5

    def text(self) -> String:
        """Rust `Display` for LogLevel."""
        match self:
            case LogLevel.Trace:
                return "TRACE"
            case LogLevel.Debug:
                return "DEBUG"
            case LogLevel.Info:
                return "INFO"
            case LogLevel.Warn:
                return "WARN"
            case LogLevel.Error:
                return "ERROR"
            case LogLevel.Fatal:
                return "FATAL"


@fieldwise_init
struct FilePathSpan(Copyable, Movable):
    var start: Int
    var end: Int
    var path: String
    var line: Optional[UInt32]
    var column: Optional[UInt32]


@fieldwise_init
struct ByteRange(Copyable, Movable):
    var start: Int
    var end: Int


enum Osc8Kind(Copyable, ImplicitlyCopyable):
    case NotOsc8
    case Close
    case Open


@fieldwise_init
struct Osc8(Copyable, Movable):
    """`NotOsc8`: not an OSC 8 sequence. `Close`: closes a link or rejects the URI. `Open`: `uri` is set."""

    var kind: Osc8Kind
    var uri: String


def _is_ws(b: UInt8) -> Bool:
    """Rust `is_ascii_whitespace`: space, tab, LF, form feed, CR."""
    return b == 32 or (b >= 9 and b <= 13 and b != 11)


def _is_digit(b: UInt8) -> Bool:
    return b >= 48 and b <= 57


def _is_alpha(b: UInt8) -> Bool:
    return (b >= 65 and b <= 90) or (b >= 97 and b <= 122)


def _is_alnum(b: UInt8) -> Bool:
    return _is_alpha(b) or _is_digit(b)


def _lower(b: UInt8) -> UInt8:
    if b >= 65 and b <= 90:
        return b + 32
    return b


def _eq_ci(s: String, lit: StringLiteral) -> Bool:
    """Rust `eq_ignore_ascii_case` against a lowercase ASCII literal."""
    var lit_str = String(lit)
    var a = s.as_bytes()
    var l = lit_str.as_bytes()
    if len(a) != len(l):
        return False
    for i in range(len(a)):
        if _lower(a[i]) != l[i]:
            return False
    return True


def _slice(s: String, start: Int, end: Int) -> String:
    return String(unsafe_from_utf8=s.as_bytes()[start:end])


def _last_index(s: String, c1: UInt8, c2: UInt8) -> Int:
    """Byte index of the last byte equal to c1 or c2, or -1."""
    var b = s.as_bytes()
    var i = len(b)
    while i > 0:
        i -= 1
        if b[i] == c1 or b[i] == c2:
            return i
    return -1


def _has_byte(s: String, c: UInt8) -> Bool:
    return _last_index(s, c, c) >= 0


def _all_alnum(s: String) -> Bool:
    var b = s.as_bytes()
    for i in range(len(b)):
        if not _is_alnum(b[i]):
            return False
    return True


def _parse_u32(s: String) -> Optional[UInt32]:
    """Rust `str::parse::<u32>`: optional leading `+`, then one or more ASCII digits that fit."""
    var b = s.as_bytes()
    var n = len(b)
    var i = 0
    if n > 0 and b[0] == 43:
        i = 1
    if i >= n:
        return None
    var v: UInt64 = 0
    for k in range(i, n):
        if not _is_digit(b[k]):
            return None
        v = v * 10 + UInt64(b[k] - 48)
        if v > 0xFFFF_FFFF:
            return None
    return UInt32(v)


def _utf8_valid[o: ImmOrigin](b: Span[UInt8, o]) -> Bool:
    """Rust `str::from_utf8` validity check."""
    var n = len(b)
    var i = 0
    while i < n:
        var c = Int(b[i])
        if c < 0x80:
            i += 1
            continue
        var need: Int
        var lo = 0x80
        var hi = 0xBF
        if c >= 0xC2 and c <= 0xDF:
            need = 1
        elif c >= 0xE0 and c <= 0xEF:
            need = 2
            if c == 0xE0:
                lo = 0xA0
            if c == 0xED:
                hi = 0x9F
        elif c >= 0xF0 and c <= 0xF4:
            need = 3
            if c == 0xF0:
                lo = 0x90
            if c == 0xF4:
                hi = 0x8F
        else:
            return False
        if i + need >= n:
            return False
        var c1 = Int(b[i + 1])
        if c1 < lo or c1 > hi:
            return False
        for k in range(2, need + 1):
            if (Int(b[i + k]) & 0xC0) != 0x80:
                return False
        i += need + 1
    return True


def parse_osc8[o: ImmOrigin](pending: Span[UInt8, o]) -> Osc8:
    """Parses an accumulated OSC payload (starting with ESC ]) as an OSC 8 hyperlink."""
    var prefix = String(chr(27)) + "]8;"
    var pb = prefix.as_bytes()
    var n = len(pending)
    if n < len(pb):
        return Osc8(Osc8Kind.NotOsc8, "")
    for k in range(len(pb)):
        if pending[k] != pb[k]:
            return Osc8(Osc8Kind.NotOsc8, "")
    var semi = -1
    for k in range(len(pb), n):
        if pending[k] == 59:
            semi = k
            break
    if semi < 0:
        return Osc8(Osc8Kind.NotOsc8, "")
    var ustart = semi + 1
    if ustart >= n:
        return Osc8(Osc8Kind.Close, "")
    var ub = pending[ustart:n]
    if not _utf8_valid(ub):
        return Osc8(Osc8Kind.Close, "")
    for k in range(ustart, n):
        if pending[k] < 0x20 or pending[k] == 0x7F:
            return Osc8(Osc8Kind.Close, "")
    var colon = -1
    for k in range(ustart, n):
        if pending[k] == 58:
            colon = k
            break
    if colon >= 0:
        var scheme = String(unsafe_from_utf8=pending[ustart:colon])
        if _eq_ci(scheme, "javascript") or _eq_ci(scheme, "data") or _eq_ci(scheme, "vbscript"):
            return Osc8(Osc8Kind.Close, "")
    return Osc8(Osc8Kind.Open, String(unsafe_from_utf8=ub))


def detect_log_level(line: String) -> Optional[LogLevel]:
    """Detects the first ASCII word-bounded log severity keyword in `line` (case-insensitive)."""
    var b = line.as_bytes()
    var n = len(b)
    var i = 0
    while i < n:
        if not _is_alpha(b[i]):
            i += 1
            continue
        var start = i
        while i < n and _is_alnum(b[i]):
            i += 1
        var prev_ok = start == 0 or (not _is_alnum(b[start - 1]) and b[start - 1] != 95)
        var next_ok = i == n or (not _is_alnum(b[i]) and b[i] != 95)
        if not prev_ok or not next_ok:
            continue
        var word = _slice(line, start, i)
        if _eq_ci(word, "trace"):
            return LogLevel.Trace
        if _eq_ci(word, "debug") or _eq_ci(word, "dbg"):
            return LogLevel.Debug
        if _eq_ci(word, "info"):
            return LogLevel.Info
        if _eq_ci(word, "warn") or _eq_ci(word, "warning"):
            return LogLevel.Warn
        if _eq_ci(word, "error") or _eq_ci(word, "err"):
            return LogLevel.Error
        if _eq_ci(word, "fatal") or _eq_ci(word, "critical") or _eq_ci(word, "panic"):
            return LogLevel.Fatal
    return None


def _digits[o: ImmOrigin](b: Span[UInt8, o], lo: Int, hi: Int) -> Bool:
    """True when b[lo:hi] is non-empty, in range, and all ASCII digits."""
    if lo >= hi or hi > len(b):
        return False
    for i in range(lo, hi):
        if not _is_digit(b[i]):
            return False
    return True


def _at[o: ImmOrigin](b: Span[UInt8, o], i: Int, c: UInt8) -> Bool:
    return i < len(b) and b[i] == c


def detect_timestamp(line: String) -> Optional[ByteRange]:
    """Detects a leading (optionally bracketed) ISO-8601 or `HH:MM:SS[.fff]` timestamp in `line`."""
    var b = line.as_bytes()
    var n = len(b)
    var start = 0
    while start < n and _is_ws(b[start]):
        start += 1
    if start == n:
        return None
    if b[start] == 91:
        start += 1
    var end = 0
    var ok = False
    if (
        n - start >= 19
        and _digits(b, start, start + 4)
        and _at(b, start + 4, 45)
        and _digits(b, start + 5, start + 7)
        and _at(b, start + 7, 45)
        and _digits(b, start + 8, start + 10)
        and (_at(b, start + 10, 84) or _at(b, start + 10, 116) or _at(b, start + 10, 32))
        and _digits(b, start + 11, start + 13)
        and _at(b, start + 13, 58)
        and _digits(b, start + 14, start + 16)
        and _at(b, start + 16, 58)
        and _digits(b, start + 17, start + 19)
    ):
        end = start + 19
        ok = True
    elif (
        n - start >= 8
        and _digits(b, start, start + 2)
        and _at(b, start + 2, 58)
        and _digits(b, start + 3, start + 5)
        and _at(b, start + 5, 58)
        and _digits(b, start + 6, start + 8)
    ):
        end = start + 8
        ok = True
    if not ok:
        return None
    if _at(b, end, 46) or _at(b, end, 44):
        var f = end + 1
        while f < n and _is_digit(b[f]):
            f += 1
        if f > end + 1:
            end = f
    if _at(b, end, 90) or _at(b, end, 122):
        end += 1
    elif (_at(b, end, 43) or _at(b, end, 45)) and _digits(b, end + 1, end + 3):
        end += 3
        if _at(b, end, 58) and _digits(b, end + 1, end + 3):
            end += 3
        elif _digits(b, end, end + 2):
            end += 2
    return ByteRange(start, end)


def _is_lead_delim(c: UInt8) -> Bool:
    """Bytes skipped before a token: ( [ { ) ] } " ' ` < > , ;"""
    return (
        c == 40 or c == 91 or c == 123 or c == 41 or c == 93 or c == 125 or c == 34
        or c == 39 or c == 96 or c == 60 or c == 62 or c == 44 or c == 59
    )


def _is_stop(c: UInt8) -> Bool:
    """Bytes ending a token: ) ] } " ' ` > , ;"""
    return c == 41 or c == 93 or c == 125 or c == 34 or c == 39 or c == 96 or c == 62 or c == 44 or c == 59


def detect_file_paths(text: String) -> List[FilePathSpan]:
    """Detects bare file paths (`dir/file.ext[:line[:col]]`) in `text`, skipping `scheme://` URLs."""
    var out = List[FilePathSpan]()
    var b = text.as_bytes()
    var n = len(b)
    var i = 0
    while i < n:
        while i < n and (_is_ws(b[i]) or _is_lead_delim(b[i])):
            i += 1
        var start = i
        while i < n and not (_is_ws(b[i]) or _is_stop(b[i])):
            i += 1
        if i == start:
            break
        var end = i
        while end > start and (b[end - 1] == 58 or b[end - 1] == 46):
            end -= 1
        var token = _slice(text, start, end)
        if "://" in token or not (_has_byte(token, 47) or _has_byte(token, 92)):
            continue
        var path_str = token
        var line = Optional[UInt32]()
        var column = Optional[UInt32]()
        var c = _last_index(path_str, 58, 58)
        if c >= 0:
            var last = _parse_u32(_slice(path_str, c + 1, path_str.byte_length()))
            if last:
                var rest = _slice(path_str, 0, c)
                var n_col = last.value()
                var c2 = _last_index(rest, 58, 58)
                var prev = Optional[UInt32]()
                if c2 >= 0:
                    prev = _parse_u32(_slice(rest, c2 + 1, rest.byte_length()))
                if c2 >= 0 and prev:
                    path_str = _slice(rest, 0, c2)
                    line = prev.value()
                    column = n_col
                else:
                    path_str = rest
                    line = n_col
        var sep = _last_index(path_str, 47, 92)
        var base = _slice(path_str, sep + 1, path_str.byte_length())
        var dot = _last_index(base, 46, 46)
        if dot > 0:
            var ext = _slice(base, dot + 1, base.byte_length())
            if ext.byte_length() > 0 and ext.byte_length() <= 16 and _all_alnum(ext):
                out.append(FilePathSpan(start, end, path_str, line, column))
    return out^
