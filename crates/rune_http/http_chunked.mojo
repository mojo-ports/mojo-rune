# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-http/src/chunked.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Streaming RFC 9112 section 7.1 chunked transfer-coding reader."""

from rune_http.http_error import IoError, IoErrorKind
from rune_http.http_headers import is_field_value_byte, is_ows, is_tchar
from rune_http.http_io import ByteReader

comptime DEFAULT_MAX_CHUNK_LINE_BYTES = 8 * 1024
comptime DEFAULT_MAX_TRAILER_BYTES = 64 * 1024
comptime INLINE_BUF_SIZE = 512


enum St(Copyable, ImplicitlyCopyable, Equatable):
    case SizeStart
    case SizeDigits
    case SizeBws
    case SizeExtNameStart
    case SizeExtName
    case SizeExtAfterName
    case SizeExtValStart
    case SizeExtToken
    case SizeExtQuoted
    case SizeExtQuotedEscape
    case SizeExtAfterQuoted
    case SizeLf
    case Data
    case DataCr
    case DataLf
    case TrailerLineStart
    case TrailerName
    case TrailerValue
    case TrailerLineLf
    case TrailerEndLf
    case Done
    case Failed


struct State(Copyable):
    """kind plus payload: value (chunk value / Data.remaining), len (size-line len / trailer
    total), line_len (trailer line length)."""

    var kind: St
    var value: UInt64
    var len: Int
    var line_len: Int

    def __init__(out self, kind: St, value: UInt64 = 0, len: Int = 0, line_len: Int = 0):
        self.kind = kind
        self.value = value
        self.len = len
        self.line_len = line_len


def hex_digit(b: UInt8) -> Int:
    if b >= 48 and b <= 57:
        return Int(b) - 48
    if b >= 97 and b <= 102:
        return Int(b) - 87
    if b >= 65 and b <= 70:
        return Int(b) - 55
    return -1


def sz(kind: St, value: UInt64, len: Int) -> State:
    return State(kind, value, len)


