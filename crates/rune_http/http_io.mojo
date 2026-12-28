# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-http/src/stream.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure parts of stream.rs: the Read abstraction (generic trait instead of dyn Read) and an
in-memory scripted reader used by tests. The socket transport, deadlines and BodyReader's network
variants live in http_stream.mojo (Conn) and http_client.mojo."""

from rune_http.http_error import HttpError, IoError, IoErrorKind


trait ByteReader(Movable, Deinitable):
    """std::io::Read analogue: fills out[0..max) at offset 0 and returns the count (0 = EOF)."""

    def read(mut self, mut out: List[UInt8], max: Int) raises IoError -> Int:
        ...


trait ByteStream(ByteReader):
    """IoStream analogue (read + write); timeouts and TLS are not modelled."""

    def write_all(mut self, data: Span[mut=False, UInt8, _]) raises HttpError:
        ...


struct ScriptedReader(ByteStream, Copyable):
    """Replays a script of steps: data pieces, or injected errors (WouldBlock/Interrupted).
    step kind: 0 data, 1 WouldBlock, 2 Interrupted, 3 over-report (returns n+extra)."""

    var data: List[UInt8]
    var cuts: List[Int]  # data piece end offsets, in order
    var errs: List[Int]  # step list: -1 means next data piece, else error kind (1/2)
    var step: Int
    var pos: Int
    var piece: Int
    var overreport: Int
    var written: List[UInt8]
    var fail_write: Bool
    var split: Int  # when > 0: every read returns min(split, max, remaining) bytes

    def __init__(out self, data: List[UInt8], cuts: List[Int], errs: List[Int]):
        self.data = data.copy()
        self.cuts = cuts.copy()
        self.errs = errs.copy()
        self.step = 0
        self.pos = 0
        self.piece = 0
        self.overreport = 0
        self.written = List[UInt8]()
        self.fail_write = False
        self.split = 0

    @staticmethod
    def with_split(data: List[UInt8], split: Int) -> Self:
        var r = Self.whole(data)
        r.split = split
        return r^

    def write_all(mut self, data: Span[mut=False, UInt8, _]) raises HttpError:
        if self.fail_write:
            raise HttpError.from_io(IoError(IoErrorKind.Other, "write failed"))
        for b in data:
            self.written.append(b)

    @staticmethod
    def whole(data: List[UInt8]) -> Self:
        var cuts = List[Int]()
        cuts.append(len(data))
        var errs = List[Int]()
        errs.append(-1)
        return Self(data, cuts, errs)

    @staticmethod
    def chunks_of(data: List[UInt8], size: Int) -> Self:
        var cuts = List[Int]()
        var errs = List[Int]()
        var p = 0
        while p < len(data):
            p = min(p + size, len(data))
            cuts.append(p)
            errs.append(-1)
        return Self(data, cuts, errs)

    def read(mut self, mut out: List[UInt8], max: Int) raises IoError -> Int:
        if self.step < len(self.errs) and self.errs[self.step] != -1:
            var k = self.errs[self.step]
            self.step += 1
            if k == 1:
                raise IoError(IoErrorKind.WouldBlock, "would block")
            raise IoError(IoErrorKind.Interrupted, "interrupted")
        if self.split > 0:
            if self.pos >= len(self.data):
                return 0
            var m = min(self.split, min(max, len(self.data) - self.pos))
            for i in range(m):
                out[i] = self.data[self.pos + i]
            self.pos += m
            return m
        if self.piece >= len(self.cuts) or self.pos >= len(self.data):
            return 0
        var end = self.cuts[self.piece]
        var n = min(max, end - self.pos)
        for i in range(n):
            out[i] = self.data[self.pos + i]
        self.pos += n
        if self.pos >= end:
            self.piece += 1
            self.step += 1
        if self.overreport > 0:
            return n + self.overreport
        return n
