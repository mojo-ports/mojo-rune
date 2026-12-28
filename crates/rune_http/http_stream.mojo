# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-http/src/stream.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Transport stream for the client: a concrete `Conn` (TCP socket or in-memory transport), the
deadline wrapper, the buffered-prefix wrapper, `BodyReader`, the TLS connector trait and
write_all_retry.

Deviations from Rust:
- Rust boxes every layer as `Box<dyn IoStream>` (TCP, Prefixed, DeadlineStream, TLS). Here one
  `Conn` struct holds the socket, the prefix bytes and the deadline state. A TLS connector maps
  `Conn -> Conn`. The only test transports are in-memory `Conn`s (`Conn.memory`), which stand in for
  the custom IoStream values the Rust tests return from their TLS connectors.
- Timeouts are enforced with poll(2) before each read or write, not with SO_RCVTIMEO. A
  `DeadlineStream` shared between phases becomes a plain field that Client sets before each phase.
- `SharedDeadline` atomics are not needed: a single thread owns the stream.
"""

from std.ffi import external_call
from std.time import perf_counter_ns
from rune_unix.fd import OwnedFd, read as fd_read, write as fd_write
from rune_unix.poll import POLLOUT
from rune_http.http_chunked import ChunkedReader
from rune_http.http_error import HttpError, HttpErrorKind, IoError, IoErrorKind
from rune_http.http_io import ByteStream
from rune_http.http_tcp import tcp_wait

comptime NS_PER_MS_STREAM: Int = 1000000
comptime MIN_SOCKET_TIMEOUT_NS: Int = 1000000


def monotonic_ns() -> Int:
    """Monotonic clock in nanoseconds (Rust Instant)."""
    return Int(perf_counter_ns())


def deadline_after(start_ns: Int, dur_ns: Int) -> Int:
    """Absolute deadline for `dur_ns` after `start_ns`. Never 0, so 0 can mean no deadline."""
    return start_ns + dur_ns


def deadline_expired(deadline_ns: Int) -> Bool:
    return deadline_ns != 0 and monotonic_ns() >= deadline_ns


def _ms_ceil(ns: Int) -> Int32:
    var ms = (ns + NS_PER_MS_STREAM - 1) // NS_PER_MS_STREAM
    if ms < 1:
        ms = 1
    return Int32(ms)


struct Conn(ByteStream, Movable):
    """One transport: a socket (fd >= 0), or an in-memory transport (fd == -1). `prefix` holds bytes
    already read off the wire and served before the socket (Rust PrefixedStream)."""

    var fd: Int32
    var prefix: List[UInt8]
    var prefix_pos: Int
    var deadline_ns: Int  # absolute monotonic deadline; 0 = none (DeadlineStream)
    var read_timeout_ns: Int  # socket-level override; -1 = none
    var write_timeout_ns: Int
    var fake_overread: Bool  # memory transport: read past the prefix reports max+1
    var fake_overwrite: Bool  # memory transport: write reports one byte more than given

    def __init__(out self, fd: Int32):
        self.fd = fd
        self.prefix = List[UInt8]()
        self.prefix_pos = 0
        self.deadline_ns = 0
        self.read_timeout_ns = -1
        self.write_timeout_ns = -1
        self.fake_overread = False
        self.fake_overwrite = False

    def __init__(out self, var owned: OwnedFd):
        self.fd = owned.raw()
        self.prefix = List[UInt8]()
        self.prefix_pos = 0
        self.deadline_ns = 0
        self.read_timeout_ns = -1
        self.write_timeout_ns = -1
        self.fake_overread = False
        self.fake_overwrite = False

    def __deinit__(deinit self):
        if self.fd >= 0:
            _ = external_call["close", Int32](self.fd)

    @staticmethod
    def empty() -> Conn:
        """Placeholder for a body that owns its transport elsewhere (chunked readers)."""
        return Conn(Int32(-1))

    @staticmethod
    def memory(var data: List[UInt8], overread: Bool, overwrite: Bool) -> Conn:
        var c = Conn(Int32(-1))
        c.prefix = data^
        c.fake_overread = overread
        c.fake_overwrite = overwrite
        return c^

    def with_prefix(var self, var seed: List[UInt8]) -> Conn:
        """Places already-read bytes in front of the transport (PrefixedStream::new)."""
        self.prefix = seed^
        self.prefix_pos = 0
        return self^

    def has_prefix(self) -> Bool:
        return self.prefix_pos < len(self.prefix)

    def set_read_timeout(mut self, timeout_ns: Int) raises IoError:
        """-1 clears the override; 0 is rejected as in std (InvalidInput)."""
        if timeout_ns == 0:
            raise IoError(IoErrorKind.InvalidData, "cannot set a zero read timeout")
        self.read_timeout_ns = timeout_ns

    def set_write_timeout(mut self, timeout_ns: Int) raises IoError:
        if timeout_ns == 0:
            raise IoError(IoErrorKind.InvalidData, "cannot set a zero write timeout")
        self.write_timeout_ns = timeout_ns

    def _timeout_ms(self, override_ns: Int, what: String) raises IoError -> Int32:
        """Effective poll timeout: the smaller of the remaining deadline and the override.
        -1 means wait without a limit. Raises TimedOut when the deadline has already passed."""
        if self.deadline_ns != 0:
            var rem = self.deadline_ns - monotonic_ns()
            if rem <= 0:
                raise IoError(IoErrorKind.TimedOut, "request timeout")
            var clamped = rem if rem > MIN_SOCKET_TIMEOUT_NS else MIN_SOCKET_TIMEOUT_NS
            var chosen = clamped
            if override_ns >= 0:
                chosen = min(override_ns, clamped)
                if chosen < MIN_SOCKET_TIMEOUT_NS:
                    chosen = MIN_SOCKET_TIMEOUT_NS
            return _ms_ceil(chosen)
        if override_ns >= 0:
            return _ms_ceil(override_ns)
        return -1

    def read(mut self, mut out: List[UInt8], max: Int) raises IoError -> Int:
        """Fills out[0..n) with up to `max` bytes; 0 at EOF. Serves the prefix first."""
        while len(out) < max:
            out.append(0)
        if self.has_prefix():
            var take = min(max, len(self.prefix) - self.prefix_pos)
            for i in range(take):
                out[i] = self.prefix[self.prefix_pos + i]
            self.prefix_pos += take
            if self.prefix_pos == len(self.prefix):
                self.prefix = List[UInt8]()
                self.prefix_pos = 0
            return take
        if self.fd < 0:
            if self.fake_overread and max > 0:
                return max + 1
            return 0
        var ms = self._timeout_ms(self.read_timeout_ns, "read")
        if not tcp_wait(self.fd, 0x1, ms):
            raise IoError(IoErrorKind.TimedOut, "request read timeout")
        var tmp = List[UInt8](length=max, fill=0)
        var n: Int
        try:
            n = fd_read(self.fd, tmp)
        except e:
            raise IoError(IoErrorKind.Other, String(e))
        for i in range(n):
            out[i] = tmp[i]
        return n

    def write_some(mut self, data: List[UInt8], off: Int) raises IoError -> Int:
        """One write of data[off:]; may be partial. Memory transports report over-writes when asked."""
        var pending = len(data) - off
        if self.fd < 0:
            return pending + (1 if self.fake_overwrite else 0)
        var ms = self._timeout_ms(self.write_timeout_ns, "write")
        if not tcp_wait(self.fd, POLLOUT, ms):
            raise IoError(IoErrorKind.TimedOut, "request write timeout")
        var tmp = List[UInt8](length=pending, fill=0)
        for i in range(pending):
            tmp[i] = data[off + i]
        try:
            return fd_write(self.fd, tmp)
        except e:
            raise IoError(IoErrorKind.Other, String(e))

    def write(mut self, data: Span[mut=False, UInt8, _]) raises IoError -> Int:
        var tmp = List[UInt8](length=len(data), fill=0)
        for i in range(len(data)):
            tmp[i] = data[i]
        return self.write_some(tmp, 0)

    def write_all(mut self, data: Span[mut=False, UInt8, _]) raises HttpError:
        var tmp = List[UInt8](length=len(data), fill=0)
        for i in range(len(data)):
            tmp[i] = data[i]
        write_all_retry(self, tmp)


def write_all_retry(mut stream: Conn, data: List[UInt8]) raises HttpError:
    """Writes every byte and flushes. Zero-length writes and over-reporting writers are errors."""
    var off = 0
    while off < len(data):
        var n: Int
        try:
            n = stream.write_some(data, off)
        except e:
            if e.kind == IoErrorKind.Interrupted:
                continue
            raise HttpError.from_io(e)
        if n == 0:
            raise HttpError.from_io(IoError(IoErrorKind.Other, "failed to write request bytes to stream"))
        if n > len(data) - off:
            raise HttpError.from_io(
                IoError(IoErrorKind.InvalidData, String("writer reported ", n, " bytes for a ", len(data) - off, "-byte request buffer"))
            )
        off += n


trait TlsConnector(Movable, Deinitable):
    """Pluggable TLS client connector (Rust trait TlsConnector). `available` is false for the
    no-TLS connector, which makes every https:// request fail before dialing."""

    def available(self) -> Bool:
        ...

    def connect(mut self, host: String, var stream: Conn) raises HttpError -> Conn:
        """Upgrades `stream` (direct TCP or a CONNECT tunnel) to TLS for `host`. `host` is the bare
        target host without IPv6 brackets."""
        ...


