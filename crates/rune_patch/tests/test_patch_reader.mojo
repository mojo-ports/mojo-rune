# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-patch/tests/patch.rs (std_tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Streaming Reader tests (the std_tests module of tests/patch.rs).

Each Rust Read/Seek wrapper is a Mojo struct implementing ByteSource and/or SeekSource with the
same behaviour: FlakyOneByte, LimitedCursor (Read::take), WouldBlockReader, FlakySeekBase.
"""
from std.testing import TestSuite
from rune_patch.apply import HEADER_LEN, MAGIC, NO_LIMIT, VERSION
from rune_patch.diff import diff
from rune_patch.error import (
    MSG_OLD_OUT_OF_BOUNDS, MSG_READER_FAILED, MSG_SEEK_OUT_OF_BOUNDS, MSG_UNEXPECTED_EOF,
    MSG_OUT_OF_MEMORY, MSG_INPUT_TOO_LARGE, msg_output_exceeded, msg_wrong_magic, msg_wrong_version,
)
from rune_patch.reader import (
    IO_INTERRUPTED, IO_WOULD_BLOCK, SEEK_CURRENT, SEEK_START, ByteSource, Reader, SeekSource,
    open_reader,
)
from rune_patch.writer import Control, Writer


def _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _header() -> List[UInt8]:
    return [0xDF, 0xB1, 0x00, 0x00, 0x00, 0x10, 0x00, 0x00]


def _with_header(body: List[UInt8]) -> List[UInt8]:
    var out = _header()
    for b in body:
        out.append(b)
    return out^


def _wire_vec_1() -> List[UInt8]:
    return [
        0xDF, 0xB1, 0x00, 0x00, 0x00, 0x10, 0x00, 0x00, 0x03, 0x00, 0x00, 0xF5, 0x02, 0x64, 0x21, 0x05,
        0x02, 0x00, 0x00, 0x00, 0x00,
    ]


def _wire_vec_2() -> List[UInt8]:
    return [
        0xDF, 0xB1, 0x00, 0x00, 0x00, 0x10, 0x00, 0x00, 0x01, 0xFF, 0x00, 0x02, 0x02, 0xFF, 0x01, 0x01,
        0x42, 0x05, 0x01, 0x01, 0x00, 0x00,
    ]


def _u64_max_varint() -> List[UInt8]:
    return [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x01]


def _slice(v: List[UInt8], a: Int, b: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(a, b):
        out.append(v[i])
    return out^


def _expect_bytes(got: List[UInt8], want: List[UInt8], what: String) raises:
    if len(got) != len(want):
        raise Error(what + ": length " + String(len(got)) + " != " + String(len(want)))
    for i in range(len(got)):
        if got[i] != want[i]:
            raise Error(what + ": byte " + String(i) + " differs")


def _expect_msg(got: String, want: String, what: String) raises:
    if got != want:
        raise Error(what + ": got '" + got + "', want '" + want + "'")


def _filled(n: Int, v: UInt8) -> List[UInt8]:
    var out = List[UInt8](length=n, fill=v)
    return out^


def _concat(a: List[UInt8], b: List[UInt8]) -> List[UInt8]:
    var out = a.copy()
    for x in b:
        out.append(x)
    return out^


struct XorShift64(Movable):
    var state: UInt64

    def __init__(out self, seed: UInt64):
        self.state = seed

    def next_u64(mut self) -> UInt64:
        var x = self.state
        x ^= x << 13
        x ^= x >> 7
        x ^= x << 17
        self.state = x
        return x

    def fill_bytes(mut self, n: Int) -> List[UInt8]:
        var out = List[UInt8](length=n, fill=0)
        var i = 0
        while i < n:
            var word = self.next_u64()
            var take = min(n - i, 8)
            for k in range(take):
                out[i + k] = UInt8((word >> UInt64(8 * k)) & 0xFF)
            i += take
        return out^


struct MemCursor(ByteSource, SeekSource):
    """Models std::io::Cursor over an owned byte buffer (Read + Seek)."""

    var data: List[UInt8]
    var pos: Int

    def __init__(out self, var data: List[UInt8]):
        self.data = data^
        self.pos = 0

    def read_into(mut self, mut dst: List[UInt8], start: Int, n: Int) raises -> Int:
        if n == 0:
            return 0
        var k = min(n, len(self.data) - self.pos)
        for i in range(k):
            dst[start + i] = self.data[self.pos + i]
        self.pos += k
        return k

    def seek_to(mut self, whence: Int, offset: Int) raises -> Int:
        if whence == SEEK_START:
            self.pos = offset
        elif whence == SEEK_CURRENT:
            self.pos = self.pos + offset
        else:
            self.pos = len(self.data) + offset
        return self.pos


struct LimitedCursor(ByteSource):
    """Models std::io::Take over a cursor: reads stop after `limit` bytes."""

    var cursor: MemCursor
    var limit: Int

    def __init__(out self, var cursor: MemCursor, limit: Int):
        self.cursor = cursor^
        self.limit = limit

    def read_into(mut self, mut dst: List[UInt8], start: Int, n: Int) raises -> Int:
        if self.limit == 0 or n == 0:
            return 0
        var got = self.cursor.read_into(dst, start, min(n, self.limit))
        self.limit -= got
        return got


struct FlakyOneByte(ByteSource):
    """Returns Interrupted every other call and at most 1 byte at a time."""

    var data: List[UInt8]
    var pos: Int
    var interrupt_next: Bool

    def __init__(out self, var data: List[UInt8]):
        self.data = data^
        self.pos = 0
        self.interrupt_next = True

    def read_into(mut self, mut dst: List[UInt8], start: Int, n: Int) raises -> Int:
        if n == 0:
            return 0
        if self.interrupt_next:
            self.interrupt_next = False
            raise Error(IO_INTERRUPTED)
        self.interrupt_next = True
        if self.pos >= len(self.data):
            return 0
        dst[start] = self.data[self.pos]
        self.pos += 1
        return 1


struct WouldBlockReader(ByteSource):
    """Serves the header whole, then cycles WouldBlock, Interrupted and one byte."""

    var data: List[UInt8]
    var pos: Int
    var tick: Int

    def __init__(out self, var data: List[UInt8]):
        self.data = data^
        self.pos = 0
        self.tick = 0

    def read_into(mut self, mut dst: List[UInt8], start: Int, n: Int) raises -> Int:
        if n == 0:
            return 0
        if self.pos < HEADER_LEN:
            var take = min(HEADER_LEN - self.pos, n)
            for i in range(take):
                dst[start + i] = self.data[self.pos + i]
            self.pos += take
            return take
        self.tick += 1
        var phase = self.tick % 3
        if phase == 1:
            raise Error(IO_WOULD_BLOCK)
        if phase == 2:
            raise Error(IO_INTERRUPTED)
        if self.pos >= len(self.data):
            return 0
        dst[start] = self.data[self.pos]
        self.pos += 1
        return 1


struct FlakySeekBase(ByteSource, SeekSource):
    """Cursor whose first seeks are Interrupted, whose reads alternate WouldBlock, and whose
    later absolute seeks follow a scripted list of errors (popped from the end)."""

    var inner: MemCursor
    var init_interrupts: Int
    var read_block_next: Bool
    var post_seek_events: List[String]
    var post_seek_whence: List[Int]
    var post_seek_off: List[Int]

    def __init__(
        out self,
        var inner: MemCursor,
        init_interrupts: Int,
        read_block_next: Bool,
        var post_seek_events: List[String],
    ):
        self.inner = inner^
        self.init_interrupts = init_interrupts
        self.read_block_next = read_block_next
        self.post_seek_events = post_seek_events^
        self.post_seek_whence = List[Int]()
        self.post_seek_off = List[Int]()

    def read_into(mut self, mut dst: List[UInt8], start: Int, n: Int) raises -> Int:
        if n == 0:
            return 0
        if self.read_block_next:
            self.read_block_next = False
            raise Error(IO_WOULD_BLOCK)
        self.read_block_next = True
        return self.inner.read_into(dst, start, 1)

    def seek_to(mut self, whence: Int, offset: Int) raises -> Int:
        if self.init_interrupts > 0:
            self.init_interrupts -= 1
            raise Error(IO_INTERRUPTED)
        if len(self.post_seek_whence) >= 3 and whence == SEEK_START:
            if len(self.post_seek_events) > 0:
                var kind = self.post_seek_events.pop()
                raise Error(kind)
        self.post_seek_whence.append(whence)
        self.post_seek_off.append(offset)
        return self.inner.seek_to(whence, offset)


def _open_err[P: ByteSource, S: SeekSource](mut patch: P, mut old: S) -> String:
    try:
        _ = open_reader(patch, old, NO_LIMIT)
        return ""
    except e:
        return String(e)


def _read_err[P: ByteSource, S: SeekSource](
    mut reader: Reader, mut patch: P, mut old: S, mut buf: List[UInt8]
) -> String:
    try:
        _ = reader.read(patch, old, buf)
        return ""
    except e:
        return String(e)


def test_streaming_reader_handles_interrupted_and_exact_consumption() raises:
    var flaky = FlakyOneByte(_wire_vec_1())
    var old = MemCursor(_bytes("abcdef"))
    var reader = open_reader(flaky, old, NO_LIMIT)
    var out = List[UInt8]()
    var buf = List[UInt8](length=2, fill=0)
    var empty = List[UInt8]()
    if reader.read(flaky, old, empty) != 0:
        raise Error("empty read")
    while True:
        var n = reader.read(flaky, old, buf)
        if n == 0:
            break
        for i in range(n):
            out.append(buf[i])
    _expect_bytes(out, _bytes("abXd!ab"), "streamed output")
    if reader.bytes_written() != 7:
        raise Error("bytes_written")
    if reader.read(flaky, old, buf) != 0:
        raise Error("read after end")
    if flaky.pos != len(_wire_vec_1()):
        raise Error("flaky source not fully consumed")

    # The reader stops strictly at the take(payload_size) boundary.
    var combined = _wire_vec_2()
    for b in _bytes("TRAILING"):
        combined.append(b)
    var cursor = MemCursor(combined^)
    var limited = LimitedCursor(cursor^, len(_wire_vec_2()))
    var old2 = MemCursor([0x00, 0xFF, 0x80, 0x7F])
    var r2 = open_reader(limited, old2, NO_LIMIT)
    var out2 = List[UInt8]()
    var chunk = List[UInt8](length=64, fill=0)
    while True:
        var n = r2.read(limited, old2, chunk)
        if n == 0:
            break
        for i in range(n):
            out2.append(chunk[i])
    _expect_bytes(out2, [0xFF, 0x7F, 0x80, 0x42, 0x00], "take output")
    if limited.limit != 0:
        raise Error("take limit not exhausted")
    if limited.cursor.pos != len(_wire_vec_2()):
        raise Error("cursor position")


def test_streaming_reader_roundtrips_256_kib_with_small_chunks() raises:
    var rng = XorShift64(0x1357_9BDF_2468_ACE0)
    var old = rng.fill_bytes(256 * 1024)
    var new = old.copy()
    var mid_insert = rng.fill_bytes(1500)
    var head = _slice(new, 0, 10_000)
    var tail = _slice(new, 10_500, len(new))
    new = _concat(_concat(head, mid_insert), tail)
    var far_insert = rng.fill_bytes(3000)
    var head2 = _slice(new, 0, 200_000)
    var tail2 = _slice(new, 200_000, len(new))
    new = _concat(_concat(head2, far_insert), tail2)

    var delta = diff(old, new)
    var p = MemCursor(delta.copy())
    var o = MemCursor(old.copy())
    var reader = open_reader(p, o, UInt64(len(new)))
    var out = List[UInt8]()
    var chunk = List[UInt8](length=73, fill=0)
    while True:
        var n = reader.read(p, o, chunk)
        if n == 0:
            break
        for i in range(n):
            out.append(chunk[i])
    _expect_bytes(out, new, "256 KiB streamed")
    if reader.bytes_written() != UInt64(len(new)):
        raise Error("bytes_written 256 KiB")


def test_streaming_reader_rejects_corrupt_streams_and_poisons_state() raises:
    var pa_12 = MemCursor(_slice(_header(), 0, HEADER_LEN - 1))
    var oa_12 = MemCursor(_bytes(""))
    _expect_msg(_open_err(pa_12, oa_12), MSG_UNEXPECTED_EOF, "short header")

    var bad_magic: List[UInt8] = [0x11, 0x22, 0x33, 0x44, 0x00, 0x10, 0x00, 0x00]
    var pa_9 = MemCursor(bad_magic.copy())
    var oa_9 = MemCursor(_bytes(""))
    _expect_msg(_open_err(pa_9, oa_9), msg_wrong_magic(MAGIC, 0x4433_2211), "bad magic")

    var bad_ver: List[UInt8] = [0xDF, 0xB1, 0x00, 0x00, 0x99, 0x00, 0x00, 0x00]
    var pa_11 = MemCursor(bad_ver.copy())
    var oa_11 = MemCursor(_bytes(""))
    _expect_msg(_open_err(pa_11, oa_11), msg_wrong_version(VERSION, 0x99), "bad version")

    # Bomb rejected on the limited reader without reading missing payload bytes.
    var bomb = _with_header(_u64_max_varint())
    var p_bomb = MemCursor(bomb.copy())
    var o_bomb = MemCursor(_bytes("abcd"))
    var reader = open_reader(p_bomb, o_bomb, 32)
    var buf = List[UInt8](length=8, fill=0)
    _expect_msg(
        _read_err(reader, p_bomb, o_bomb, buf), msg_output_exceeded(NO_LIMIT, 32), "bomb"
    )
    # Subsequent poll fails with ReaderFailed.
    _expect_msg(_read_err(reader, p_bomb, o_bomb, buf), MSG_READER_FAILED, "bomb poisoned")

    # Negative seek and out-of-bounds seek rejected cleanly.
    var p_neg = MemCursor(_with_header([0x00, 0x00, 0x01]))
    var o_neg = MemCursor(_bytes("abcd"))
    var r_neg = open_reader(p_neg, o_neg, NO_LIMIT)
    _expect_msg(_read_err(r_neg, p_neg, o_neg, buf), MSG_SEEK_OUT_OF_BOUNDS, "negative seek")

    var p_past = MemCursor(_with_header([0x00, 0x00, 0x0A]))
    var o_past = MemCursor(_bytes("abcd"))
    var r_past = open_reader(p_past, o_past, NO_LIMIT)
    _expect_msg(_read_err(r_past, p_past, o_past, buf), MSG_SEEK_OUT_OF_BOUNDS, "seek past end")

    # Mid-varint EOF is not a clean end of stream.
    var p_mid = MemCursor(_with_header([0x80]))
    var o_mid = MemCursor(_bytes("abcd"))
    var r_mid = open_reader(p_mid, o_mid, NO_LIMIT)
    _expect_msg(_read_err(r_mid, p_mid, o_mid, buf), MSG_UNEXPECTED_EOF, "mid varint")

    # The old add_len exceeds the remaining base length.
    var p_oob = MemCursor(_with_header([0x05, 0, 0, 0, 0, 0, 0, 0]))
    var o_oob = MemCursor(_bytes("abcd"))
    var r_oob = open_reader(p_oob, o_oob, NO_LIMIT)
    _expect_msg(_read_err(r_oob, p_oob, o_oob, buf), MSG_OLD_OUT_OF_BOUNDS, "old out of bounds")

    # The error messages of the remaining variants are non-empty.
    var oom = String(MSG_OUT_OF_MEMORY)
    var big = String(MSG_INPUT_TOO_LARGE)
    if oom.byte_length() == 0 or big.byte_length() == 0:
        raise Error("empty error message")


def test_streaming_reader_returns_completed_progress_before_error() raises:
    # Limit exceeded after emitting 3 add bytes of WIRE_VEC_1.
    var p = MemCursor(_wire_vec_1())
    var o = MemCursor(_bytes("abcdef"))
    var r = open_reader(p, o, 4)
    var buf = List[UInt8](length=8, fill=0)
    if r.read(p, o, buf) != 3:
        raise Error("completed progress count")
    _expect_bytes(_slice(buf, 0, 3), _bytes("abX"), "completed progress bytes")
    if r.bytes_written() != 3:
        raise Error("bytes_written 3")
    var empty = List[UInt8]()
    if r.read(p, o, empty) != 0:
        raise Error("empty read")
    _expect_msg(_read_err(r, p, o, buf), msg_output_exceeded(5, 4), "deferred limit error")
    _expect_msg(_read_err(r, p, o, buf), MSG_READER_FAILED, "after deferred error")

    # Out-of-bounds negative seek after 3 add bytes (seek = -10 -> 19).
    var p2 = MemCursor(_with_header([0x03, 0x00, 0x00, 0x00, 0x00, 19]))
    var o2 = MemCursor(_bytes("abcdef"))
    var r2 = open_reader(p2, o2, NO_LIMIT)
    if r2.read(p2, o2, buf) != 3:
        raise Error("bad seek progress count")
    _expect_bytes(_slice(buf, 0, 3), _bytes("abc"), "bad seek bytes")
    _expect_msg(_read_err(r2, p2, o2, buf), MSG_SEEK_OUT_OF_BOUNDS, "deferred seek error")
    _expect_msg(_read_err(r2, p2, o2, buf), MSG_READER_FAILED, "after deferred seek error")

    # Truncated copy payload after yielding 2 literal bytes.
    var p3 = MemCursor(_with_header([0x00, 0x05, UInt8(ord("h")), UInt8(ord("i"))]))
    var o3 = MemCursor(_bytes(""))
    var r3 = open_reader(p3, o3, NO_LIMIT)
    if r3.read(p3, o3, buf) != 2:
        raise Error("truncated copy progress count")
    _expect_bytes(_slice(buf, 0, 2), _bytes("hi"), "truncated copy bytes")
    _expect_msg(_read_err(r3, p3, o3, buf), MSG_UNEXPECTED_EOF, "truncated copy error")


def _step_read[P: ByteSource, S: SeekSource](
    mut reader: Reader, mut patch: P, mut old: S, cap: Int
) raises -> Tuple[Int, List[UInt8]]:
    """Returns (count, bytes); count -1 means WouldBlock."""
    var buf = List[UInt8](length=cap, fill=0)
    try:
        var n = reader.read(patch, old, buf)
        return (n, buf^)
    except e:
        if String(e) == IO_WOULD_BLOCK:
            return (-1, List[UInt8]())
        raise e^


def test_streaming_reader_resumes_wouldblock_and_retries_interrupted_seek() raises:
    var old = List[UInt8]()
    for i in range(130):
        old.append(UInt8(i))
    var diff1 = _filled(130, 1)
    var diff2 = _filled(20, 2)
    var w = Writer()
    w.write(Control(diff1.copy(), _bytes("HELLO"), -130))
    w.write(Control(diff2.copy(), _bytes("END"), 0))
    var encoded = w.into_inner()

    var events = List[String]()
    events.append(IO_WOULD_BLOCK)
    events.append(IO_INTERRUPTED)
    var base = FlakySeekBase(MemCursor(old.copy()), 2, True, events^)
    var patch_reader = WouldBlockReader(encoded.copy())
    var reader = open_reader(patch_reader, base, NO_LIMIT)

    var sizes: List[Int] = [17, 2, 11, 1, 5, 13, 3]
    var out = List[UInt8]()
    var blocks = 0
    var step = 0
    while True:
        var cap = sizes[step % len(sizes)]
        step += 1
        var res = _step_read(reader, patch_reader, base, cap)
        var n = res[0]
        if n == 0:
            break
        if n == -1:
            blocks += 1
            continue
        for i in range(n):
            out.append(res[1][i])

    var want = List[UInt8]()
    for i in range(1, 131):
        want.append(UInt8(i))
    for b in _bytes("HELLO"):
        want.append(b)
    for i in range(2, 22):
        want.append(UInt8(i))
    for b in _bytes("END"):
        want.append(b)
    _expect_bytes(out, want, "resumed output")
    if reader.bytes_written() != UInt64(len(want)):
        raise Error("bytes_written resumed")
    if blocks <= 100:
        raise Error("expected more than 100 WouldBlock returns, got " + String(blocks))
    if len(base.post_seek_events) != 0:
        raise Error("scripted seek events not consumed")
    if len(base.post_seek_whence) != 4:
        raise Error("expected 4 recorded seeks, got " + String(len(base.post_seek_whence)))
    if base.post_seek_whence[3] != SEEK_START or base.post_seek_off[3] != 0:
        raise Error("last recorded seek should be Start(0)")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
