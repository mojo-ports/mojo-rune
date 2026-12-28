# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src/chart/date.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Calendar arithmetic for gantt charts, with no time zones: times are milliseconds from
1970-01-01 00:00. Dates read with a dayjs-style `dateFormat` and print with a d3-style
`axisFormat`.

Deviations: Rust `u32`/`i64` calendar fields are `Int`. Rust `div_euclid`/`rem_euclid` are the
floor `//` and `%` of Mojo `Int` (the divisors used here are positive). Rust `&str` slices are
byte ranges over `List[UInt8]`; the dayjs and d3 scanners work on bytes, which gives the same
output because every format token and separator is ASCII. Rust `enum Span` and `enum Step` are
structs with a kind tag. Rust `Option` is `Optional`. Rust tuples of fields are `Fields`.
"""
from std.math import ceil, floor, isfinite, trunc
from rune_mermaid.syntax import (
    _bytes,
    _is_digit,
    _lower,
    _str,
    _sub,
    _utf8_len,
    parse_f64,
    push_i64_padded,
    trim_ws,
)

comptime SEC: Float64 = 1000.0
comptime MIN: Float64 = 60.0 * SEC
comptime HOUR: Float64 = 60.0 * MIN
comptime DAY: Float64 = 24.0 * HOUR


# --- calendar -------------------------------------------------------------------------------------


def days_from_civil(y: Int, m: Int, d: Int) -> Int:
    """Days from 1970-01-01 to `y-m-d` (proleptic Gregorian)."""
    var yy = (y - 1) if m <= 2 else y
    var era = yy // 400
    var yoe = yy - era * 400
    var mp = (m + 9) % 12
    var doy = (153 * mp + 2) // 5 + d - 1
    var doe = yoe * 365 + yoe // 4 - yoe // 100 + doy
    return era * 146097 + doe - 719468


def civil_from_days(z: Int) -> Tuple[Int, Int, Int]:
    """`(year, month, day)` of a day number from `days_from_civil`."""
    var zz = z + 719468
    var era = zz // 146097
    var doe = zz - era * 146097
    var yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365
    var doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
    var mp = (5 * doy + 2) // 153
    var d = doy - (153 * mp + 2) // 5 + 1
    var m = (mp + 3) if mp < 10 else (mp - 9)
    var y = yoe + era * 400 + (1 if m <= 2 else 0)
    return (y, m, d)


def days_in_month(y: Int, m: Int) -> Int:
    if m == 2:
        if (y % 4 == 0 and y % 100 != 0) or y % 400 == 0:
            return 29
        return 28
    if m == 4 or m == 6 or m == 9 or m == 11:
        return 30
    return 31


@fieldwise_init
struct Fields(Copyable, Movable):
    """A time's calendar fields. `wd` is 0 for Sunday."""

    var y: Int
    var mo: Int
    var d: Int
    var h: Int
    var mi: Int
    var s: Int
    var ms: Int
    var wd: Int