struct NoTls(TlsConnector):
    def __init__(out self):
        pass

    def available(self) -> Bool:
        return False

    def connect(mut self, host: String, var stream: Conn) raises HttpError -> Conn:
        raise HttpError(HttpErrorKind.Tls, "no TLS connector configured")


enum BodyKind(Copyable, ImplicitlyCopyable, Equatable):
    case Empty
    case Fixed
    case Chunked
    case UntilEof


struct BodyReader(Movable):
    """Streaming response body (Rust BodyReader). Fixed reads count down Content-Length and fail
    with UnexpectedEof on early EOF; a chunked body moves its transport into a ChunkedReader."""

    var kind: BodyKind
    var conn: Conn
    var remaining: UInt64
    var failed: Bool
    var chunk_reader: Optional[ChunkedReader[Conn]]

    def __init__(out self):
        self.kind = BodyKind.Empty
        self.conn = Conn.empty()
        self.remaining = 0
        self.failed = False
        self.chunk_reader = None

    @staticmethod
    def empty() -> BodyReader:
        return BodyReader()

    @staticmethod
    def fixed(var conn: Conn, len: UInt64) -> BodyReader:
        if len == 0:
            return BodyReader()
        var b = BodyReader()
        b.kind = BodyKind.Fixed
        b.conn = conn^
        b.remaining = len
        return b^

    @staticmethod
    def chunked(var conn: Conn, max_chunk_line_bytes: Int, max_trailer_bytes: Int) -> BodyReader:
        var b = BodyReader()
        b.kind = BodyKind.Chunked
        b.chunk_reader = ChunkedReader[Conn](conn^, max_chunk_line_bytes, max_trailer_bytes)
        return b^

    @staticmethod
    def until_eof(var conn: Conn) -> BodyReader:
        var b = BodyReader()
        b.kind = BodyKind.UntilEof
        b.conn = conn^
        return b^

    def read(mut self, mut out: List[UInt8], max: Int) raises IoError -> Int:
        if self.kind == BodyKind.Empty:
            return 0
        if self.kind == BodyKind.Chunked:
            return self.chunk_reader.value().read(out, max)
        if self.kind == BodyKind.UntilEof:
            return self.conn.read(out, max)
        # Fixed
        if self.failed:
            raise IoError(IoErrorKind.UnexpectedEof, "fixed-length response body already ended prematurely")
        if self.remaining == 0 or max == 0:
            return 0
        var want = Int(min(self.remaining, UInt64(max)))
        var n = self.conn.read(out, want)
        if n == 0:
            self.failed = True
            raise IoError(
                IoErrorKind.UnexpectedEof,
                String("unexpected EOF with ", self.remaining, " bytes remaining in response body"),
            )
        if n > want:
            self.failed = True
            raise IoError(IoErrorKind.InvalidData, String("reader reported ", n, " bytes for a ", want, "-byte body buffer"))
        self.remaining -= UInt64(n)
        return n
