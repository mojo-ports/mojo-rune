# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/capture/scan.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Zero-DOM RFC 8259 streaming JSON cursor for bounded `.runecap` decoding.

Deviations from Rust:
- Mojo 1.3 has no closures, so the callback helpers (`parse_object`, `parse_array_bounded`,
  `skip_value` with callbacks) become iterator-style calls: `seq_open` / `seq_next` for containers,
  `object_key` for an object key (None when an escaped key is over the cap: caller then calls
  `skip_value`), and `check_array_index` for the element cap.
- `Result<T, String>` becomes `raises` with the same message text.
- Strings are owned `String`s. Cow borrowing is not modelled: `Optional[String]` is empty when the
  escaped-length cap overflowed.
- `Option<usize>` caps are `Int` with -1 meaning no cap.
- Rust's `{v}` Display of the f64 in the f32-overflow message is replaced by the source number text."""

comptime MAX_JSON_DEPTH: Int = 64
comptime MAX_ESCAPED_KEY_BYTES: Int = 128
comptime U64_MAX: UInt64 = 0xFFFF_FFFF_FFFF_FFFF
comptime I64_MAX_MAG: UInt64 = 0x7FFF_FFFF_FFFF_FFFF


def _chr(b: Int) -> String:
    """One ASCII byte as a String (for error text)."""
    var buf = List[UInt8]()
    buf.append(UInt8(b))
    return String(unsafe_from_utf8=Span(buf))


def _bytes_to_string(src: List[UInt8], start: Int, end: Int) -> String:
    var buf = List[UInt8]()
    for i in range(start, end):
        buf.append(src[i])
    return String(unsafe_from_utf8=Span(buf))


def _push_cp(mut out: List[UInt8], cp: Int):
    """Appends the UTF-8 encoding of a Unicode scalar value."""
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


def validate_utf8(src: List[UInt8], what: String) raises:
    """Checks UTF-8 validity with the messages of Rust's `Utf8Error` display."""
    var n = len(src)
    var i = 0
    while i < n:
        var b = Int(src[i])
        if b < 0x80:
            i += 1
            continue
        var need: Int
        var lo = 0x80
        var hi = 0xBF
        if b >= 0xC2 and b <= 0xDF:
            need = 1
        elif b == 0xE0:
            need = 2
            lo = 0xA0
        elif b == 0xED:
            need = 2
            hi = 0x9F
        elif b >= 0xE1 and b <= 0xEF:
            need = 2
        elif b == 0xF0:
            need = 3
            lo = 0x90
        elif b == 0xF4:
            need = 3
            hi = 0x8F
        elif b >= 0xF1 and b <= 0xF3:
            need = 3
        else:
            raise Error(
                "invalid UTF-8 in JSON " + what + ": invalid utf-8 sequence of 1 bytes from index "
                + String(i)
            )
        # Walk the valid prefix: first continuation byte has its own range, the rest 0x80..0xBF.
        var k = 0
        while k < need:
            if i + 1 + k >= n:
                raise Error(
                    "invalid UTF-8 in JSON " + what + ": incomplete utf-8 byte sequence from index "
                    + String(i)
                )
            var c = Int(src[i + 1 + k])
            var ok_lo = lo if k == 0 else 0x80
            var ok_hi = hi if k == 0 else 0xBF
            if c < ok_lo or c > ok_hi:
                raise Error(
                    "invalid UTF-8 in JSON " + what + ": invalid utf-8 sequence of "
                    + String(k + 1) + " bytes from index " + String(i)
                )
            k += 1
        i += need + 1


def _push_capped(
    mut buf: List[UInt8], piece: List[UInt8], limit: Int, mut overflowed: Bool
):
    """Appends `piece` unless that would grow `buf` past `limit` (-1: no cap); then latches."""
    if overflowed:
        return
    if limit >= 0 and len(buf) + len(piece) > limit:
        overflowed = True
    else:
        for b in piece:
            buf.append(b)


def _hex_val(b: Int) -> Int:
    if b >= 48 and b <= 57:
        return b - 48
    if b >= 97 and b <= 102:
        return b - 87
    if b >= 65 and b <= 70:
        return b - 55
    return -1


