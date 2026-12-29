# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/runtime/node_pack/pool.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Retired-path scratch for commit-time teardown of `NodePath`s (upstream `pool.rs`).

Upstream keeps the scratch in a thread-local `RefCell` and reaches it from `NodePath`'s `Drop`.
Mojo has no thread-locals or globals, so the scratch is an explicit value. The caller owns it,
passes it to `NodePath.note_drop`, and reads it with `take`. The associated functions upstream
(`without_retired_tracking`, `take_retired`, `recycle_retired_batch`, `clear_retired`) become
methods on `RetiredPathScratch`. `without_retired_tracking(f)` takes a closure, which Mojo 1.3
does not have, so it becomes the pair `begin_suppress()` and `end_suppress()`. The guard's
restore on unwind is not ported, since Mojo has no unwinding.

Layout rule: the capacity checks upstream makes on the buffers (`retained_bytes`, the
`capacity()` comparisons in `recycle`) only decide whether a buffer is kept. They change no
record, so they are kept as the same comparisons on `List.capacity()`.

Not ported (reason: process-wide gauge): `NODES_GAUGE`, `sync_gauge`, `retained_bytes`. The
`procwatch` gauge is a process-level counter, and the port has no process-wide state.

`RetiredPathBatch.iter` yields `(&str, usize)`. The Mojo accessors `path_at` and `addr_at` return
the same pairs by index. Upstream's UTF-8 check in `iter` always passes here, because the bytes are
copied from a `String`.
"""

comptime MAX_RETIRED_PATHS = 2048
comptime MAX_RETIRED_BYTES = 64 << 10


struct RetiredPathBatch(Movable):
    """Records drained from a scratch: flat bytes, `(start, end)` spans, and block addresses."""

    var bytes: List[UInt8]
    var starts: List[Int]
    var ends: List[Int]
    var addrs: List[Int]
    var overflowed: Bool

    def __init__(out self):
        self.bytes = List[UInt8]()
        self.starts = List[Int]()
        self.ends = List[Int]()
        self.addrs = List[Int]()
        self.overflowed = False

    def count(self) -> Int:
        return len(self.starts)

    def path_at(self, i: Int) -> String:
        var start = self.starts[i]
        var end = self.ends[i]
        var buf = List[UInt8](capacity=end - start)
        for k in range(start, end):
            buf.append(self.bytes[k])
        return String(unsafe_from_utf8=buf)

    def addr_at(self, i: Int) -> Int:
        return self.addrs[i]


struct RetiredPathScratch(Movable):
    """Flat byte scratch for paths retired during commit-time teardown.

    Upstream's `RetiredPathScratch` with its `RefCell` and the `SUPPRESS_RETIRED_PATHS` counter.
    """

    var bytes: List[UInt8]
    var starts: List[Int]
    var ends: List[Int]
    var addrs: List[Int]
    var overflowed: Bool
    var suppress: Int

    def __init__(out self):
        self.bytes = List[UInt8]()
        self.starts = List[Int]()
        self.ends = List[Int]()
        self.addrs = List[Int]()
        self.overflowed = False
        self.suppress = 0

    def count(self) -> Int:
        """Upstream `len()`: the number of pending records."""
        return len(self.starts)

    def is_suppressed(self) -> Bool:
        return self.suppress != 0

    def begin_suppress(mut self):
        """Upstream `without_retired_tracking`, entering: records are dropped while suppressed."""
        self.suppress += 1

    def end_suppress(mut self):
        """Upstream `without_retired_tracking`, leaving (its guard's `Drop`)."""
        if self.suppress > 0:
            self.suppress -= 1

    def record(mut self, path: String, addr: Int):
        """Upstream `record_retired_path`: copy the bytes and the address, unless suppressed.

        When the scratch is full (2048 records, 64 KiB of bytes, or a span past `u32`), it drops
        its pending records and sets `overflowed`, and it stops recording until `take`.
        """
        if self.suppress != 0 or self.overflowed:
            return
        var start = len(self.bytes)
        var end = start + path.byte_length()
        if len(self.starts) < MAX_RETIRED_PATHS and end <= MAX_RETIRED_BYTES and end <= 0xFFFF_FFFF:
            for b in path.as_bytes():
                self.bytes.append(b)
            self.starts.append(start)
            self.ends.append(end)
            self.addrs.append(addr)
        else:
            self.bytes.clear()
            self.starts.clear()
            self.ends.clear()
            self.addrs.clear()
            self.overflowed = True

    def take(mut self) -> RetiredPathBatch:
        """Upstream `take_retired`: moves the pending records into a batch and resets `overflowed`."""
        var batch = RetiredPathBatch()
        batch.bytes = self.bytes.copy()
        batch.starts = self.starts.copy()
        batch.ends = self.ends.copy()
        batch.addrs = self.addrs.copy()
        batch.overflowed = self.overflowed
        self.bytes = List[UInt8]()
        self.starts = List[Int]()
        self.ends = List[Int]()
        self.addrs = List[Int]()
        self.overflowed = False
        return batch^

    def recycle(mut self, var batch: RetiredPathBatch):
        """Upstream `recycle_retired_batch`: keeps the batch's empty buffers for the next commit.

        The buffers are kept only when they are within the caps and the scratch is empty, as
        upstream checks. Otherwise the batch is dropped.
        """
        batch.bytes.clear()
        batch.starts.clear()
        batch.ends.clear()
        batch.addrs.clear()
        if batch.bytes.capacity() > MAX_RETIRED_BYTES or batch.starts.capacity() > MAX_RETIRED_PATHS:
            return
        if len(self.starts) == 0 and len(self.bytes) == 0 and batch.bytes.capacity() >= self.bytes.capacity():
            self.bytes = batch.bytes.copy()
            self.starts = batch.starts.copy()
            self.ends = batch.ends.copy()
            self.addrs = batch.addrs.copy()

    def clear_retired(mut self):
        """Upstream `clear_retired`: releases the buffers and resets `overflowed`."""
        self.bytes = List[UInt8]()
        self.starts = List[Int]()
        self.ends = List[Int]()
        self.addrs = List[Int]()
        self.overflowed = False