def step_byte(mut state: State, byte: UInt8, max_line: Int, max_trailer: Int) raises String:
    var k = state.kind
    var value = state.value
    var len = state.len
    var line_len = state.line_len
    if k == St.SizeStart:
        if max_line == 0:
            raise "chunk-size line exceeds limit"
        var digit = hex_digit(byte)
        if digit < 0:
            raise "expected hexadecimal chunk size"
        state = sz(St.SizeDigits, UInt64(digit), 1)
    elif k == St.SizeDigits:
        if len >= max_line:
            raise "chunk-size line exceeds limit"
        var digit = hex_digit(byte)
        if digit >= 0:
            if value > (UInt64.max - UInt64(digit)) // 16:
                raise "chunk size overflows u64"
            state = sz(St.SizeDigits, value * 16 + UInt64(digit), len + 1)
        elif byte == 13:
            state = sz(St.SizeLf, value, len + 1)
        elif byte == 59:
            state = sz(St.SizeExtNameStart, value, len + 1)
        elif is_ows(byte):
            state = sz(St.SizeBws, value, len + 1)
        else:
            raise "invalid byte in chunk-size line"
    elif k == St.SizeBws:
        if len >= max_line:
            raise "chunk-size line exceeds limit"
        if is_ows(byte):
            state = sz(St.SizeBws, value, len + 1)
        elif byte == 59:
            state = sz(St.SizeExtNameStart, value, len + 1)
        else:
            raise "unexpected trailing whitespace in chunk-size line"
    elif k == St.SizeExtNameStart:
        if len >= max_line:
            raise "chunk-size line exceeds limit"
        if is_ows(byte):
            state = sz(St.SizeExtNameStart, value, len + 1)
        elif is_tchar(byte):
            state = sz(St.SizeExtName, value, len + 1)
        else:
            raise "expected chunk extension name"
    elif k == St.SizeExtName:
        if len >= max_line:
            raise "chunk-size line exceeds limit"
        if is_tchar(byte):
            state = sz(St.SizeExtName, value, len + 1)
        elif is_ows(byte):
            state = sz(St.SizeExtAfterName, value, len + 1)
        elif byte == 61:
            state = sz(St.SizeExtValStart, value, len + 1)
        elif byte == 59:
            state = sz(St.SizeExtNameStart, value, len + 1)
        elif byte == 13:
            state = sz(St.SizeLf, value, len + 1)
        else:
            raise "invalid byte in chunk extension name"
    elif k == St.SizeExtAfterName:
        if len >= max_line:
            raise "chunk-size line exceeds limit"
        if is_ows(byte):
            state = sz(St.SizeExtAfterName, value, len + 1)
        elif byte == 61:
            state = sz(St.SizeExtValStart, value, len + 1)
        elif byte == 59:
            state = sz(St.SizeExtNameStart, value, len + 1)
        else:
            raise "unexpected trailing whitespace in chunk extension"
    elif k == St.SizeExtValStart:
        if len >= max_line:
            raise "chunk-size line exceeds limit"
        if is_ows(byte):
            state = sz(St.SizeExtValStart, value, len + 1)
        elif byte == 34:
            state = sz(St.SizeExtQuoted, value, len + 1)
        elif is_tchar(byte):
            state = sz(St.SizeExtToken, value, len + 1)
        else:
            raise "expected chunk extension value"
    elif k == St.SizeExtToken:
        if len >= max_line:
            raise "chunk-size line exceeds limit"
        if is_tchar(byte):
            state = sz(St.SizeExtToken, value, len + 1)
        elif is_ows(byte):
            state = sz(St.SizeBws, value, len + 1)
        elif byte == 59:
            state = sz(St.SizeExtNameStart, value, len + 1)
        elif byte == 13:
            state = sz(St.SizeLf, value, len + 1)
        else:
            raise "invalid byte in chunk extension value"
    elif k == St.SizeExtQuoted:
        if len >= max_line:
            raise "chunk-size line exceeds limit"
        if byte == 34:
            state = sz(St.SizeExtAfterQuoted, value, len + 1)
        elif byte == 92:
            state = sz(St.SizeExtQuotedEscape, value, len + 1)
        elif is_field_value_byte(byte):
            state = sz(St.SizeExtQuoted, value, len + 1)
        else:
            raise "unterminated or invalid quoted chunk extension"
    elif k == St.SizeExtQuotedEscape:
        if len >= max_line:
            raise "chunk-size line exceeds limit"
        if is_field_value_byte(byte):
            state = sz(St.SizeExtQuoted, value, len + 1)
        else:
            raise "invalid escape in quoted chunk extension"
    elif k == St.SizeExtAfterQuoted:
        if len >= max_line:
            raise "chunk-size line exceeds limit"
        if byte == 59:
            state = sz(St.SizeExtNameStart, value, len + 1)
        elif byte == 13:
            state = sz(St.SizeLf, value, len + 1)
        elif is_ows(byte):
            state = sz(St.SizeBws, value, len + 1)
        else:
            raise "unexpected byte after quoted chunk extension"
    elif k == St.SizeLf:
        if len >= max_line:
            raise "chunk-size line exceeds limit"
        if byte != 10:
            raise "expected LF after CR in chunk-size line"
        if value == 0:
            state = State(St.TrailerLineStart, 0, 0)
        else:
            state = State(St.Data, value)
    elif k == St.DataCr:
        if byte != 13:
            raise "expected CR after chunk body"
        state = State(St.DataLf)
    elif k == St.DataLf:
        if byte != 10:
            raise "expected LF after CR following chunk body"
        state = State(St.SizeStart)
    elif k == St.TrailerLineStart:
        if len >= max_trailer:
            raise "chunked trailer section exceeds limit"
        if byte == 13:
            state = State(St.TrailerEndLf, 0, len + 1)
        elif is_tchar(byte):
            if max_line == 0:
                raise "chunked trailer line exceeds limit"
            state = State(St.TrailerName, 0, len + 1, 1)
        else:
            raise "invalid byte starting chunked trailer line"
    elif k == St.TrailerName:
        if len >= max_trailer:
            raise "chunked trailer section exceeds limit"
        if line_len >= max_line:
            raise "chunked trailer line exceeds limit"
        if byte == 58:
            state = State(St.TrailerValue, 0, len + 1, line_len + 1)
        elif is_tchar(byte):
            state = State(St.TrailerName, 0, len + 1, line_len + 1)
        else:
            raise "invalid byte in chunked trailer header name"
    elif k == St.TrailerValue:
        if len >= max_trailer:
            raise "chunked trailer section exceeds limit"
        if line_len >= max_line:
            raise "chunked trailer line exceeds limit"
        if byte == 13:
            state = State(St.TrailerLineLf, 0, len + 1, line_len + 1)
        elif is_field_value_byte(byte):
            state = State(St.TrailerValue, 0, len + 1, line_len + 1)
        else:
            raise "invalid control byte in chunked trailer header value"
    elif k == St.TrailerLineLf:
        if len >= max_trailer:
            raise "chunked trailer section exceeds limit"
        if line_len >= max_line:
            raise "chunked trailer line exceeds limit"
        if byte != 10:
            raise "expected LF after CR in chunked trailer line"
        state = State(St.TrailerLineStart, 0, len + 1)
    elif k == St.TrailerEndLf:
        if len >= max_trailer:
            raise "chunked trailer section exceeds limit"
        if byte != 10:
            raise "expected LF after CR ending chunked trailers"
        state = State(St.Done)
    else:
        raise "invalid chunked decoder transition"


