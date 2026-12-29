# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/json_fmt/prim.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Escaping, integer, float and timestamp writers for the capture JSON.

Deviations: the Rust `ScratchWriter<&mut dyn Write>` (4 KiB coalescing over a fallible sink) is a
`String` sink here, so the writers return nothing (no `io::Result`); the bytes written are the same.
`write_f64` / `write_f32` print Rust `Display` (positional, shortest round trip, no exponent, no
".0" suffix) built from `rune_json.encode.shortest_digits`. The f32 path rounds through f64, so
f32 uses Mojo's own shortest f32 text (`String(Float32)`) re-laid out positionally.
"""
from std.collections import Optional
from std.math import isfinite
from rune_json.encode import shortest_digits, write_escaped_str, write_u64_digits


def _pad(value: Int, width: Int) -> String:
    """Zero-pads a non-negative `value` to `width` digits (Rust `{:0width}`)."""
    var digits = String(value)
    var out = String()
    for _ in range(width - digits.byte_length()):
        out += "0"
    out += digits
    return out


def _escaped_inner(s: String) -> String:
    """JSON escape of `s` without the surrounding quotes."""
    var quoted = String()
    write_escaped_str(quoted, s)
    var bytes = quoted.as_bytes()
    return String(unsafe_from_utf8=bytes[1 : len(bytes) - 1])


def write_json_str(mut out: String, s: String):
    """`write_json_str`: quoted, escaped string."""
    write_escaped_str(out, s)


def write_json_pair_key(mut out: String, stage: String, span: String):
    """`"<stage>/<span>"` with each part escaped."""
    out += '"'
    out += _escaped_inner(stage)
    out += "/"
    out += _escaped_inner(span)
    out += '"'


def _write_display_f64(mut out: String, v: Float64):
    """Rust `Display` for a finite f64: positional, shortest round trip, never an exponent."""
    if v == 0.0:
        out += "0"
        return
    var neg = v < 0.0
    var abs_value = -v if neg else v
    var shortest = shortest_digits(abs_value)
    var ds = shortest[0].copy()
    var e = shortest[1]
    var text = List[UInt8]()
    if neg:
        text.append(45)
    var point = e + 1
    if point <= 0:
        text.append(48)
        text.append(46)
        for _ in range(-point):
            text.append(48)
        for d in ds:
            text.append(d)
    elif point >= len(ds):
        for d in ds:
            text.append(d)
        for _ in range(point - len(ds)):
            text.append(48)
    else:
        for k in range(point):
            text.append(ds[k])
        text.append(46)
        for k in range(point, len(ds)):
            text.append(ds[k])
    out += String(unsafe_from_utf8=text)


def _find(text: String, needle: String) -> Int:
    """Byte index of `needle` in `text`, or -1."""
    var found = text.find(needle)
    if found:
        return found.value()
    return -1


def _write_display_f32(mut out: String, v: Float32):
    """Rust `Display` for a finite f32 using Mojo's shortest f32 text (`String(Float32)`), parsed
    into digits and a scientific exponent, then printed positionally."""
    if v == 0.0:
        out += "0"
        return
    var text = String(-v if v < 0.0 else v)
    var mantissa = text
    var exp10 = 0
    var e_pos = _find(text, "e")
    if e_pos >= 0:
        mantissa = String(unsafe_from_utf8=text.as_bytes()[0:e_pos])
        var exp_text = String(unsafe_from_utf8=text.as_bytes()[e_pos + 1 :])
        var exp_neg = False
        for b in exp_text.as_bytes():
            if b == 45:
                exp_neg = True
            elif b >= 48 and b <= 57:
                exp10 = exp10 * 10 + Int(b - 48)
        if exp_neg:
            exp10 = -exp10
    var dot = _find(mantissa, ".")
    var int_part = mantissa
    var frac_part = String()
    if dot >= 0:
        int_part = String(unsafe_from_utf8=mantissa.as_bytes()[0:dot])
        frac_part = String(unsafe_from_utf8=mantissa.as_bytes()[dot + 1 :])
    var all_digits = List[UInt8]()
    for b in int_part.as_bytes():
        all_digits.append(b)
    for b in frac_part.as_bytes():
        all_digits.append(b)
    var point = len(int_part.as_bytes()) + exp10
    # strip leading zeros (adjusting the point) and trailing zeros
    var start = 0
    while start < len(all_digits) - 1 and all_digits[start] == 48:
        start += 1
        point -= 1
    var end = len(all_digits)
    while end > start + 1 and all_digits[end - 1] == 48:
        end -= 1
    var ds = List[UInt8]()
    for k in range(start, end):
        ds.append(all_digits[k])
    var sign_text = String("-") if v < 0.0 else String()
    var out_bytes = List[UInt8]()
    for c in sign_text.as_bytes():
        out_bytes.append(c)
    if point <= 0:
        out_bytes.append(48)
        out_bytes.append(46)
        for _ in range(-point):
            out_bytes.append(48)
        for d in ds:
            out_bytes.append(d)
    elif point >= len(ds):
        for d in ds:
            out_bytes.append(d)
        for _ in range(point - len(ds)):
            out_bytes.append(48)
    else:
        for k in range(point):
            out_bytes.append(ds[k])
        out_bytes.append(46)
        for k in range(point, len(ds)):
            out_bytes.append(ds[k])
    out += String(unsafe_from_utf8=out_bytes)


def write_f32(mut out: String, v: Float32):
    """`write_f32`: `null` when not finite, else Rust `Display` of the f32 value."""
    if not isfinite(v):
        out += "null"
        return
    _write_display_f32(out, v)


def write_f64(mut out: String, v: Float64):
    """`write_f64`: `null` when not finite, else Rust `Display`."""
    if not isfinite(v):
        out += "null"
        return
    _write_display_f64(out, v)


def write_u64(mut out: String, n: UInt64):
    write_u64_digits(out, n)


def write_comma_u64(mut out: String, n: UInt64):
    out += ","
    write_u64_digits(out, n)


def write_i128(mut out: String, n: Int128):
    if n < 0:
        out += "-"
        # magnitude of a negative Int128 without overflow: -(n + 1) + 1
        var mag = UInt128(-(n + 1)) + 1
        out += String(mag)
    else:
        out += String(n)


def write_comma_opt_u64(mut out: String, v: Optional[UInt64]):
    if v:
        write_comma_u64(out, v.value())
    else:
        out += ",null"


def write_comma_opt_i64(mut out: String, v: Optional[Int64]):
    if v:
        out += ","
        write_i128(out, Int128(v.value()))
    else:
        out += ",null"


def write_us_as_ms(mut out: String, us: UInt64):
    """Microseconds as milliseconds with up to three decimals, trailing zeros dropped."""
    var whole = us // 1_000
    var frac = Int(us % 1_000)
    write_u64_digits(out, whole)
    if frac != 0:
        var f = frac
        var n = 3
        while f % 10 == 0:
            f //= 10
            n -= 1
        out += "."
        out += _pad(f, n)


def write_ns_as_us(mut out: String, ns: UInt64):
    write_us_as_ms(out, ns)


def write_signed_us_as_ms(mut out: String, us: Int128):
    if us < 0:
        out += "-"
        var mag = UInt128(-(us + 1)) + 1
        var capped = min(mag, UInt128(0xFFFF_FFFF_FFFF_FFFF))
        write_us_as_ms(out, UInt64(capped))
    else:
        var capped = min(UInt128(us), UInt128(0xFFFF_FFFF_FFFF_FFFF))
        write_us_as_ms(out, UInt64(capped))


def format_utc_iso8601_ms(mut out: String, ms: UInt64):
    """Pure-integer proleptic Gregorian UTC RFC 3339 (`"YYYY-MM-DDTHH:MM:SS.mmmZ"`).
    Writes `null` when the computed year is outside 0..=9999."""
    var total_secs = Int(ms // 1_000)
    var millis = Int(ms % 1_000)
    var secs_of_day = total_secs % 86_400
    var days = total_secs // 86_400
    var hour = secs_of_day // 3_600
    var minute = (secs_of_day % 3_600) // 60
    var second = secs_of_day % 60

    # Civil date from days since 1970-01-01 (Howard Hinnant's algorithm).
    var z = days + 719_468
    var era = z // 146_097
    var doe = z - era * 146_097
    var yoe = (doe - doe // 1_460 + doe // 36_524 - doe // 146_096) // 365
    var y = yoe + era * 400
    var doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
    var mp = (5 * doy + 2) // 153
    var d = doy - (153 * mp + 2) // 5 + 1
    var m = mp + 3 if mp < 10 else mp - 9
    var year = y + 1 if m <= 2 else y
    if year < 0 or year > 9_999:
        out += "null"
        return
    out += '"'
    out += _pad(year, 4)
    out += "-"
    out += _pad(m, 2)
    out += "-"
    out += _pad(d, 2)
    out += "T"
    out += _pad(hour, 2)
    out += ":"
    out += _pad(minute, 2)
    out += ":"
    out += _pad(second, 2)
    out += "."
    out += _pad(millis, 3)
    out += 'Z"'
