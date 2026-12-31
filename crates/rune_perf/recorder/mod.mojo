# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf/src/recorder.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Recorder: a bounded sample queue, a worker thread and drop-counted nonblocking sends.

Deviations:
- The queue is a `Mutex` plus `Condvar` over a `List`, not `sync_channel`. The queue, the stop
  flag, the closed flag and the dropped/error counters share one mutex, so there are no atomics.
- The shared state lives in a libc `calloc` box (rune_thread rule), addressed by an `Int`.
  `Recorder` frees it in `__del__`.
- The worker body is supplied by the caller through `attach`. `store::run` (the writer) is not
  ported yet, so `Recorder.start` is not here. `park_until_stop` is the wait a worker does while
  another owner holds the directory lock.
- Upstream `Drop` cancels without blocking. Here `__del__` signals stop and then joins the
  worker, because rune_thread has no detached threads. A worker that ignores stop blocks the drop.
- The zero-allocation assertion of the report path is not ported: Mojo 1.3 has no counting
  allocator, so there is no figure to compare.
"""
from std.ffi import external_call
from std.sys import size_of
from std.time import perf_counter_ns
from rune_perf.lib import Config, Frame, QUEUE
from rune_perf.stats import Sample
from rune_thread.job import ThreadHandle
from rune_thread.sync import Condvar, Mutex

comptime _PARK_NS: Int = 3_600_000_000_000


struct _Shared(Movable):
    """State shared by the UI thread and the worker. Every field is read or written under `m`."""

    var m: Mutex
    var cv: Condvar
    var items: List[Sample]
    var closed: Bool
    var stop: Bool
    var dropped: UInt64
    var errors: UInt64

    def __init__(out self):
        self.m = Mutex()
        self.cv = Condvar()
        self.items = List[Sample]()
        self.closed = False
        self.stop = False
        self.dropped = 0
        self.errors = 0

    def __init__(out self, *, deinit move: Self):
        self.m = move.m^
        self.cv = move.cv^
        self.items = move.items^
        self.closed = move.closed
        self.stop = move.stop
        self.dropped = move.dropped
        self.errors = move.errors


def _shared(addr: Int) -> Pointer[_Shared, MutUntrackedOrigin]:
    return Pointer[_Shared, MutUntrackedOrigin](unsafe_from_address=addr)


def park_until_stop(shared: Int):
    """Worker wait: sleeps on the condition until stop is set. Woken early by shutdown or drop."""
    var p = _shared(shared)
    p[].m.lock()
    while not p[].stop:
        _ = p[].cv.wait_timeout(p[].m, _PARK_NS)
    p[].m.unlock()


struct Recorder(Movable):
    """Owns one queue and at most one worker thread."""

    var config: Config
    var start_ns: Int
    var shared: Int
    var worker: Optional[ThreadHandle]

    def __init__(out self, var config: Config) raises:
        if len(config.app.as_bytes()) > 128 or len(config.build.as_bytes()) > 256:
            raise Error("app/build identity too long")
        var mem = external_call["calloc", Int](1, size_of[_Shared]())
        _shared(mem).unsafe_write(_Shared())
        self.config = config^
        self.start_ns = Int(perf_counter_ns())
        self.shared = mem
        self.worker = None

    def __init__(out self, *, deinit move: Self):
        self.config = move.config^
        self.start_ns = move.start_ns
        self.shared = move.shared
        self.worker = move.worker^

    def __deinit__(deinit self):
        self.teardown()

    def teardown(mut self):
        if self.shared == 0:
            return
        _ = self.shutdown()
        var p = _shared(self.shared)
        p.unsafe_deinit_pointee()
        external_call["free", NoneType](self.shared)
        self.shared = 0

    def shared_address(self) -> Int:
        """The address of the shared box, for a worker closure to capture by value."""
        return self.shared

    def attach(mut self, var handle: ThreadHandle):
        self.worker = handle^

    def record(self, var frame: Frame) -> Bool:
        """Nonblocking, fixed-size send. Returns False when the queue is full or closed."""
        frame.sanitize()
        var at = UInt64((Int(perf_counter_ns()) - self.start_ns) // 1_000_000)
        var p = _shared(self.shared)
        p[].m.lock()
        var ok = False
        if not p[].closed and not p[].stop and len(p[].items) < QUEUE:
            p[].items.append(Sample(at, frame))
            p[].cv.notify_one()
            ok = True
        else:
            p[].dropped += 1
        p[].m.unlock()
        return ok

    def dropped_samples(self) -> UInt64:
        var p = _shared(self.shared)
        p[].m.lock()
        var n = p[].dropped
        p[].m.unlock()
        return n

    def drain_count(self) -> Int:
        """Removes every queued sample and returns how many there were. Test-facing."""
        var p = _shared(self.shared)
        p[].m.lock()
        var n = len(p[].items)
        p[].items.clear()
        p[].m.unlock()
        return n

    def shutdown(mut self) -> Bool:
        """Cancels lock waits, closes the queue for new samples and joins the worker.
        Returns False when the worker panicked or there was no error-free join."""
        var p = _shared(self.shared)
        p[].m.lock()
        p[].stop = True
        p[].closed = True
        p[].cv.notify_all()
        p[].m.unlock()
        if self.worker:
            var h = self.worker.take()
            var r = h^.join()
            if not r.ok:
                p[].m.lock()
                p[].errors += 1
                p[].m.unlock()
                return False
        return True
