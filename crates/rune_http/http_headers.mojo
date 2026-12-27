# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-http/src/headers.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""HTTP header map, RFC 9110 name/value validation, and bounded header-block reader."""

from rune_http.http_error import HttpError, HttpErrorKind, IoError, IoErrorKind
from rune_http.http_io import ByteReader
from rune_http.http_url import to_ascii_lowercase

comptime DEFAULT_MAX_HEADER_BYTES = 64 * 1024
comptime DEFAULT_MAX_HEADERS = 128
comptime HEADER_READ_CHUNK = 4 * 1024


def is_tchar(b: UInt8) -> Bool:
    if (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122):
        return True
    # ! # $ % & ' * + - . ^ _ ` | ~
    return (
        b == 33 or b == 35 or b == 36 or b == 37 or b == 38 or b == 39 or b == 42
        or b == 43 or b == 45 or b == 46 or b == 94 or b == 95 or b == 96
        or b == 124 or b == 126
    )


def is_ows(b: UInt8) -> Bool:
    return b == 32 or b == 9


def is_field_value_byte(b: UInt8) -> Bool:
    return b == 9 or (b >= 0x20 and b != 0x7F)


def is_field_ascii(b: UInt8) -> Bool:
    return b == 9 or b == 32 or (b >= 33 and b <= 126)


def is_valid_field_value(bytes: Span[mut=False, UInt8, _]) -> Bool:
    for b in bytes:
        if not is_field_value_byte(b):
            return False
    return True


def slice_bytes(bytes: Span[mut=False, UInt8, _], a: Int, b: Int) -> List[UInt8]:
    return List[UInt8](bytes[a:b])


def trim_ows(bytes: Span[mut=False, UInt8, _]) -> List[UInt8]:
    var start = 0
    var end = len(bytes)
    while start < end and is_ows(bytes[start]):
        start += 1
    while end > start and is_ows(bytes[end - 1]):
        end -= 1
    return slice_bytes(bytes, start, end)


def hex2(b: UInt8) -> String:
    comptime digits = "0123456789ABCDEF"
    var d = digits.as_bytes()
    return String(unsafe_from_utf8=[d[Int(b >> 4)], d[Int(b & 15)]])


def invalid_header_byte(kind: String, b: UInt8) -> HttpError:
    if b == 13 or b == 10:
        return HttpError.invalid_header(String("header ", kind, " contains CR or LF"))
    return HttpError.invalid_header(String("header ", kind, " contains disallowed byte 0x", hex2(b)))


def validate_header_name(name: String) raises HttpError:
    if name.byte_length() == 0:
        raise HttpError.invalid_header("header name must not be empty")
    for b in name.as_bytes():
        if not is_tchar(b):
            raise invalid_header_byte("name", b)


def validate_header_value(value: String) raises HttpError:
    # NOTE: upstream's SWAR path flags the first offending lane in 8-byte chunks, the tail is
    # checked bytewise; both report the first bad byte in order, so one loop is equivalent.
    for b in value.as_bytes():
        if not is_field_ascii(b):
            raise invalid_header_byte("value", b)


@fieldwise_init
struct Header(Copyable):
    var name: String
    var value: String


