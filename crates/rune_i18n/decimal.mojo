# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/decimal.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Decimal text values: sign, explicit leading integer zeros, exact scale and trailing fraction zeros.

Port notes: the value is kept as its text (`text`, sign char first) plus `fraction_digits`, as upstream.
Rust `Result` becomes `raises` (the error message is `DECIMAL_PARSE_ERROR`). Upstream `Sign::None` is
`Sign.Unsigned` (`None` is a Mojo keyword). Rounding and shift positions are `Int` (upstream `i16`/`i32`);
magnitude results still saturate to the `Int16` range as upstream. `FromStr` is `try_from_str`.
`Hash` is not ported. The browser-only helpers (`wasm32-unknown-unknown` plural reduction and root
number formatting) are cfg'd out on native and are not ported.
"""

comptime MAX_DECIMAL_EXPONENT = 1000
comptime MAX_SCALE = 131072
comptime DECIMAL_PARSE_ERROR = "invalid decimal syntax"


enum Sign(Copyable, ImplicitlyCopyable, Equatable):
    case Unsigned
    case Negative
    case Positive


enum FloatPrecision(Copyable, ImplicitlyCopyable, Equatable):
    case RoundTrip


enum RoundMode(Copyable, ImplicitlyCopyable, Equatable):
    case HalfExpand
    case Trunc
    case Ceil
    case Floor


def _bytes_of(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _n(s: String) -> Int:
    return s.byte_length()


def _n(b: List[UInt8]) -> Int:
    return len(b)


def _sub(s: String, lo: Int, hi: Int) -> String:
    return String(StringSpan(unsafe_from_utf8=s.as_bytes()[lo:hi]))


def _zeros(n: Int) -> String:
    var out = String("")
    for _ in range(n):
        out += "0"
    return out


def _all_digits(s: String) -> Bool:
    for b in s.as_bytes():
        if b < 48 or b > 57:
            return False
    return True


def _has_dot(s: String) -> Bool:
    for b in s.as_bytes():
        if b == 46:
            return True
    return False


def _any_non_zero(s: String) -> Bool:
    for b in s.as_bytes():
        if b != 48:
            return True
    return False


def _first_non_zero(s: String) -> Int:
    var bs = _bytes_of(s)
    for i in range(_n(bs)):
        if bs[i] != 48:
            return i
    return -1


def _last_non_zero(s: String) -> Int:
    var bs = _bytes_of(s)
    var i = _n(bs) - 1
    while i >= 0:
        if bs[i] != 48:
            return i
        i -= 1
    return -1


def _trim_leading_zeros(s: String) -> String:
    var i = _first_non_zero(s)
    if i < 0:
        return String("0")
    return _sub(s, i, _n(s))


def _trim_trailing_zeros(s: String) -> String:
    var i = _last_non_zero(s)
    return _sub(s, 0, i + 1)


def _unsigned(text: String) -> String:
    """`text` without its leading `-` or `+`."""
    var bs = _bytes_of(text)
    if _n(bs) > 0 and (bs[0] == 45 or bs[0] == 43):
        return _sub(text, 1, _n(bs))
    return text


def _split_point(unsigned: String) -> Tuple[String, String]:
    """Splits at the first `.`; without one the fraction is empty."""
    var bs = _bytes_of(unsigned)
    for i in range(_n(bs)):
        if bs[i] == 46:
            return (_sub(unsigned, 0, i), _sub(unsigned, i + 1, _n(bs)))
    return (unsigned, String(""))


def _sign_char(sign: Sign) -> String:
    if sign == Sign.Negative:
        return String("-")
    if sign == Sign.Positive:
        return String("+")
    return String("")


def _build(sign: Sign, int_part: String, frac_part: String) -> Decimal:
    var out = _sign_char(sign) + int_part
    if _n(frac_part) > 0:
        out += "." + frac_part
    return Decimal(out, UInt32(_n(frac_part)))


def _should_increment(mode: RoundMode, is_neg: Bool, first_disc: UInt8, any_nonzero: Bool) -> Bool:
    if mode == RoundMode.HalfExpand:
        return first_disc >= 53
    if mode == RoundMode.Trunc:
        return False
    if mode == RoundMode.Ceil:
        return any_nonzero and not is_neg
    return any_nonzero and is_neg


def _increment(mut digits: List[UInt8]):
    var i = _n(digits) - 1
    while i >= 0:
        if digits[i] == 57:
            digits[i] = 48
        else:
            digits[i] += 1
            return
        i -= 1
    digits.insert(0, UInt8(49))


def _parse_exponent(s: String) raises -> Int:
    if _n(s) == 0:
        raise Error(DECIMAL_PARSE_ERROR)
    var bs = _bytes_of(s)
    var neg = False
    var start = 0
    if bs[0] == 45:
        neg = True
        start = 1
    elif bs[0] == 43:
        start = 1
    var digits = _sub(s, start, _n(bs))
    if _n(digits) == 0 or not _all_digits(digits):
        raise Error(DECIMAL_PARSE_ERROR)
    var val = 0
    for b in digits.as_bytes():
        val = val * 10 + (Int(b) - 48)
        if val > MAX_DECIMAL_EXPONENT:
            raise Error(DECIMAL_PARSE_ERROR)
    if neg:
        return -val
    return val


def _parse_decimal_str(input: String) raises -> Decimal:
    if _n(input) == 0:
        raise Error(DECIMAL_PARSE_ERROR)
    var bs = _bytes_of(input)
    var sign = Sign.Unsigned
    var start = 0
    if bs[0] == 45:
        sign = Sign.Negative
        start = 1
    elif bs[0] == 43:
        sign = Sign.Positive
        start = 1
    var rest = _sub(input, start, _n(bs))
    if _n(rest) == 0:
        raise Error(DECIMAL_PARSE_ERROR)

    var rb = _bytes_of(rest)
    var e_idx = -1
    for i in range(_n(rb)):
        if rb[i] == 101 or rb[i] == 69:
            e_idx = i
            break
    var mantissa = rest
    var has_exp = False
    var exp = 0
    if e_idx >= 0:
        mantissa = _sub(rest, 0, e_idx)
        exp = _parse_exponent(_sub(rest, e_idx + 1, _n(rb)))
        has_exp = True
    if _n(mantissa) == 0:
        raise Error(DECIMAL_PARSE_ERROR)

    var int_raw = mantissa
    var frac_raw = String("")
    var mb = _bytes_of(mantissa)
    var dot = -1
    for i in range(_n(mb)):
        if mb[i] == 46:
            dot = i
            break
    if dot >= 0:
        int_raw = _sub(mantissa, 0, dot)
        frac_raw = _sub(mantissa, dot + 1, _n(mb))
        if _n(frac_raw) == 0 or _has_dot(frac_raw):
            raise Error(DECIMAL_PARSE_ERROR)

    if not _all_digits(int_raw) or not _all_digits(frac_raw) or (_n(int_raw) == 0 and _n(frac_raw) == 0):
        raise Error(DECIMAL_PARSE_ERROR)

    var int_or_zero = int_raw
    if _n(int_raw) == 0:
        int_or_zero = String("0")
    if not has_exp or exp == 0:
        # Preserve explicit leading integer zeros ("001.20", "000", "007").
        return _build(sign, int_or_zero, frac_raw)

    # All-zero mantissas ignore the exponent; otherwise shift the significant digits.
    var digits = int_raw + frac_raw
    var first_nz = _first_non_zero(digits)
    if first_nz < 0:
        return _build(sign, int_or_zero, frac_raw)
    var last_nz = _last_non_zero(digits)
    var sig = _sub(digits, first_nz, last_nz + 1)

    var mag = _n(int_raw) - 1 - first_nz + exp
    var low = mag - (_n(sig) - 1)
    if low >= 0:
        return _build(sign, sig + _zeros(low), String(""))
    elif mag < 0:
        return _build(sign, String("0"), _zeros(-mag - 1) + sig)
    else:
        var split = mag + 1
        return _build(sign, _sub(sig, 0, split), _sub(sig, split, _n(sig)))


def _f64_fixed(a: Float64) -> Tuple[String, String]:
    """Shortest round-trip digits of a finite `a >= 0` in fixed notation, as (int, frac) with no
    trailing fraction zeros. Mojo's `String(Float64)` is shortest but may use an exponent."""
    var s = String(a)
    var sb = _bytes_of(s)
    var e_idx = -1
    for i in range(_n(sb)):
        if sb[i] == 101:
            e_idx = i
            break
    var mant = s
    var exp = 0
    if e_idx >= 0:
        mant = _sub(s, 0, e_idx)
        var ebytes = _sub(s, e_idx + 1, _n(sb))
        var neg = False
        var start = 0
        var eb = _bytes_of(ebytes)
        if _n(eb) > 0 and eb[0] == 45:
            neg = True
            start = 1
        elif _n(eb) > 0 and eb[0] == 43:
            start = 1
        var v = 0
        for b in _sub(ebytes, start, _n(eb)).as_bytes():
            v = v * 10 + (Int(b) - 48)
        exp = -v if neg else v

    var digits = List[UInt8]()
    var dot_pos = -1
    for b in mant.as_bytes():
        if b == 46:
            dot_pos = _n(digits)
        else:
            digits.append(b)
    if dot_pos < 0:
        dot_pos = _n(digits)
    var point = dot_pos + exp
    var ds = String(unsafe_from_utf8=digits)
    var int_part: String
    var frac_part: String
    if point <= 0:
        int_part = String("0")
        frac_part = _zeros(-point) + ds
    elif point >= _n(digits):
        int_part = ds + _zeros(point - _n(digits))
        frac_part = String("")
    else:
        int_part = _sub(ds, 0, point)
        frac_part = _sub(ds, point, _n(digits))
    int_part = _trim_leading_zeros(int_part)
    frac_part = _trim_trailing_zeros(frac_part)
    return (int_part, frac_part)


