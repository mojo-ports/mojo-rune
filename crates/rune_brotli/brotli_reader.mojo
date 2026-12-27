# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-brotli/src/reader.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`Read` adapter for RFC 7932 Brotli decompression.

Deviation: Rust is generic over `R: std::io::Read`; Mojo has no traits here, so the source is the
concrete `ReadSource` struct, which can be an in-memory slice, an endless repeat of one byte, or a
scripted test source (flaky / over-reporting) reproducing the upstream test readers. I/O errors are
raised as `Error("io:<Kind>")` with Kind one of `Interrupted`, `WouldBlock`, `InvalidData`,
`UnexpectedEof`, `OutOfMemory`; use `io_kind(e)`.
"""

from rune_brotli.brotli_decode import decompress_limit
from rune_brotli.brotli_error import (
    DEFAULT_MAX_COMPRESSED_BYTES,
    DEFAULT_MAX_OUTPUT_BYTES,
    INT_MAX,
    error_kind,
    input_limit_error,
)

comptime DEFAULT_CHUNK_SIZE: Int = 4_096
comptime MAX_STACK_CHUNK_SIZE: Int = 8_192
comptime OVERREAD_ERROR_MSG: String = "underlying reader returned more bytes than requested"

comptime SRC_SLICE: Int = 0
comptime SRC_REPEAT: Int = 1
comptime SRC_FLAKY: Int = 2
comptime SRC_OVERREPORT: Int = 3

comptime ST_READING_INPUT: Int = 0
comptime ST_READING_OUTPUT: Int = 1
comptime ST_DONE: Int = 2
comptime ST_FAILED: Int = 3
comptime ST_FAILED_IO: Int = 4


def io_kind(e: Error) -> String:
    """`std::io::Error::kind()` name of an `io:<Kind>` error."""
    var s = String(e)
    if s.startswith("io:"):
        var rest = s.split(" ")
        return String(rest[0][byte=3:])
    return String("Other")


def _brotli_to_io(err: String) -> Error:
    var kind = error_kind(Error(err))
    if kind == "UnexpectedEof":
        return Error("io:UnexpectedEof")
    if kind == "OutOfMemory":
        return Error("io:OutOfMemory")
    return Error("io:InvalidData")


struct ReadSource(Copyable, Movable):
    """Byte source standing in for a `std::io::Read` value."""

    var kind: Int
    var data: List[UInt8]
    var offset: Int
    var step: Int
    var report: Int
    var calls: Int
    var fill: UInt8

    def __init__(out self, kind: Int, data: List[UInt8]):
        self.kind = kind
        self.data = data.copy()
        self.offset = 0
        self.step = 0
        self.report = 0
        self.calls = 0
        self.fill = 0

    @staticmethod
    def slice(data: List[UInt8]) -> ReadSource:
        return ReadSource(SRC_SLICE, data)

    @staticmethod
    def repeat(byte: UInt8) -> ReadSource:
        var s = ReadSource(SRC_REPEAT, List[UInt8]())
        s.fill = byte
        return s^

    @staticmethod
    def flaky(data: List[UInt8]) -> ReadSource:
        """Script: Interrupted, 3 bytes, WouldBlock, Interrupted, rest, WouldBlock, Interrupted, EOF."""
        return ReadSource(SRC_FLAKY, data)

    @staticmethod
    def overreporting(report: Int) -> ReadSource:
        var s = ReadSource(SRC_OVERREPORT, List[UInt8]())
        s.report = report
        return s^

    def _take(mut self, mut buf: List[UInt8], n: Int):
        for i in range(n):
            buf[i] = self.data[self.offset + i]
        self.offset += n

    def read(mut self, mut buf: List[UInt8], want: Int) raises -> Int:
        """Reads up to `want` bytes into `buf[0..want]`; returns the (possibly bogus) byte count."""
        self.calls += 1
        if self.kind == SRC_SLICE:
            var n = min(want, len(self.data) - self.offset)
            self._take(buf, n)
            return n
        if self.kind == SRC_REPEAT:
            for i in range(want):
                buf[i] = self.fill
            return want
        if self.kind == SRC_OVERREPORT:
            return self.report
        var cur = self.step
        self.step += 1
        if cur == 0:
            raise Error("io:Interrupted")
        if cur == 1:
            var n = min(min(3, want), len(self.data) - self.offset)
            self._take(buf, n)
            return n
        if cur == 2:
            raise Error("io:WouldBlock")
        if cur == 3:
            raise Error("io:Interrupted")
        if cur == 4:
            var n = min(want, len(self.data) - self.offset)
            self._take(buf, n)
            return n
        if cur == 5:
            raise Error("io:WouldBlock")
        if cur == 6:
            raise Error("io:Interrupted")
        return 0


@always_inline
def _default_compressed_limit(max_output_bytes: Int) -> Int:
    var a = max_output_bytes + max_output_bytes // 16
    if a < max_output_bytes:
        a = INT_MAX
    var b = a + 64 * 1024
    if b < a:
        b = INT_MAX
    return b


struct Decompressor(Movable):
    """Decompresses a finite Brotli stream with strict input and output byte limits, then serves the
    decoded bytes incrementally. Buffers the full compressed stream up to `max_compressed_bytes`."""

    var reader: ReadSource
    var buffer_size: Int
    var max_output_bytes: Int
    var max_compressed_bytes: Int
    var state: Int
    var compressed: List[UInt8]
    var out: List[UInt8]
    var pos: Int
    var failed: String

    def __init__(
        out self, var reader: ReadSource, buffer_size: Int, max_output_bytes: Int, max_compressed_bytes: Int
    ):
        self.reader = reader^
        self.buffer_size = buffer_size
        self.max_output_bytes = max_output_bytes
        self.max_compressed_bytes = max_compressed_bytes
        self.state = ST_READING_INPUT
        self.compressed = List[UInt8]()
        self.out = List[UInt8]()
        self.pos = 0
        self.failed = String("")

    @staticmethod
    def new(var reader: ReadSource, buffer_size: Int) -> Decompressor:
        return Decompressor(reader^, buffer_size, DEFAULT_MAX_OUTPUT_BYTES, DEFAULT_MAX_COMPRESSED_BYTES)

    @staticmethod
    def with_limit(var reader: ReadSource, buffer_size: Int, max_output_bytes: Int) -> Decompressor:
        return Decompressor(reader^, buffer_size, max_output_bytes, _default_compressed_limit(max_output_bytes))

    @staticmethod
    def with_limits(
        var reader: ReadSource, buffer_size: Int, max_output_bytes: Int, max_compressed_bytes: Int
    ) -> Decompressor:
        return Decompressor(reader^, buffer_size, max_output_bytes, max_compressed_bytes)

    def _read_all_bounded(mut self) raises -> Bool:
        """Reads until EOF. Returns True on EOF; raises `Error` for a limit failure (as a plain
        Brotli error string) or an `io:` error."""
        var chunk_len = DEFAULT_CHUNK_SIZE if self.buffer_size == 0 else min(self.buffer_size, MAX_STACK_CHUNK_SIZE)
        var tmp = List[UInt8](length=MAX_STACK_CHUNK_SIZE, fill=0)
        while True:
            var remaining = max(self.max_compressed_bytes - len(self.compressed), 0)
            if remaining == 0:
                var probe = List[UInt8](length=1, fill=0)
                var n: Int
                try:
                    n = self.reader.read(probe, 1)
                except e:
                    if String(e) == "io:Interrupted":
                        continue
                    raise e^
                if n == 0:
                    return True
                if n > 1:
                    raise Error("io:InvalidData")
                raise input_limit_error(self.max_compressed_bytes)
            var want = min(chunk_len, remaining)
            var n: Int
            try:
                n = self.reader.read(tmp, want)
            except e:
                if String(e) == "io:Interrupted":
                    continue
                raise e^
            if n == 0:
                return True
            if n > want:
                raise Error("io:InvalidData")
            for i in range(n):
                self.compressed.append(tmp[i])

    def read(mut self, mut buf: List[UInt8], count: Int) raises -> Int:
        """`Read::read` into `buf[0..count]`. Returns 0 at EOF; raises `io:<Kind>` errors."""
        if count == 0:
            return 0
        while True:
            if self.state == ST_READING_INPUT:
                try:
                    _ = self._read_all_bounded()
                except e:
                    var s = String(e)
                    if s.startswith("io:"):
                        if s == "io:InvalidData":
                            self.state = ST_FAILED_IO
                        raise e^
                    # A Brotli limit error: latch it.
                    self.state = ST_FAILED
                    self.failed = s
                    raise _brotli_to_io(s)
                self.state = ST_DONE
                try:
                    self.out = decompress_limit(self.compressed, self.max_output_bytes)
                except e:
                    self.state = ST_FAILED
                    self.failed = String(e)
                    raise _brotli_to_io(self.failed)
                self.compressed = List[UInt8]()
                if len(self.out) == 0:
                    return 0
                self.state = ST_READING_OUTPUT
                self.pos = 0
            elif self.state == ST_READING_OUTPUT:
                var n = min(count, len(self.out) - self.pos)
                for i in range(n):
                    buf[i] = self.out[self.pos + i]
                self.pos += n
                if self.pos == len(self.out):
                    self.state = ST_DONE
                return n
            elif self.state == ST_DONE:
                return 0
            elif self.state == ST_FAILED:
                raise _brotli_to_io(self.failed)
            else:
                raise Error("io:InvalidData")
