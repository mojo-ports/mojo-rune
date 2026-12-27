# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-toml/src/scalar.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Parsing of unquoted TOML v1.0 scalar tokens (booleans, integers, floats, datetimes)."""

from std.math import inf, nan
from rune_toml.toml_datetime import parse_datetime
from rune_toml.toml_error import TomlError, TomlErrorKind
from rune_toml.toml_value import Value


def is_ascii_digit(b: UInt8) -> Bool:
    return b >= 48 and b <= 57


def is_ascii_alphabetic(b: UInt8) -> Bool:
    return (b >= 65 and b <= 90) or (b >= 97 and b <= 122)


def digit_ok(b: UInt8, radix: Int) -> Bool:
    if radix == 16:
        return is_ascii_digit(b) or (b >= 97 and b <= 102) or (b >= 65 and b <= 70)
    if radix == 8:
        return b >= 48 and b <= 55
    if radix == 2:
        return b == 48 or b == 49
    return is_ascii_digit(b)


def looks_like_date(b: Span[mut=False, UInt8, _]) -> Bool:
    return (
        len(b) == 10
        and is_ascii_digit(b[0])
        and is_ascii_digit(b[1])
        and is_ascii_digit(b[2])
        and is_ascii_digit(b[3])
        and b[4] == 45
        and is_ascii_digit(b[5])
        and is_ascii_digit(b[6])
        and b[7] == 45
        and is_ascii_digit(b[8])
        and is_ascii_digit(b[9])
    )


def strip_underscores(s: String) -> String:
    var out = List[UInt8](capacity=s.byte_length())
    for b in s.as_bytes():
        if b != 95:
            out.append(b)
    return String(unsafe_from_utf8=out)


def validate_digits(bytes: Span[mut=False, UInt8, _], radix: Int) -> Int:
    """Non-empty digit run with underscores strictly between digits.
    Returns -1 if invalid, else 1 if it has an underscore, 0 if not."""
    if len(bytes) == 0:
        return -1
    var prev_underscore = True
    var has_underscore = False
    for k in range(len(bytes)):
        var b = bytes[k]
        if b == 95:
            if prev_underscore:
                return -1
            prev_underscore = True
            has_underscore = True
        elif digit_ok(b, radix):
            prev_underscore = False
        else:
            return -1
    if prev_underscore:
        return -1
    return 1 if has_underscore else 0


def parse_i64_digits(bytes: Span[mut=False, UInt8, _], start: Int, radix: Int, negative: Bool) -> Optional[Int64]:
    """Rust i64::from_str_radix / parse::<i64> for a sign-free digit run; None on overflow."""
    var limit = UInt64(9223372036854775808) if negative else UInt64(9223372036854775807)
    var acc: UInt64 = 0
    for k in range(start, len(bytes)):
        var b = bytes[k]
        var d: UInt64
        if b >= 48 and b <= 57:
            d = UInt64(b - 48)
        elif b >= 97 and b <= 102:
            d = UInt64(b - 87)
        else:
            d = UInt64(b - 55)
        if acc > (limit - d) // UInt64(radix):
            return None
        acc = acc * UInt64(radix) + d
    if negative:
        if acc == UInt64(9223372036854775808):
            return Int64.min
        return -Int64(acc)
    return Int64(acc)


def parse_radix_int(rest: String, radix: Int, input: String, start: Int) raises TomlError -> Value:
    var rb = rest.as_bytes()
    var has_us = validate_digits(rb, radix)
    if has_us < 0:
        raise TomlError.at(TomlErrorKind.InvalidNumber, input, start)
    var stripped = strip_underscores(rest)
    var v = parse_i64_digits(stripped.as_bytes(), 0, radix, False)
    if not v:
        raise TomlError.at(TomlErrorKind.NumberOutOfRange, input, start)
    return Value.integer(v.value())