struct ChunkedReader[R: ByteReader](ByteReader):
    var inner: Self.R
    var state: State
    var buf: List[UInt8]
    var pos: Int
    var cap: Int
    var max_chunk_line_bytes: Int
    var max_trailer_bytes: Int

    def __init__(out self, var inner: Self.R, max_chunk_line_bytes: Int = DEFAULT_MAX_CHUNK_LINE_BYTES, max_trailer_bytes: Int = DEFAULT_MAX_TRAILER_BYTES):
        self.inner = inner^
        self.state = State(St.SizeStart)
        self.buf = List[UInt8](length=INLINE_BUF_SIZE, fill=0)
        self.pos = 0
        self.cap = 0
        self.max_chunk_line_bytes = max_chunk_line_bytes
        self.max_trailer_bytes = max_trailer_bytes

    def is_done(self) -> Bool:
        return self.state.kind == St.Done

    def read(mut self, mut out: List[UInt8], max: Int) raises IoError -> Int:
        if self.state.kind == St.Failed:
            raise IoError(IoErrorKind.InvalidData, "chunked stream already failed")
        if self.state.kind == St.Done or max == 0:
            return 0
        while True:
            var k = self.state.kind
            if k == St.Done:
                return 0
            if k == St.Failed:
                raise IoError(IoErrorKind.InvalidData, "chunked stream already failed")
            if k == St.Data:
                var remaining = self.state.value
                var want = Int(min(remaining, UInt64(max)))
                var n: Int
                if self.pos < self.cap:
                    var take = min(want, self.cap - self.pos)
                    for i in range(take):
                        out[i] = self.buf[self.pos + i]
                    self.pos += take
                    n = take
                else:
                    try:
                        n = self.inner.read(out, want)
                    except e:
                        raise e^
                    if n == 0:
                        self.state = State(St.Failed)
                        raise IoError(IoErrorKind.UnexpectedEof, "unexpected EOF inside chunk body")
                    if n > want:
                        self.state = State(St.Failed)
                        raise IoError(IoErrorKind.InvalidData, String("reader reported ", n, " bytes for a ", want, "-byte chunk buffer"))
                var left = remaining - UInt64(n)
                if left == 0:
                    self.state = State(St.DataCr)
                else:
                    self.state = State(St.Data, left)
                return n
            if self.pos == self.cap:
                var n2 = self.inner.read(self.buf, INLINE_BUF_SIZE)
                if n2 == 0:
                    self.state = State(St.Failed)
                    raise IoError(IoErrorKind.UnexpectedEof, "unexpected EOF in chunked framing")
                if n2 > INLINE_BUF_SIZE:
                    self.state = State(St.Failed)
                    raise IoError(IoErrorKind.InvalidData, String("reader reported ", n2, " bytes for a ", INLINE_BUF_SIZE, "-byte framing buffer"))
                self.pos = 0
                self.cap = n2
            while self.pos < self.cap and self.state.kind != St.Data and self.state.kind != St.Done and self.state.kind != St.Failed:
                var byte = self.buf[self.pos]
                self.pos += 1
                try:
                    step_byte(self.state, byte, self.max_chunk_line_bytes, self.max_trailer_bytes)
                except msg:
                    self.state = State(St.Failed)
                    raise IoError(IoErrorKind.InvalidData, msg)
