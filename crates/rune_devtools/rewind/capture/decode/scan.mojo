# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-devtools/src/rewind/capture/decode/scan.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Zero-DOM RFC 8259 streaming JSON cursor for bounded `.runecap` decoding.

Deviations from upstream:
- Upstream borrows the payload (`&'a [u8]`) and returns `Cow<'a, str>`. Here the cursor owns a copy of the bytes
  and every string result is an owned value.
- No closures in Mojo 1.3, so `parse_object` / `parse_array_bounded` become explicit iteration helpers
  (`object_begin` / `object_key` / `object_next`, `array_begin` / `array_limit` / `array_next`). The caller runs the
  loop that upstream runs inside the closure, with the same checks and error messages in the same order.
- Upstream `new` validates UTF-8 and reports the `Utf8Error` text. This port does not validate (the golden driver
  feeds only valid UTF-8).
- `f32` overflow uses Mojo's float-to-string for the value in its message; the golden never reaches that path.
"""

from std.math import isfinite
from std.memory import bitcast

comptime MAX_JSON_DEPTH = 64
comptime MAX_ESCAPED_KEY_BYTES = 128
comptime U64_MAX = 0xFFFFFFFFFFFFFFFF
comptime I64_MAX_MAG = 0x7FFFFFFFFFFFFFFF
comptime I64_MIN_MAG = 0x8000000000000000


def at_byte(what: String, pos: Int) -> String:
    return what + " at byte " + String(pos)


def byte_str(b: Int) -> String:
    var l = List[UInt8]()
    l.append(UInt8(b))
    return String(unsafe_from_utf8=l)


def is_digit(b: Int) -> Bool:
    return b >= 48 and b <= 57


def append_codepoint(mut out: List[UInt8], cp: Int):
    if cp < 0x80:
        out.append(UInt8(cp))
    elif cp < 0x800:
        out.append(UInt8(0xC0 | (cp >> 6)))
        out.append(UInt8(0x80 | (cp & 0x3F)))
    elif cp < 0x10000:
        out.append(UInt8(0xE0 | (cp >> 12)))
        out.append(UInt8(0x80 | ((cp >> 6) & 0x3F)))
        out.append(UInt8(0x80 | (cp & 0x3F)))
    else:
        out.append(UInt8(0xF0 | (cp >> 18)))
        out.append(UInt8(0x80 | ((cp >> 12) & 0x3F)))
        out.append(UInt8(0x80 | ((cp >> 6) & 0x3F)))
        out.append(UInt8(0x80 | (cp & 0x3F)))


def codepoint_len(cp: Int) -> Int:
    if cp < 0x80:
        return 1
    elif cp < 0x800:
        return 2
    elif cp < 0x10000:
        return 3
    return 4


def hex_digit(b: Int) -> Int:
    if b >= 48 and b <= 57:
        return b - 48
    if b >= 97 and b <= 102:
        return b - 97 + 10
    if b >= 65 and b <= 70:
        return b - 65 + 10
    return -1


def duplicate_field(field: String) -> String:
    return 'duplicate field "' + field + '"'


def missing_field(field: String) -> String:
    return 'missing field "' + field + '"'


struct JsonCursor(Movable):
    var src: List[UInt8]
    var pos: Int
    var depth: Int

    def __init__(out self, var bytes: List[UInt8]):
        self.src = bytes^
        self.pos = 0
        self.depth = 0

    def at(self, i: Int) -> Int:
        """Byte at `i` as Int, or -1 past the end (upstream `src.get(i)` returning None)."""
        if i < 0 or i >= len(self.src):
            return -1
        return Int(self.src[i])

    def skip_ws(mut self):
        while True:
            var b = self.at(self.pos)
            if b == 32 or b == 9 or b == 13 or b == 10:
                self.pos += 1
            else:
                break

    def peek(mut self) -> Int:
        self.skip_ws()
        return self.at(self.pos)

    def expect_byte(mut self, expected: Int, ctx: String) raises:
        if self.peek() == expected:
            self.pos += 1
            return
        raise Error("expected '" + byte_str(expected) + "' in " + ctx + " at byte " + String(self.pos))

    def starts_with(self, lit: String) -> Bool:
        var lb = lit.as_bytes()
        for i in range(len(lb)):
            if self.at(self.pos + i) != Int(lb[i]):
                return False
        return True

    def enter_container(mut self) raises:
        if self.depth >= MAX_JSON_DEPTH:
            raise Error("JSON nesting depth exceeds limit " + String(MAX_JSON_DEPTH))
        self.depth += 1

    def leave_container(mut self):
        if self.depth > 0:
            self.depth -= 1

    def finish(mut self) raises:
        self.skip_ws()
        if self.pos != len(self.src):
            raise Error(at_byte("trailing characters after JSON payload", self.pos))

    def parse_null(mut self) raises -> Bool:
        """Consumes `null` and returns True, or leaves the cursor unchanged and returns False."""
        if self.peek() != 110:  # 'n'
            return False
        if self.starts_with("null"):
            self.pos += 4
            return True
        raise Error(at_byte("invalid literal", self.pos))

    def parse_bool(mut self) raises -> Bool:
        var b = self.peek()
        if b == 116 and self.starts_with("true"):  # 't'
            self.pos += 4
            return True
        if b == 102 and self.starts_with("false"):  # 'f'
            self.pos += 5
            return False
        raise Error(at_byte("expected boolean", self.pos))

    def parse_hex4(mut self) raises -> Int:
        var end = self.pos + 4
        if end > len(self.src):
            raise Error("truncated \\u escape in JSON string")
        var val = 0
        for i in range(self.pos, end):
            var d = hex_digit(Int(self.src[i]))
            if d < 0:
                raise Error(at_byte("invalid hex digit in \\u escape", self.pos))
            val = (val << 4) | d
        self.pos = end
        return val

    def parse_escape(mut self) raises -> Int:
        """Returns the decoded code point of one escape (the backslash is already consumed)."""
        var esc = self.at(self.pos)
        if esc < 0:
            raise Error("unterminated JSON string escape")
        self.pos += 1
        if esc == 34:  # "
            return 34
        if esc == 92:  # backslash
            return 92
        if esc == 47:  # /
            return 47
        if esc == 98:  # b
            return 8
        if esc == 102:  # f
            return 12
        if esc == 110:  # n
            return 10
        if esc == 114:  # r
            return 13
        if esc == 116:  # t
            return 9
        if esc == 117:  # u
            var hi = self.parse_hex4()
            if hi >= 0xD800 and hi <= 0xDBFF:
                if not self.starts_with("\\u"):
                    raise Error("unpaired high UTF-16 surrogate in JSON string")
                self.pos += 2
                var lo = self.parse_hex4()
                if not (lo >= 0xDC00 and lo <= 0xDFFF):
                    raise Error("invalid low UTF-16 surrogate in JSON string")
                return 0x10000 + (((hi - 0xD800) << 10) | (lo - 0xDC00))
            if hi >= 0xDC00 and hi <= 0xDFFF:
                raise Error("unpaired low UTF-16 surrogate in JSON string")
            return hi
        raise Error(at_byte("invalid JSON string escape", self.pos))

    def parse_string_cow(mut self, max_escaped_len: Int) raises -> Tuple[Bool, List[UInt8]]:
        """Decodes one string. Returns (False, _) when the decoded bytes exceed `max_escaped_len` (-1 = no cap)."""
        self.expect_byte(34, "string")
        var start = self.pos
        var n = len(self.src)
        while self.pos < n:
            var b = Int(self.src[self.pos])
            if b == 34:
                var out = List[UInt8]()
                for i in range(start, self.pos):
                    out.append(self.src[i])
                self.pos += 1
                return (True, out^)
            if b == 92:
                var overflowed = max_escaped_len >= 0 and (self.pos - start) > max_escaped_len
                var out = List[UInt8]()
                if not overflowed:
                    for i in range(start, self.pos):
                        out.append(self.src[i])
                while True:
                    var cur = self.at(self.pos)
                    if cur < 0:
                        raise Error("unterminated JSON string")
                    if cur == 34:
                        self.pos += 1
                        return (not overflowed, out^)
                    if cur == 92:
                        self.pos += 1
                        var cp = self.parse_escape()
                        if not overflowed:
                            if max_escaped_len >= 0 and len(out) + codepoint_len(cp) > max_escaped_len:
                                overflowed = True
                            else:
                                append_codepoint(out, cp)
                        continue
                    var chunk_start = self.pos
                    while self.pos < n:
                        var c = Int(self.src[self.pos])
                        if c == 34 or c == 92:
                            break
                        if c < 0x20:
                            raise Error("unescaped control character in JSON string")
                        self.pos += 1
                    if not overflowed:
                        var chunk_len = self.pos - chunk_start
                        if max_escaped_len >= 0 and len(out) + chunk_len > max_escaped_len:
                            overflowed = True
                        else:
                            for i in range(chunk_start, self.pos):
                                out.append(self.src[i])
            if b < 0x20:
                raise Error("unescaped control character in JSON string")
            self.pos += 1
        raise Error("unterminated JSON string")

    def skip_string(mut self) raises:
        self.expect_byte(34, "string")
        while True:
            var b = self.at(self.pos)
            if b < 0:
                break
            if b == 34:
                self.pos += 1
                return
            if b == 92:
                self.pos += 1
                _ = self.parse_escape()
                continue
            if b < 0x20:
                raise Error("unescaped control character in JSON string")
            self.pos += 1
        raise Error("unterminated JSON string")

    def parse_string(mut self) raises -> String:
        var r = self.parse_string_cow(-1)
        return String(unsafe_from_utf8=r[1])

    def parse_opt_string(mut self) raises -> Optional[String]:
        if self.parse_null():
            return None
        return Optional[String](self.parse_string())

    def scan_number_slice(mut self) raises -> String:
        self.skip_ws()
        var start = self.pos
        if self.at(self.pos) == 45:  # '-'
            self.pos += 1
        var b = self.at(self.pos)
        if b == 48:  # '0'
            self.pos += 1
            if is_digit(self.at(self.pos)):
                raise Error(at_byte("leading zero in JSON number", start))
        elif b >= 49 and b <= 57:
            self.pos += 1
            while is_digit(self.at(self.pos)):
                self.pos += 1
        else:
            raise Error(at_byte("expected JSON number", start))
        if self.at(self.pos) == 46:  # '.'
            self.pos += 1
            if not is_digit(self.at(self.pos)):
                raise Error(at_byte("invalid fraction in JSON number", start))
            while is_digit(self.at(self.pos)):
                self.pos += 1
        var e = self.at(self.pos)
        if e == 101 or e == 69:  # e E
            self.pos += 1
            var sign = self.at(self.pos)
            if sign == 43 or sign == 45:  # + -
                self.pos += 1
            if not is_digit(self.at(self.pos)):
                raise Error(at_byte("invalid exponent in JSON number", start))
            while is_digit(self.at(self.pos)):
                self.pos += 1
        var out = List[UInt8]()
        for i in range(start, self.pos):
            out.append(self.src[i])
        return String(unsafe_from_utf8=out)

    def parse_u64(mut self) raises -> UInt64:
        var s = self.scan_number_slice()
        var err = Error('expected unsigned integer, got "' + s + '"')
        var v: UInt64 = 0
        for b in s.as_bytes():
            if not is_digit(Int(b)):
                raise err^
            var d = UInt64(Int(b) - 48)
            if v > (UInt64(U64_MAX) - d) // 10:
                raise err^
            v = v * 10 + d
        return v

    def parse_u32(mut self) raises -> UInt32:
        var v = self.parse_u64()
        if v > 0xFFFFFFFF:
            raise Error("integer " + String(v) + " overflows u32")
        return UInt32(v)

    def parse_i64(mut self) raises -> Int64:
        var s = self.scan_number_slice()
        var err = Error('expected signed integer, got "' + s + '"')
        var neg = False
        var digits = s.as_bytes()
        var first = 0
        if len(digits) > 0 and Int(digits[0]) == 45:
            neg = True
            first = 1
        var limit = UInt64(I64_MIN_MAG) if neg else UInt64(I64_MAX_MAG)
        var mag: UInt64 = 0
        for i in range(first, len(digits)):
            var b = Int(digits[i])
            if not is_digit(b):
                raise err^
            var d = UInt64(b - 48)
            if mag > (limit - d) // 10:
                raise err^
            mag = mag * 10 + d
        if neg:
            if mag == UInt64(I64_MIN_MAG):
                return Int64(-9223372036854775807) - 1
            return -Int64(mag)
        return Int64(mag)

    def parse_i32(mut self) raises -> Int32:
        var v = self.parse_i64()
        if v < -2147483648 or v > 2147483647:
            raise Error("integer " + String(v) + " overflows i32")
        return Int32(v)

    def parse_f64(mut self) raises -> Float64:
        var s = self.scan_number_slice()
        var v = atof(s)
        if not isfinite(v):
            raise Error('non-finite number "' + s + '"')
        return v

    def parse_f32(mut self) raises -> Float32:
        var v = self.parse_f64()
        var f = Float32(v)
        if not isfinite(f):
            raise Error("number " + String(v) + " overflows finite f32")
        return f

    def object_begin(mut self, ctx: String) raises -> Bool:
        """Consumes `{` and enters it. Returns False for an empty object (already closed)."""
        self.expect_byte(123, ctx)
        self.enter_container()
        if self.peek() == 125:  # '}'
            self.pos += 1
            self.leave_container()
            return False
        return True

    def object_key(mut self, ctx: String) raises -> Tuple[Bool, String]:
        """Reads `"key":`. Returns (False, _) when the key is too long to buffer; the caller then skips the value."""
        var kr = self.parse_string_cow(MAX_ESCAPED_KEY_BYTES)
        self.expect_byte(58, ctx)  # ':'
        if kr[0]:
            return (True, String(unsafe_from_utf8=kr[1]))
        return (False, String(""))

    def object_next(mut self, ctx: String) raises -> Bool:
        """After an entry's value: returns True on `,` (another entry follows), False on `}` (object closed)."""
        var b = self.peek()
        if b == 44:  # ','
            self.pos += 1
            return True
        if b == 125:  # '}'
            self.pos += 1
            self.leave_container()
            return False
        raise Error("expected ',' or '}' in " + ctx)

    def array_begin(mut self, ctx: String) raises -> Bool:
        """Consumes `[` and enters it. Returns False for an empty array (already closed)."""
        self.expect_byte(91, ctx)
        self.enter_container()
        if self.peek() == 93:  # ']'
            self.pos += 1
            self.leave_container()
            return False
        return True

    def array_limit(self, ctx: String, count: Int, max: Int) raises:
        if count >= max:
            raise Error(ctx + " length exceeds limit " + String(max))

    def array_next(mut self, ctx: String) raises -> Bool:
        """After an item: returns True on `,`, False on `]` (array closed)."""
        var b = self.peek()
        if b == 44:
            self.pos += 1
            return True
        if b == 93:
            self.pos += 1
            self.leave_container()
            return False
        raise Error("expected ',' or ']' in " + ctx)

    def skip_value(mut self) raises:
        """Skips any valid JSON value while enforcing MAX_JSON_DEPTH."""
        var b = self.peek()
        if b == 34:
            self.skip_string()
        elif b == 123:  # '{'
            self.pos += 1
            self.enter_container()
            if self.peek() == 125:
                self.pos += 1
                self.leave_container()
                return
            while True:
                self.skip_string()
                self.expect_byte(58, "skipped object")
                self.skip_value()
                var sep = self.peek()
                if sep == 44:
                    self.pos += 1
                elif sep == 125:
                    self.pos += 1
                    break
                else:
                    raise Error("expected ',' or '}' in skipped object")
            self.leave_container()
        elif b == 91:  # '['
            self.pos += 1
            self.enter_container()
            if self.peek() == 93:
                self.pos += 1
                self.leave_container()
                return
            while True:
                self.skip_value()
                var sep = self.peek()
                if sep == 44:
                    self.pos += 1
                elif sep == 93:
                    self.pos += 1
                    break
                else:
                    raise Error("expected ',' or ']' in skipped array")
            self.leave_container()
        elif b == 116 or b == 102:  # t f
            _ = self.parse_bool()
        elif b == 110:  # n
            if not self.parse_null():
                raise Error(at_byte("invalid literal", self.pos))
        elif b == 45 or is_digit(b):
            _ = self.scan_number_slice()
        else:
            raise Error(at_byte("unexpected token in JSON", self.pos))


def ensure_unset[T: Copyable & Deinitable](slot: Optional[T], field: String) raises:
    if slot:
        raise Error(duplicate_field(field))


def set_once[T: Copyable & Deinitable](mut slot: Optional[T], val: T, field: String) raises:
    if slot:
        raise Error(duplicate_field(field))
    slot = Optional[T](val.copy())


def req[T: Copyable & Deinitable](slot: Optional[T], field: String) raises -> T:
    if slot:
        return slot.value().copy()
    raise Error(missing_field(field))