def fields(t: Float64) -> Fields:
    var day = Int(floor(t / DAY))
    var rest = Int(max(t - Float64(day) * DAY, 0.0))
    if rest >= 86400000:
        day += 1
        rest = 0
    var c = civil_from_days(day)
    return Fields(
        c[0],
        c[1],
        c[2],
        rest // 3600000,
        (rest // 60000) % 60,
        (rest // 1000) % 60,
        rest % 1000,
        (day + 4) % 7,
    )


def civil_ms(y: Int, mo: Int, d: Int, h: Int, mi: Int, s: Int, ms: Int) -> Float64:
    return (
        Float64(days_from_civil(y, mo, d)) * DAY
        + Float64(h) * HOUR
        + Float64(mi) * MIN
        + Float64(s) * SEC
        + Float64(ms)
    )


def at(y: Int, mo: Int, d: Int, h: Int, mi: Int, s: Int, ms: Int) -> Optional[Float64]:
    var ok = (
        mo >= 1
        and mo <= 12
        and d >= 1
        and d <= days_in_month(y, mo)
        and h < 24
        and mi < 60
        and s < 60
        and y >= -9999
        and y <= 9999
    )
    if not ok:
        return None
    return civil_ms(y, mo, d, h, mi, s, ms)


def add_months(t: Float64, n: Int) -> Float64:
    """`t` moved by `n` calendar months, keeping its day where the month has it."""
    var f = fields(t)
    var m0 = f.y * 12 + f.mo - 1 + n
    var y = m0 // 12
    var mo = m0 % 12 + 1
    var d = min(f.d, days_in_month(y, mo))
    return civil_ms(y, mo, d, f.h, f.mi, f.s, f.ms)


def _month_names() -> List[String]:
    var names = List[String]()
    names.append("January")
    names.append("February")
    names.append("March")
    names.append("April")
    names.append("May")
    names.append("June")
    names.append("July")
    names.append("August")
    names.append("September")
    names.append("October")
    names.append("November")
    names.append("December")
    return names^


def _day_names() -> List[String]:
    var names = List[String]()
    names.append("Sunday")
    names.append("Monday")
    names.append("Tuesday")
    names.append("Wednesday")
    names.append("Thursday")
    names.append("Friday")
    names.append("Saturday")
    return names^


# --- reading dates --------------------------------------------------------------------------------


def _tokens() -> List[String]:
    """dayjs tokens, longest first within each letter run (order matters)."""
    var toks = List[String]()
    toks.append("YYYY")
    toks.append("MMMM")
    toks.append("MMM")
    toks.append("SSS")
    toks.append("YY")
    toks.append("MM")
    toks.append("DD")
    toks.append("HH")
    toks.append("hh")
    toks.append("mm")
    toks.append("ss")
    toks.append("Do")
    toks.append("M")
    toks.append("D")
    toks.append("H")
    toks.append("h")
    toks.append("m")
    toks.append("s")
    toks.append("A")
    toks.append("a")
    return toks^


def _is_alpha(c: UInt8) -> Bool:
    return (c >= 65 and c <= 90) or (c >= 97 and c <= 122)


def _starts_at(f: List[UInt8], i: Int, tok: String) -> Bool:
    var t = _bytes(tok)
    if i + len(t) > len(f):
        return False
    for k in range(len(t)):
        if f[i + k] != t[k]:
            return False
    return True


def _ci_eq_at(b: List[UInt8], p: Int, pat: List[UInt8]) -> Bool:
    if p + len(pat) > len(b):
        return False
    for k in range(len(pat)):
        if _lower(b[p + k]) != _lower(pat[k]):
            return False
    return True


def _eat(b: List[UInt8], mut p: Int, lit: List[UInt8]) -> Bool:
    """Consume `lit` at `p` exactly; `p` moves only on success."""
    if p + len(lit) > len(b):
        return False
    for k in range(len(lit)):
        if b[p + k] != lit[k]:
            return False
    p += len(lit)
    return True


def _take(b: List[UInt8], mut p: Int, maxn: Int, mut out: Int) -> Bool:
    """Up to `maxn` ASCII digits at `p` as an integer; needs at least one."""
    var n = 0
    while n < maxn and p + n < len(b) and _is_digit(b[p + n]):
        n += 1
    if n == 0:
        return False
    var v = 0
    for k in range(n):
        v = v * 10 + Int(b[p + k]) - 48
    out = v
    p += n
    return True


def _with_format(s: String, fmt: String) -> Optional[Float64]:
    var b = _bytes(s)
    var f = _bytes(fmt)
    var y = 1970
    var mo = 1
    var d = 1
    var h = 0
    var mi = 0
    var sec = 0
    var ms = 0
    var pm = -1
    var p = 0
    var i = 0
    var toks = _tokens()
    while i < len(f):
        if f[i] == 91:  # '['
            var end = len(f)
            var e = i
            while e < len(f):
                if f[e] == 93:  # ']'
                    end = e
                    break
                e += 1
            if not _eat(b, p, _sub(f, i + 1, end)):
                return None
            i = end + 1
            continue
        if f[i] == 88 or f[i] == 120:  # 'X' or 'x'
            var neg = p < len(b) and b[p] == 45
            var q = p
            while q < len(b) and b[q] == 45:
                q += 1
            var n = 0
            while q + n < len(b) and (_is_digit(b[q + n]) or b[q + n] == 46):
                n += 1
            var pv = parse_f64(_str(_sub(b, q, q + n)))
            if not pv:
                return None
            var v = pv.value()
            if neg:
                v = -v
            if f[i] == 88:
                v = v * SEC
            var tail = trim_ws(_str(_sub(b, q + n, len(b))))
            if tail != "" or not (abs(v) < 2.5e14):
                return None
            return v
        var tok = String("")
        var found = False
        for t in toks:
            if _starts_at(f, i, t):
                tok = t
                found = True
                break
        if not found:
            var cl = _utf8_len(f[i])
            if i + cl > len(f) or not _eat(b, p, _sub(f, i, i + cl)):
                return None
            i += cl
            continue
        if tok == "YYYY":
            if not _take(b, p, 4, y):
                return None
        elif tok == "YY":
            var v = 0
            if not _take(b, p, 2, v):
                return None
            y = 2000 + v
        elif tok == "MMMM" or tok == "MMM":
            var names = _month_names()
            var hit = -1
            var L = 0
            for k in range(12):
                var nb = _bytes(names[k])
                if _ci_eq_at(b, p, nb):
                    hit = k
                    L = len(nb)
                    break
                if _ci_eq_at(b, p, _sub(nb, 0, 3)):
                    hit = k
                    L = 3
                    break
            if hit < 0:
                return None
            mo = hit + 1
            p += L
        elif tok == "MM" or tok == "M":
            if not _take(b, p, 2, mo):
                return None
        elif tok == "DD" or tok == "D":
            if not _take(b, p, 2, d):
                return None
        elif tok == "Do":
            if not _take(b, p, 2, d):
                return None
            if p + 2 > len(b) or not _is_alpha(b[p]):
                return None
            p += 2
        elif tok == "HH" or tok == "H" or tok == "hh" or tok == "h":
            if not _take(b, p, 2, h):
                return None
        elif tok == "mm" or tok == "m":
            if not _take(b, p, 2, mi):
                return None
        elif tok == "ss" or tok == "s":
            if not _take(b, p, 2, sec):
                return None
        elif tok == "SSS":
            if not _take(b, p, 3, ms):
                return None
        else:  # "A" or "a"
            if p + 2 > len(b):
                return None
            var a0 = _lower(b[p])
            var a1 = _lower(b[p + 1])
            if a0 == 97 and a1 == 109:  # "am"
                pm = 0
            elif a0 == 112 and a1 == 109:  # "pm"
                pm = 1
            else:
                return None
            p += 2
        i += tok.byte_length()
    if trim_ws(_str(_sub(b, p, len(b)))) != "":
        return None
    if pm >= 0:
        h = h % 12 + (12 if pm == 1 else 0)
    return at(y, mo, d, h, mi, sec, ms)


def parse(s0: String, format: String) -> Optional[Float64]:
    """`s` read with a dayjs format (`YYYY-MM-DD`, `DD/MM/YYYY HH:mm`, `X`, ...), or, failing
    that, as an ISO date and time."""
    var s = trim_ws(s0)
    var first = _with_format(s, format)
    if first:
        return first
    for f in [
        "YYYY-MM-DDTHH:mm:ss",
        "YYYY-MM-DD HH:mm:ss",
        "YYYY-MM-DDTHH:mm",
        "YYYY-MM-DD HH:mm",
        "YYYY-MM-DD",
    ]:
        var r = _with_format(s, f)
        if r:
            return r
    return None


# --- spans ----------------------------------------------------------------------------------------


struct Span(Copyable, Movable):
    """A length of time: fixed milliseconds (`is_months` false), or calendar months."""

    var is_months: Bool
    var v: Float64

    def __init__(out self, is_months: Bool, v: Float64):
        self.is_months = is_months
        self.v = v

    def after(self, t: Float64) -> Float64:
        if self.is_months:
            var whole = trunc(self.v)
            return add_months(t, Int(whole)) + (self.v - whole) * 30.0 * DAY
        return t + self.v


def span(s0: String) -> Optional[Span]:
    """`3d`, `1.5h`, `2w`, `30m`, `250ms`, `1M` (a month), `1y`."""
    var s = trim_ws(s0)
    var b = _bytes(s)
    var n = 0
    while n < len(b) and (_is_digit(b[n]) or b[n] == 46):
        n += 1
    var pv = parse_f64(_str(_sub(b, 0, n)))
    if not pv:
        return None
    var v = pv.value()
    if not isfinite(v) or v > 1e6:
        return None
    var unit = trim_ws(_str(_sub(b, n, len(b))))
    if unit == "ms":
        return Span(False, v)
    if unit == "s":
        return Span(False, v * SEC)
    if unit == "m":
        return Span(False, v * MIN)
    if unit == "h":
        return Span(False, v * HOUR)
    if unit == "d":
        return Span(False, v * DAY)
    if unit == "w":
        return Span(False, v * 7.0 * DAY)
    if unit == "M":
        return Span(True, v)
    if unit == "y":
        return Span(True, v * 12.0)
    return None


# --- printing -------------------------------------------------------------------------------------


def _push_num(mut out: List[UInt8], v: Int, width: Int, default: UInt8, pad: Int):
    var padc = UInt8(pad) if pad >= 0 else default
    var tmp = String()
    push_i64_padded(tmp, v, width, padc)
    for ch in tmp.as_bytes():
        out.append(ch)


def format(t: Float64, fmt: String) -> String:
    """`t` printed with a d3 time format: `%Y %y %m %d %e %H %I %M %S %L %p %b %B %a %A %j %%`,
    with `-`, `_` or `0` after `%` for no, space or zero padding."""
    var f = fields(t)
    var fb = _bytes(fmt)
    var months = _month_names()
    var days = _day_names()
    var out = List[UInt8]()
    var i = 0
    while i < len(fb):
        var c = fb[i]
        i += 1
        if c != 37:  # '%'
            out.append(c)
            continue
        var code: UInt8 = 37
        if i < len(fb):
            code = fb[i]
            i += 1
        var pad = -1
        if code == 45 or code == 95 or code == 48:  # '-', '_', '0'
            pad = Int(code)
            code = 37
            if i < len(fb):
                code = fb[i]
                i += 1
        if code == 89:  # Y
            _push_num(out, f.y, 4, 48, pad)
        elif code == 121:  # y
            _push_num(out, f.y % 100, 2, 48, pad)
        elif code == 109:  # m
            _push_num(out, f.mo, 2, 48, pad)
        elif code == 100:  # d
            _push_num(out, f.d, 2, 48, pad)
        elif code == 101:  # e
            _push_num(out, f.d, 2, 95, pad)
        elif code == 72:  # H
            _push_num(out, f.h, 2, 48, pad)
        elif code == 73:  # I
            _push_num(out, (f.h + 11) % 12 + 1, 2, 48, pad)
        elif code == 77:  # M
            _push_num(out, f.mi, 2, 48, pad)
        elif code == 83:  # S
            _push_num(out, f.s, 2, 48, pad)
        elif code == 76:  # L
            _push_num(out, f.ms, 3, 48, pad)
        elif code == 106:  # j
            var doy = days_from_civil(f.y, f.mo, f.d) - days_from_civil(f.y, 1, 1) + 1
            _push_num(out, doy, 3, 48, pad)
        elif code == 112:  # p
            var ampm = "AM" if f.h < 12 else "PM"
            for ch in ampm.as_bytes():
                out.append(ch)
        elif code == 98:  # b
            for ch in _sub(_bytes(months[f.mo - 1]), 0, 3):
                out.append(ch)
        elif code == 66:  # B
            for ch in _bytes(months[f.mo - 1]):
                out.append(ch)
        elif code == 97:  # a
            for ch in _sub(_bytes(days[f.wd]), 0, 3):
                out.append(ch)
        elif code == 65:  # A
            for ch in _bytes(days[f.wd]):
                out.append(ch)
        else:
            out.append(code)
    return _str(out)


# --- ticks ----------------------------------------------------------------------------------------


struct Step(Copyable, Movable):
    """A step between axis ticks, aligned to the calendar. `kind`: 0 Ms, 1 Days, 2 Weeks,
    3 Months. `ms` is used by Ms, `n` by the others."""

    var kind: Int
    var ms: Float64
    var n: Int

    def __init__(out self, kind: Int, ms: Float64, n: Int):
        self.kind = kind
        self.ms = ms
        self.n = n

    def len(self) -> Float64:
        """The step's rough length, for spacing ticks."""
        if self.kind == 0:
            return self.ms
        if self.kind == 1:
            return Float64(self.n) * DAY
        if self.kind == 2:
            return Float64(self.n) * 7.0 * DAY
        return Float64(self.n) * 30.44 * DAY

    def ticks(self, lo: Float64, hi: Float64, max_n: Int) -> List[Float64]:
        """Ticks from `lo` to `hi` inclusive, at most `max_n` of them: midnights for days,
        Sundays for weeks, the first of the month for months."""
        var t: Float64
        if self.kind == 0:
            t = ceil(lo / self.ms) * self.ms
        elif self.kind == 1:
            var day = Int(ceil(lo / DAY))
            while (civil_from_days(day)[2] - 1) % self.n != 0:
                day += 1
            t = Float64(day) * DAY
        elif self.kind == 2:
            var day = Int(ceil(lo / DAY))
            t = Float64(day + (7 - (day + 4) % 7) % 7) * DAY
        else:
            var f = fields(lo)
            var m0 = f.y * 12 + f.mo - 1
            if civil_ms(f.y, f.mo, 1, 0, 0, 0, 0) < lo:
                m0 += 1
            while m0 % self.n != 0:
                m0 += 1
            t = civil_ms(m0 // 12, m0 % 12 + 1, 1, 0, 0, 0, 0)
        var out = List[Float64]()
        while t <= hi + 1e-6 and len(out) < max_n:
            var cur = t
            out.append(cur)
            var nxt: Float64
            if self.kind == 0:
                nxt = cur + self.ms
            elif self.kind == 1:
                # Back to the 1st at month ends, as d3 does.
                nxt = cur + Float64(self.n) * DAY
                var f = fields(cur)
                var g = fields(nxt)
                if g.mo != f.mo and g.d > 1:
                    nxt = civil_ms(g.y, g.mo, 1, 0, 0, 0, 0)
            elif self.kind == 2:
                nxt = cur + Float64(self.n) * 7.0 * DAY
            else:
                nxt = add_months(cur, self.n)
            if not isfinite(nxt) or nxt <= cur:
                break
            t = nxt
        return out^

    @staticmethod
    def parse(s0: String) -> Optional[Step]:
        """`1day`, `2week`, `6hour`, `1month` (Mermaid's `tickInterval`)."""
        var s = trim_ws(s0)
        var b = _bytes(s)
        var n = 0
        while n < len(b) and _is_digit(b[n]):
            n += 1
        if n == 0:
            return None
        var v = 0
        for k in range(n):
            if v <= 1000:
                v = v * 10 + Int(b[k]) - 48
        if v < 1 or v > 1000:
            return None
        var unit = trim_ws(_str(_sub(b, n, len(b))))
        var fv = Float64(v)
        if unit == "millisecond":
            return Step(0, fv, 0)
        if unit == "second":
            return Step(0, fv * SEC, 0)
        if unit == "minute":
            return Step(0, fv * MIN, 0)
        if unit == "hour":
            return Step(0, fv * HOUR, 0)
        if unit == "day":
            return Step(1, 0.0, v)
        if unit == "week":
            return Step(2, 0.0, v)
        if unit == "month":
            return Step(3, 0.0, v)
        return None


def step_ladder() -> List[Step]:
    """The steps an axis picks from, finest first."""
    var out = List[Step]()
    out.append(Step(0, SEC, 0))
    out.append(Step(0, 5.0 * SEC, 0))
    out.append(Step(0, 15.0 * SEC, 0))
    out.append(Step(0, 30.0 * SEC, 0))
    out.append(Step(0, MIN, 0))
    out.append(Step(0, 5.0 * MIN, 0))
    out.append(Step(0, 15.0 * MIN, 0))
    out.append(Step(0, 30.0 * MIN, 0))
    out.append(Step(0, HOUR, 0))
    out.append(Step(0, 3.0 * HOUR, 0))
    out.append(Step(0, 6.0 * HOUR, 0))
    out.append(Step(0, 12.0 * HOUR, 0))
    out.append(Step(1, 0.0, 1))
    out.append(Step(1, 0.0, 2))
    out.append(Step(2, 0.0, 1))
    out.append(Step(2, 0.0, 2))
    out.append(Step(3, 0.0, 1))
    out.append(Step(3, 0.0, 3))
    out.append(Step(3, 0.0, 6))
    out.append(Step(3, 0.0, 12))
    out.append(Step(3, 0.0, 60))
    return out^