struct Decimal(Copyable, Defaultable, Equatable):
    """A decimal number that keeps its text: sign, integer digits, exact scale and trailing zeros."""

    var text: String
    var fraction_digits: UInt32

    def __init__(out self):
        self.text = String("0")
        self.fraction_digits = 0

    def __init__(out self, text: String, fraction_digits: UInt32):
        self.text = text
        self.fraction_digits = fraction_digits

    def __eq__(self, other: Decimal) -> Bool:
        return self.text == other.text and self.fraction_digits == other.fraction_digits

    def __str__(self) -> String:
        return self.text

    @staticmethod
    def from_int(value: Int) -> Decimal:
        return Decimal(String(value), 0)

    @staticmethod
    def from_uint(value: UInt64) -> Decimal:
        return Decimal(String(value), 0)

    @staticmethod
    def try_from_str(s: String) raises -> Decimal:
        return _parse_decimal_str(s)

    @staticmethod
    def try_from_utf8(input: List[UInt8]) raises -> Decimal:
        for b in input:
            if b >= 128:
                raise Error(DECIMAL_PARSE_ERROR)
        return _parse_decimal_str(String(unsafe_from_utf8=input))

    @staticmethod
    def try_from_f64(n: Float64, precision: FloatPrecision) raises -> Decimal:
        if precision == FloatPrecision.RoundTrip:
            return Decimal.try_from_f64_round_trip(n)
        raise Error(DECIMAL_PARSE_ERROR)

    @staticmethod
    def try_from_f64_round_trip(n: Float64) raises -> Decimal:
        """Shortest round-trip text of a finite `n`; `-0` keeps its sign. NaN and infinities raise."""
        if not (n - n == 0.0):
            raise Error(DECIMAL_PARSE_ERROR)
        var negative = n < 0.0 or (n == 0.0 and 1.0 / n < 0.0)
        var sign = Sign.Negative if negative else Sign.Unsigned
        var a = -n if n < 0.0 else n + 0.0
        var parts = _f64_fixed(a)
        return _build(sign, parts[0], parts[1])

    def sign(self) -> Sign:
        var bs = _bytes_of(self.text)
        if _n(bs) > 0 and bs[0] == 45:
            return Sign.Negative
        if _n(bs) > 0 and bs[0] == 43:
            return Sign.Positive
        return Sign.Unsigned

    def set_sign(mut self, sign: Sign):
        var parts = _split_point(_unsigned(self.text))
        self = _build(sign, parts[0], parts[1])

    def absolute(self) -> Decimal:
        var parts = _split_point(_unsigned(self.text))
        return _build(Sign.Unsigned, parts[0], parts[1])

    def round(mut self, position: Int):
        self.round_with_mode(position, RoundMode.HalfExpand)

    def round_half_expand(mut self, position: Int):
        self.round_with_mode(position, RoundMode.HalfExpand)

    def trunc(mut self, position: Int):
        self.round_with_mode(position, RoundMode.Trunc)

    def ceil(mut self, position: Int):
        self.round_with_mode(position, RoundMode.Ceil)

    def floor(mut self, position: Int):
        self.round_with_mode(position, RoundMode.Floor)

    def round_with_mode(mut self, position: Int, mode: RoundMode):
        var sign = self.sign()
        var parts = _split_point(_unsigned(self.text))
        var int_part = parts[0]
        var frac_part = parts[1]
        var is_neg = sign == Sign.Negative

        if position <= 0:
            var keep = -position
            if _n(frac_part) <= keep:
                return
            var fb = _bytes_of(frac_part)
            var first_disc = fb[keep]
            var any_nonzero = _any_non_zero(_sub(frac_part, keep, _n(fb)))
            var round_up = _should_increment(mode, is_neg, first_disc, any_nonzero)
            var digits = List[UInt8]()
            for b in int_part.as_bytes():
                digits.append(b)
            for i in range(keep):
                digits.append(fb[i])
            if round_up:
                _increment(digits)
            var point = _n(digits) - keep
            var text = String(unsafe_from_utf8=digits)
            self = _build(sign, _sub(text, 0, point), _sub(text, point, _n(text)))
            return

        var drop_int = position
        var frac_nonzero = _any_non_zero(frac_part)
        var ib = _bytes_of(int_part)
        var keep_int: Int
        var first_disc: UInt8
        var any_nonzero: Bool
        if _n(ib) < drop_int:
            keep_int = 0
            first_disc = 48
            any_nonzero = frac_nonzero or _any_non_zero(int_part)
        else:
            keep_int = _n(ib) - drop_int
            first_disc = ib[keep_int]
            any_nonzero = frac_nonzero or _any_non_zero(_sub(int_part, keep_int, _n(ib)))
        var round_up = _should_increment(mode, is_neg, first_disc, any_nonzero)
        var digits = List[UInt8]()
        for i in range(keep_int):
            digits.append(ib[i])
        if round_up:
            if _n(digits) == 0:
                digits.append(UInt8(49))
            else:
                _increment(digits)
        if _n(digits) == 0:
            self = _build(sign, String("0"), String(""))
            return
        for _ in range(drop_int):
            digits.append(UInt8(48))
        self = _build(sign, String(unsafe_from_utf8=digits), String(""))

    def trim_end(mut self):
        if self.fraction_digits == 0:
            return
        var sign = self.sign()
        var parts = _split_point(_unsigned(self.text))
        var trimmed = _trim_trailing_zeros(parts[1])
        if _n(trimmed) != _n(parts[1]):
            self = _build(sign, parts[0], trimmed)

    def multiply_pow10(mut self, delta: Int):
        """Shifts the point by `delta` places, clamping the shift so the digit count stays within `MAX_SCALE`."""
        if delta == 0:
            return
        var parts = _split_point(_unsigned(self.text))
        var int_len = _n(parts[0])
        var frac_len = _n(parts[1])
        var clamped = delta
        if delta > 0:
            if int_len + delta > MAX_SCALE:
                clamped = MAX_SCALE - int_len if MAX_SCALE > int_len else 0
        else:
            if frac_len - delta > MAX_SCALE:
                clamped = -(MAX_SCALE - frac_len if MAX_SCALE > frac_len else 0)
        _ = self.apply_pow10(clamped)

    def checked_multiply_pow10(mut self, delta: Int) -> Bool:
        """Shifts the point by `delta`; returns False and leaves `self` unchanged if the digit count would exceed `MAX_SCALE`."""
        var parts = _split_point(_unsigned(self.text))
        if delta > 0:
            if _n(parts[0]) + delta > MAX_SCALE:
                return False
        elif delta < 0:
            if _n(parts[1]) - delta > MAX_SCALE:
                return False
        return self.apply_pow10(delta)

    def apply_pow10(mut self, delta: Int) -> Bool:
        if delta == 0:
            return True
        var sign = self.sign()
        var parts = _split_point(_unsigned(self.text))
        var int_part = parts[0]
        var frac_part = parts[1]
        var next: Decimal
        if delta > 0:
            var shift = delta
            if shift < _n(frac_part):
                var combined = int_part + _sub(frac_part, 0, shift)
                var new_int = combined
                if int_part == "0":
                    new_int = _trim_leading_zeros(combined)
                next = _build(sign, new_int, _sub(frac_part, shift, _n(frac_part)))
            else:
                var pad = shift - _n(frac_part)
                var combined = int_part + frac_part + _zeros(pad)
                var new_int = combined
                if int_part == "0":
                    new_int = _trim_leading_zeros(combined)
                next = _build(sign, new_int, String(""))
        else:
            var shift = -delta
            if shift < _n(int_part):
                var split = _n(int_part) - shift
                var new_frac = _sub(int_part, split, _n(int_part)) + frac_part
                next = _build(sign, _sub(int_part, 0, split), new_frac)
            else:
                var pad = shift - _n(int_part)
                var new_frac = _zeros(pad) + int_part + frac_part
                next = _build(sign, String("0"), new_frac)
        self = next^
        return True

    def is_zero(self) -> Bool:
        for b in self.text.as_bytes():
            if not (b == 48 or b == 46 or b == 45 or b == 43):
                return False
        return True

    def nonzero_magnitude_start(self) -> Int:
        """Base-10 magnitude of the most significant nonzero digit, or 0 when zero (saturates to Int16)."""
        var parts = _split_point(_unsigned(self.text))
        var idx = _first_non_zero(parts[0])
        var mag: Int
        if idx >= 0:
            mag = _n(parts[0]) - 1 - idx
        else:
            idx = _first_non_zero(parts[1])
            if idx >= 0:
                mag = -(idx + 1)
            else:
                return 0
        return min(max(mag, -32768), 32767)

    def nonzero_magnitude_end(self) -> Int:
        """Base-10 magnitude of the least significant nonzero digit, or 0 when zero (saturates to Int16)."""
        var parts = _split_point(_unsigned(self.text))
        var idx = _last_non_zero(parts[1])
        var mag: Int
        if idx >= 0:
            mag = -(idx + 1)
        else:
            idx = _last_non_zero(parts[0])
            if idx >= 0:
                mag = _n(parts[0]) - 1 - idx
            else:
                return 0
        return min(max(mag, -32768), 32767)