def parse_dec_int(raw: String, input: String, start: Int) raises TomlError -> Value:
    var b = raw.as_bytes()
    var signed = b[0] == 43 or b[0] == 45
    var body = b[1:] if signed else b
    if len(body) == 0 or (body[0] == 48 and len(body) > 1):
        raise TomlError.at(TomlErrorKind.InvalidNumber, input, start)
    var has_us = validate_digits(body, 10)
    if has_us < 0:
        var kind = TomlErrorKind.InvalidLiteral if is_ascii_alphabetic(b[0]) else TomlErrorKind.InvalidNumber
        raise TomlError.at(kind, input, start)
    var stripped = strip_underscores(raw)
    var sb = stripped.as_bytes()
    var v = parse_i64_digits(sb, 1 if signed else 0, 10, sb[0] == 45)
    if not v:
        raise TomlError.at(TomlErrorKind.NumberOutOfRange, input, start)
    return Value.integer(v.value())


def scan_digit_run(b: Span[mut=False, UInt8, _], mut i: Int):
    while i < len(b) and (is_ascii_digit(b[i]) or b[i] == 95):
        i += 1


def parse_float(raw: String, input: String, start: Int) raises TomlError -> Value:
    var b = raw.as_bytes()
    var i = 1 if (b[0] == 43 or b[0] == 45) else 0
    var int_start = i
    scan_digit_run(b, i)
    var int_part = b[int_start:i]
    if len(int_part) == 0 or (int_part[0] == 48 and len(int_part) > 1):
        var kind = TomlErrorKind.InvalidLiteral if is_ascii_alphabetic(b[0]) else TomlErrorKind.InvalidNumber
        raise TomlError.at(kind, input, start)
    if validate_digits(int_part, 10) < 0:
        raise TomlError.at(TomlErrorKind.InvalidNumber, input, start + int_start)
    var has_frac_or_exp = False
    if i < len(b) and b[i] == 46:
        has_frac_or_exp = True
        i += 1
        var frac_start = i
        scan_digit_run(b, i)
        if validate_digits(b[frac_start:i], 10) < 0:
            raise TomlError.at(TomlErrorKind.InvalidNumber, input, start + frac_start)
    if i < len(b) and (b[i] == 101 or b[i] == 69):
        has_frac_or_exp = True
        i += 1
        if i < len(b) and (b[i] == 43 or b[i] == 45):
            i += 1
        var exp_start = i
        scan_digit_run(b, i)
        if validate_digits(b[exp_start:i], 10) < 0:
            raise TomlError.at(TomlErrorKind.InvalidNumber, input, start + exp_start)
    if not has_frac_or_exp or i != len(b):
        raise TomlError.at(TomlErrorKind.InvalidNumber, input, start + i)
    var stripped = strip_underscores(raw)
    var value: Float64
    try:
        value = Float64(stripped)
    except:
        raise TomlError.at(TomlErrorKind.InvalidNumber, input, start)
    return Value.float(value)


def parse_unquoted_scalar(raw: String, input: String, start: Int) raises TomlError -> Value:
    """Parses a non-empty unquoted scalar token starting at byte offset `start` in `input`."""
    if raw == "true":
        return Value.boolean(True)
    if raw == "false":
        return Value.boolean(False)
    if raw == "inf" or raw == "+inf":
        return Value.float(inf[DType.float64]())
    if raw == "-inf":
        return Value.float(-inf[DType.float64]())
    if raw == "nan" or raw == "+nan":
        return Value.float(nan[DType.float64]())
    if raw == "-nan":
        return Value.float(-nan[DType.float64]())
    var b = raw.as_bytes()
    if len(b) >= 2 and b[0] == 48:
        var radix = 0
        if b[1] == 120:
            radix = 16
        elif b[1] == 111:
            radix = 8
        elif b[1] == 98:
            radix = 2
        if radix != 0:
            return parse_radix_int(String(unsafe_from_utf8=b[2:]), radix, input, start)
    var is_time_like = len(b) >= 3 and is_ascii_digit(b[0]) and is_ascii_digit(b[1]) and b[2] == 58
    var is_date_like = len(b) >= 5 and is_ascii_digit(b[0]) and is_ascii_digit(b[1]) and is_ascii_digit(b[2]) and is_ascii_digit(b[3]) and b[4] == 45
    if is_time_like or is_date_like:
        try:
            return Value.datetime(parse_datetime(raw))
        except err:
            raise TomlError.at(err.kind, input, start + err.offset)
    var has_float_char = False
    for c in b:
        if c == 46 or c == 101 or c == 69:
            has_float_char = True
    if has_float_char:
        return parse_float(raw, input, start)
    return parse_dec_int(raw, input, start)
