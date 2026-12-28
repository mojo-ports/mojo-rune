# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-json/src/lex.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 8259 string, escape, surrogate-pair, literal and number scanners.

Deviations: the SWAR 8-byte scanners (`find_string_special`, `find_non_ws`) are plain byte
loops with the same results; positions are absolute indices into `input` (upstream used
sub-slices). Input is a `List[UInt8]` copy, not a `&str`.
"""

from std.math import isinf, isnan
from std.memory import bitcast
from rune_json.encode import push_utf8
from rune_json.error import JsonError, JsonErrorKind
from rune_json.tape import Tape, bitcast_u64_to_f64


def is_ws(b: UInt8) -> Bool:
    return b == 32 or b == 9 or b == 13 or b == 10


def is_digit(b: UInt8) -> Bool:
    return b >= 48 and b <= 57


def find_string_special(input: List[UInt8], start: Int) -> Int:
    """Index of the first byte >= start that is a control char, '"' or '\\', else len(input)."""
    var i = start
    var n = len(input)
    while i < n:
        var b = input[i]
        if b < 0x20 or b == 34 or b == 92:
            return i
        i += 1
    return n


def skip_ws(input: List[UInt8], mut pos: Int):
    while pos < len(input) and is_ws(input[pos]):
        pos += 1


def parse_literal(input: List[UInt8], mut pos: Int, expected: String) raises JsonError:
    var exp = expected.as_bytes()
    var rest = len(input) - pos
    var rest_matches = rest >= len(exp)
    if rest_matches:
        for k in range(len(exp)):
            if input[pos + k] != exp[k]:
                rest_matches = False
                break
    if rest_matches:
        pos += len(exp)
        return
    # The remaining input is a proper prefix of the literal: truncated, not invalid.
    var prefix = rest < len(exp)
    if prefix:
        for k in range(rest):
            if input[pos + k] != exp[k]:
                prefix = False
                break
    if prefix:
        raise JsonError.at(JsonErrorKind.UnexpectedEof, input, len(input))
    raise JsonError.at(JsonErrorKind.InvalidLiteral, input, pos)


def parse_string(input: List[UInt8], mut pos: Int, mut tape: Tape) raises JsonError:
    """Scans a string token starting at its opening quote; appends one string word to tape."""
    pos += 1
    var start = pos
    pos = find_string_special(input, start)
    if pos < len(input):
        var b = input[pos]
        if b == 34:
            var length = pos - start
            pos += 1
            tape.push_str_borrowed(start, length)
            return
        if b == 92:
            parse_string_escaped(input, pos, start, tape)
            return
        raise JsonError.at(JsonErrorKind.UnescapedControlChar, input, pos)
    raise JsonError.at(JsonErrorKind.UnterminatedString, input, len(input))


def parse_string_escaped(input: List[UInt8], mut pos: Int, first_chunk_start: Int, mut tape: Tape) raises JsonError:
    var arena_start = len(tape.arena)
    for k in range(first_chunk_start, pos):
        tape.arena.append(input[k])
    while True:
        pos += 1  # skip the backslash
        if pos >= len(input):
            raise JsonError.at(JsonErrorKind.UnterminatedString, input, len(input))
        var esc = input[pos]
        pos += 1
        if esc == 34:
            tape.arena.append(34)
        elif esc == 92:
            tape.arena.append(92)
        elif esc == 47:
            tape.arena.append(47)
        elif esc == 98:
            tape.arena.append(8)
        elif esc == 102:
            tape.arena.append(12)
        elif esc == 110:
            tape.arena.append(10)
        elif esc == 114:
            tape.arena.append(13)
        elif esc == 116:
            tape.arena.append(9)
        elif esc == 117:
            var cp = parse_unicode_escape(input, pos)
            push_utf8(tape.arena, cp)
        else:
            raise JsonError.at(JsonErrorKind.InvalidEscape, input, pos - 2)

        var chunk_start = pos
        pos = find_string_special(input, chunk_start)
        if pos < len(input) and input[pos] == 34:
            for k in range(chunk_start, pos):
                tape.arena.append(input[k])
            var length = len(tape.arena) - arena_start
            pos += 1
            tape.push_str_escaped(arena_start, length)
            return
        if pos < len(input) and input[pos] == 92:
            for k in range(chunk_start, pos):
                tape.arena.append(input[k])
            continue
        if pos < len(input):
            raise JsonError.at(JsonErrorKind.UnescapedControlChar, input, pos)
        raise JsonError.at(JsonErrorKind.UnterminatedString, input, len(input))


def parse_unicode_escape(input: List[UInt8], mut pos: Int) raises JsonError -> UInt32:
    """`pos` is just past the 'u' of a \\uXXXX escape; returns the scalar value."""
    var esc_start = pos - 2
    var code = read_hex4(input, pos, esc_start)
    if code >= 0xD800 and code <= 0xDBFF:
        if pos + 1 >= len(input) or input[pos] != 92 or input[pos + 1] != 117:
            raise JsonError.at(JsonErrorKind.LoneSurrogate, input, esc_start)
        pos += 2
        var low = read_hex4(input, pos, pos - 2)
        if low < 0xDC00 or low > 0xDFFF:
            raise JsonError.at(JsonErrorKind.LoneSurrogate, input, esc_start)
        return UInt32(0x10000 + (((code - 0xD800) << 10) | (low - 0xDC00)))
    if code >= 0xDC00 and code <= 0xDFFF:
        raise JsonError.at(JsonErrorKind.LoneSurrogate, input, esc_start)
    return UInt32(code)


def read_hex4(input: List[UInt8], mut pos: Int, esc_start: Int) raises JsonError -> Int:
    var value = 0
    for _ in range(4):
        if pos >= len(input):
            raise JsonError.at(JsonErrorKind.UnterminatedString, input, len(input))
        var b = input[pos]
        var digit: Int
        if b >= 48 and b <= 57:
            digit = Int(b) - 48
        elif b >= 97 and b <= 102:
            digit = Int(b) - 97 + 10
        elif b >= 65 and b <= 70:
            digit = Int(b) - 65 + 10
        else:
            raise JsonError.at(JsonErrorKind.InvalidUnicodeEscape, input, esc_start)
        value = (value << 4) | digit
        pos += 1
    return value


def parse_number(input: List[UInt8], mut pos: Int, mut tape: Tape) raises JsonError:
    var start = pos
    var negative = False
    if pos < len(input) and input[pos] == 45:
        pos += 1
        negative = True

    if pos < len(input) and input[pos] == 48:
        pos += 1
        if pos < len(input) and is_digit(input[pos]):
            raise JsonError.at(JsonErrorKind.InvalidNumber, input, pos)
    elif pos < len(input) and input[pos] >= 49 and input[pos] <= 57:
        pos += 1
        while pos < len(input) and is_digit(input[pos]):
            pos += 1
    else:
        raise JsonError.at(JsonErrorKind.InvalidNumber, input, start)

    var is_float = False
    if pos < len(input) and input[pos] == 46:
        is_float = True
        pos += 1
        if not (pos < len(input) and is_digit(input[pos])):
            raise JsonError.at(JsonErrorKind.InvalidNumber, input, start)
        while pos < len(input) and is_digit(input[pos]):
            pos += 1

    if pos < len(input) and (input[pos] == 101 or input[pos] == 69):
        is_float = True
        pos += 1
        if pos < len(input) and (input[pos] == 43 or input[pos] == 45):
            pos += 1
        if not (pos < len(input) and is_digit(input[pos])):
            raise JsonError.at(JsonErrorKind.InvalidNumber, input, start)
        while pos < len(input) and is_digit(input[pos]):
            pos += 1

    var text = List[UInt8]()
    for k in range(start, pos):
        text.append(input[k])
    var slice = String(unsafe_from_utf8=text)

    if not is_float:
        var digits_start = 1 if negative else 0
        if negative:
            if slice == "-0":
                tape.push_f64(bitcast_u64_to_f64(UInt64(9223372036854775808)))
                return
            # magnitude must be <= 2^63 for the value to fit in i64
            var mag = parse_magnitude(input, start + digits_start, pos)
            if mag[0] and mag[1] <= UInt64(9223372036854775808):
                var neg_bits = UInt64(0) - mag[1]
                tape.push_i64(bitcast[DType.int64](neg_bits))
                return
        else:
            var mag = parse_magnitude(input, start, pos)
            if mag[0]:
                if mag[1] <= UInt64(9223372036854775807):
                    tape.push_i64(Int64(mag[1]))
                else:
                    tape.push_u64(mag[1])
                return

    var value: Float64
    try:
        value = Float64(slice)
    except:
        raise JsonError.at(JsonErrorKind.InvalidNumber, input, start)
    if isnan(value) or isinf(value):
        raise JsonError.at(JsonErrorKind.NumberOutOfRange, input, start)
    tape.push_f64(value)


def parse_magnitude(input: List[UInt8], begin: Int, end: Int) -> Tuple[Bool, UInt64]:
    """Decimal digits in input[begin:end] as UInt64; (False, 0) on overflow."""
    var acc = UInt64(0)
    for k in range(begin, end):
        var d = UInt64(input[k]) - 48
        if acc > (UInt64(18446744073709551615) - d) // 10:
            return (False, UInt64(0))
        acc = acc * 10 + d
    return (True, acc)