struct JsonCursor(Movable):
    """Streaming RFC 8259 JSON parser over a validated UTF-8 byte list."""

    var src: List[UInt8]
    var pos: Int
    var depth: Int

    def __init__(out self, var bytes: List[UInt8]) raises:
        validate_utf8(bytes, "payload")
        self.src = bytes^
        self.pos = 0
        self.depth = 0

    def _at(self, i: Int) -> Int:
        """Byte at i, or -1 past the end."""
        if i < len(self.src):
            return Int(self.src[i])
        return -1

    def skip_ws(mut self):
        while self.pos < len(self.src):
            var b = self.src[self.pos]
            if b == 32 or b == 9 or b == 13 or b == 10:
                self.pos += 1
            else:
                break

    def peek(mut self) -> Int:
        """Next non-whitespace byte, or -1 at end."""
        self.skip_ws()
        return self._at(self.pos)

    def lit(mut self, word: String) -> Bool:
        """Consumes `word` if the raw input continues with it."""
        var w = word.as_bytes()
        var m = len(w)
        if self.pos + m > len(self.src):
            return False
        for i in range(m):
            if self.src[self.pos + i] != w[i]:
                return False
        self.pos += m
        return True

    def digits(mut self) -> Int:
        """Consumes a run of ASCII digits and returns how many there were."""
        var start = self.pos
        while self.pos < len(self.src) and self.src[self.pos] >= 48 and self.src[self.pos] <= 57:
            self.pos += 1
        return self.pos - start

    def expect_byte(mut self, expected: Int, ctx: String) raises:
        if self.peek() != expected:
            raise Error(
                "expected '" + _chr(expected) + "' in " + ctx + " at byte " + String(self.pos)
            )
        self.pos += 1

    def finish(mut self) raises:
        self.skip_ws()
        if self.pos != len(self.src):
            raise Error("trailing characters after JSON payload at byte " + String(self.pos))

    def parse_null(mut self) raises -> Bool:
        """Consumes `null` and returns True, or leaves the cursor unchanged and returns False."""
        var c = self.peek()
        if c == 110:
            if self.lit("null"):
                return True
            raise Error("invalid literal at byte " + String(self.pos))
        return False

    def parse_bool(mut self) raises -> Bool:
        var c = self.peek()
        if c == 116 and self.lit("true"):
            return True
        if c == 102 and self.lit("false"):
            return False
        raise Error("expected boolean at byte " + String(self.pos))

    def _parse_hex4(mut self) raises -> Int:
        if self.pos + 4 > len(self.src):
            raise Error("truncated \\u escape in JSON string")
        var val = 0
        for i in range(4):
            var d = _hex_val(Int(self.src[self.pos + i]))
            if d < 0:
                raise Error("invalid hex digit in \\u escape at byte " + String(self.pos))
            val = (val << 4) | d
        self.pos += 4
        return val

    def _parse_escape(mut self) raises -> Int:
        """Decodes one escape (after the backslash) and returns its code point."""
        if self.pos >= len(self.src):
            raise Error("unterminated JSON string escape")
        var esc = Int(self.src[self.pos])
        self.pos += 1
        if esc == 34 or esc == 92 or esc == 47:
            return esc
        if esc == 98:
            return 8
        if esc == 102:
            return 12
        if esc == 110:
            return 10
        if esc == 114:
            return 13
        if esc == 116:
            return 9
        if esc == 117:
            var hi = self._parse_hex4()
            if hi >= 0xD800 and hi <= 0xDBFF:
                if not self.lit("\\u"):
                    raise Error("unpaired high UTF-16 surrogate in JSON string")
                var lo = self._parse_hex4()
                if lo < 0xDC00 or lo > 0xDFFF:
                    raise Error("invalid low UTF-16 surrogate in JSON string")
                return 0x10000 + (((hi - 0xD800) << 10) | (lo - 0xDC00))
            if hi >= 0xDC00 and hi <= 0xDFFF:
                raise Error("unpaired low UTF-16 surrogate in JSON string")
            return hi
        raise Error("invalid JSON string escape at byte " + String(self.pos))

    def _parse_string_cow(mut self, max_escaped_len: Int) raises -> Optional[String]:
        """Parses a string. An escaped string is buffered up to `max_escaped_len` bytes (-1: no cap);
        past the cap the result is empty (None)."""
        self.expect_byte(34, "string")
        var start = self.pos
        var buf = List[UInt8]()
        var has_out = False
        var overflowed = False
        while self.pos < len(self.src):
            var b = Int(self.src[self.pos])
            if b != 34 and b != 92:
                if b < 0x20:
                    raise Error("unescaped control character in JSON string")
                self.pos += 1
                continue
            var chunk = List[UInt8]()
            for i in range(start, self.pos):
                chunk.append(self.src[i])
            self.pos += 1
            if b == 34:
                if not has_out:
                    return Optional[String](String(unsafe_from_utf8=Span(chunk)))
                _push_capped(buf, chunk, max_escaped_len, overflowed)
                if overflowed:
                    return Optional[String]()
                return Optional[String](String(unsafe_from_utf8=Span(buf)))
            has_out = True
            _push_capped(buf, chunk, max_escaped_len, overflowed)
            var cp = self._parse_escape()
            var enc = List[UInt8]()
            _push_cp(enc, cp)
            _push_capped(buf, enc, max_escaped_len, overflowed)
            start = self.pos
        raise Error("unterminated JSON string")

    def skip_string(mut self) raises:
        """Skips a string without keeping it: a zero cap never buffers a non-empty piece."""
        _ = self._parse_string_cow(0)

    def parse_string(mut self) raises -> String:
        var cow = self._parse_string_cow(-1)
        if not cow:
            raise Error("expected JSON string")
        return cow.value()

    def parse_opt_string(mut self) raises -> Optional[String]:
        if self.parse_null():
            return Optional[String]()
        return Optional[String](self.parse_string())

    def object_key(mut self, ctx: String) raises -> Optional[String]:
        """Object key and its ':'. None when an escaped key is over MAX_ESCAPED_KEY_BYTES: the
        caller must then `skip_value` the entry's value."""
        var key = self._parse_string_cow(MAX_ESCAPED_KEY_BYTES)
        self.expect_byte(58, ctx)
        return key^

    def _scan_number_slice(mut self) raises -> String:
        self.skip_ws()
        var start = self.pos
        _ = self.lit("-")
        var c = self._at(self.pos)
        if c == 48:
            self.pos += 1
            if self.digits() > 0:
                raise Error("leading zero in JSON number at byte " + String(start))
        elif c >= 49 and c <= 57:
            _ = self.digits()
        else:
            raise Error("expected JSON number at byte " + String(start))
        if self.lit(".") and self.digits() == 0:
            raise Error("invalid fraction in JSON number at byte " + String(start))
        if self.lit("e") or self.lit("E"):
            if not self.lit("+"):
                _ = self.lit("-")
            if self.digits() == 0:
                raise Error("invalid exponent in JSON number at byte " + String(start))
        return _bytes_to_string(self.src, start, self.pos)

    def parse_u64(mut self) raises -> UInt64:
        var s = self._scan_number_slice()
        var err = "expected unsigned integer, got \"" + s + "\""
        var v = UInt64(0)
        for b in s.as_bytes():
            if b < 48 or b > 57:
                raise Error(err)
            var d = UInt64(Int(b) - 48)
            if v > (U64_MAX - d) // 10:
                raise Error(err)
            v = v * 10 + d
        return v

    def parse_u32(mut self) raises -> UInt32:
        var v = self.parse_u64()
        if v > 0xFFFF_FFFF:
            raise Error("integer " + String(v) + " overflows u32")
        return UInt32(v)

    def parse_i64(mut self) raises -> Int64:
        var s = self._scan_number_slice()
        var err = "expected signed integer, got \"" + s + "\""
        var neg = s.as_bytes()[0] == 45
        var mag = UInt64(0)
        var limit = I64_MAX_MAG + 1 if neg else I64_MAX_MAG
        var start = 1 if neg else 0
        var bs = s.as_bytes()
        for i in range(start, len(bs)):
            var b = bs[i]
            if b < 48 or b > 57:
                raise Error(err)
            var d = UInt64(Int(b) - 48)
            if mag > (limit - d) // 10:
                raise Error(err)
            mag = mag * 10 + d
        if neg:
            if mag == I64_MAX_MAG + 1:
                return Int64(-9223372036854775807) - 1
            return -Int64(mag)
        return Int64(mag)

    def parse_i32(mut self) raises -> Int32:
        var v = self.parse_i64()
        if v < -2147483648 or v > 2147483647:
            raise Error("integer " + String(v) + " overflows i32")
        return Int32(v)

    def parse_f64(mut self) raises -> Float64:
        var s = self._scan_number_slice()
        var v: Float64
        try:
            v = Float64(s)
        except:
            raise Error("expected finite number, got \"" + s + "\"")
        if v - v != 0.0:
            raise Error("non-finite number \"" + s + "\"")
        return v

    def parse_f32(mut self) raises -> Float32:
        var s = self._scan_number_slice()
        var v: Float64
        try:
            v = Float64(s)
        except:
            raise Error("expected finite number, got \"" + s + "\"")
        if v - v != 0.0:
            raise Error("non-finite number \"" + s + "\"")
        var f = Float32(v)
        if f - f != 0.0:
            raise Error("number " + s + " overflows finite f32")
        return f

    def seq_open(mut self, open: Int, close: Int, ctx: String) raises -> Bool:
        """Opens a container. Returns True when it has at least one element (the cursor is then
        at the first element); an empty container is consumed here and returns False."""
        self.expect_byte(open, ctx)
        if self.depth >= MAX_JSON_DEPTH:
            raise Error("JSON nesting depth exceeds limit " + String(MAX_JSON_DEPTH))
        self.depth += 1
        if self.peek() != close:
            return True
        self.pos += 1
        self.depth = self.depth - 1 if self.depth > 0 else 0
        return False

    def seq_next(mut self, close: Int, ctx: String) raises -> Bool:
        """After an element: True when another element follows (',' consumed), False when the
        container closed (closer consumed)."""
        var c = self.peek()
        if c == 44:
            self.pos += 1
            return True
        if c == close:
            self.pos += 1
            self.depth = self.depth - 1 if self.depth > 0 else 0
            return False
        raise Error("expected ',' or '" + _chr(close) + "' in " + ctx)

    def check_array_index(self, i: Int, max: Int, ctx: String) raises:
        if i >= max:
            raise Error(ctx + " length exceeds limit " + String(max))

    def skip_value(mut self) raises:
        """Skips any valid JSON value without keeping it, enforcing MAX_JSON_DEPTH."""
        var c = self.peek()
        if c == 34:
            self.skip_string()
        elif c == 123:
            var more = self.seq_open(123, 125, "skipped object")
            while more:
                self.skip_string()
                self.expect_byte(58, "skipped object")
                self.skip_value()
                more = self.seq_next(125, "skipped object")
        elif c == 91:
            var more = self.seq_open(91, 93, "skipped array")
            while more:
                self.skip_value()
                more = self.seq_next(93, "skipped array")
        elif c == 116 or c == 102:
            _ = self.parse_bool()
        elif c == 110:
            _ = self.parse_null()
        elif c == 45 or (c >= 48 and c <= 57):
            _ = self._scan_number_slice()
        else:
            raise Error("unexpected token in JSON at byte " + String(self.pos))


def ensure_unset[T: Copyable & Deinitable](slot: Optional[T], field: String) raises:
    if slot:
        raise Error("duplicate field \"" + field + "\"")


def set_once[T: Copyable & Deinitable](mut slot: Optional[T], val: T, field: String) raises:
    if slot:
        raise Error("duplicate field \"" + field + "\"")
    slot = Optional[T](val.copy())


def req[T: Copyable & Deinitable](slot: Optional[T], field: String) raises -> T:
    if not slot:
        raise Error("missing field \"" + field + "\"")
    return slot.value().copy()