struct Headers(Copyable):
    var entries: List[Header]

    def __init__(out self):
        self.entries = List[Header]()

    def len(self) -> Int:
        return len(self.entries)

    def is_empty(self) -> Bool:
        return len(self.entries) == 0

    def get(self, name: String) -> Optional[String]:
        var n = to_ascii_lowercase(name)
        for e in self.entries:
            if to_ascii_lowercase(e.name) == n:
                return e.value
        return None

    def get_all(self, name: String) -> List[String]:
        var out = List[String]()
        var n = to_ascii_lowercase(name)
        for e in self.entries:
            if to_ascii_lowercase(e.name) == n:
                out.append(e.value)
        return out^

    def contains(self, name: String) -> Bool:
        return Bool(self.get(name))

    def append(mut self, name: String, value: String) raises HttpError:
        validate_header_name(name)
        validate_header_value(value)
        self.entries.append(Header(name, value))

    def set(mut self, name: String, value: String) raises HttpError:
        validate_header_name(name)
        validate_header_value(value)
        self.remove(name)
        self.entries.append(Header(name, value))

    def remove(mut self, name: String):
        var n = to_ascii_lowercase(name)
        var kept = List[Header]()
        for e in self.entries:
            if to_ascii_lowercase(e.name) != n:
                kept.append(e.copy())
        self.entries = kept^

    def __eq__(self, other: Self) -> Bool:
        if len(self.entries) != len(other.entries):
            return False
        for i in range(len(self.entries)):
            if self.entries[i].name != other.entries[i].name or self.entries[i].value != other.entries[i].value:
                return False
        return True


def find_header_end(bytes: Span[mut=False, UInt8, _]) -> Int:
    """Index of the start of the first CRLFCRLF, or -1."""
    if len(bytes) < 4:
        return -1
    for i in range(len(bytes) - 3):
        if bytes[i] == 13 and bytes[i + 1] == 10 and bytes[i + 2] == 13 and bytes[i + 3] == 10:
            return i
    return -1


def read_head[R: ByteReader](mut reader: R, mut seed: List[UInt8], max_header_bytes: Int) raises HttpError -> List[UInt8]:
    """Reads a header block terminated by CRLFCRLF without exceeding max_header_bytes.
    Leftover bytes past the terminator are stored back into seed."""
    if max_header_bytes == 0:
        raise HttpError.header_too_large(1, 0)
    var buf = seed.copy()
    seed = List[UInt8]()
    if len(buf) > 0:
        var check_len = min(len(buf), max_header_bytes)
        var rel = find_header_end(Span(buf)[0:check_len])
        if rel >= 0:
            var end = rel + 4
            seed = List[UInt8](Span(buf)[end : len(buf)])
            return List[UInt8](Span(buf)[0:end])
        if len(buf) >= max_header_bytes:
            raise HttpError.header_too_large(max(len(buf), max_header_bytes + 1), max_header_bytes)
    var scratch = List[UInt8](length=HEADER_READ_CHUNK, fill=0)
    # Emulates Vec capacity: upstream bounds each read by the spare capacity, which grows via
    # reserve_exact (a leftover seed from split_off has capacity == its length).
    var cap = len(buf)
    while True:
        var prev_len = len(buf)
        var remaining = max(max_header_bytes - prev_len, 0)
        if remaining == 0:
            raise HttpError.header_too_large(prev_len + 1, max_header_bytes)
        if cap == prev_len:
            cap = prev_len + min(max(prev_len, HEADER_READ_CHUNK), remaining)
        var to_read = min(min(remaining, cap - prev_len), HEADER_READ_CHUNK)
        var n: Int
        try:
            n = reader.read(scratch, to_read)
        except err:
            if err.kind == IoErrorKind.Interrupted:
                continue
            raise HttpError.from_io(err)
        if n == 0:
            raise HttpError.invalid_response("unexpected EOF while reading response headers")
        if n > to_read:
            var e = HttpError(HttpErrorKindIo(), String("reader reported ", n, " bytes for a ", to_read, "-byte header buffer"))
            e.io_kind = IoErrorKind.InvalidData
            raise e^
        for i in range(n):
            buf.append(scratch[i])
        var scan_start = max(prev_len - 3, 0)
        var rel2 = find_header_end(Span(buf)[scan_start : len(buf)])
        if rel2 >= 0:
            var end2 = scan_start + rel2 + 4
            seed = List[UInt8](Span(buf)[end2 : len(buf)])
            return List[UInt8](Span(buf)[0:end2])


def HttpErrorKindIo() -> HttpErrorKind:
    return HttpErrorKind.Io
