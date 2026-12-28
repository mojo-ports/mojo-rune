# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-staging/src/trim.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Deviations (single-threaded port, no GPU in this slice):
# - trim.rs adds methods to `Staging`, `ReturnedQueue` and `Inner`, which upstream defines in
#   lib.rs. lib imports trim, so the state these methods touch is defined here to avoid a cycle:
#   `StagingAtomics` (generations, oversized flag, residency counters), `ReturnedQueue`,
#   `KeepGen`, and `StagingState` (the `Inner` fields trim reads). lib.mojo (105.1 slice 5)
#   must reuse these types, not redefine them.
# - No Arc, Mutex or Condvar: one thread, so Rust `with_locked` runs its closure directly and
#   `lock()` disappears. `ReturnedQueue::close` keeps Rust's `Option` as `open` plus `chunks`.
# - Rust `Staging` (an Arc handle) is the value `StagingState`; its methods take `mut self`.
# - `retired` is the Rust `Vec<Chunk>` dropped after unlock. Chunks have no GPU buffer, so
#   dropping them has no effect, and `retired` only exists to keep the shape of the code.
# - Rust `VecDeque` for `oversized_free` is a `List` (only drain and iterate are used here).
# - Rust `Vec::capacity` / `shrink_to` calls are skipped: capacity is not observable in results.
# - Residency sums are saturating in Rust; with only non-negative terms, clamping the final
#   count to u32::MAX gives the same result as clamping each step.
# - Rust `Option<Effect>` is `Optional[Effect]`; Rust `Vec` is `List`.
#
# Deferred tests (need rune_gpu Device/Queue/Staging; see tests/test_trim.mojo header):
# - the trim_oversized cases of src/tests.rs (idle floor, oversized eviction, shared textures).
"""Residency snapshots and active/idle staging chunk trimming."""

from rune_staging.ring import (
    Chunk,
    State as RingState,
    Event as RingEvent,
    Effect as RingEffect,
    step as ring_step,
    trim_free as ring_trim_free,
    IDLE_KEEP_BYTES,
    IDLE_KEEP_CHUNKS,
)
from rune_staging.oversized import (
    State as OversizedState,
    Event as OversizedEvent,
    Effect as OversizedEffect,
    step as oversized_step,
)


def _sat_add(a: UInt64, b: UInt64) -> UInt64:
    """Rust `u64::saturating_add`."""
    var s = a + b
    if s < a:
        return 0xFFFFFFFFFFFFFFFF
    return s


def _release(mut atomics: StagingAtomics, chunks: List[Chunk]):
    """Takes `chunks`, just drained from the returned queue, off its residency counters."""
    if len(chunks) == 0:
        return
    var bytes: UInt64 = 0
    for c in chunks:
        bytes += c.size
    atomics.returned_bytes -= bytes
    atomics.returned_chunks -= len(chunks)


def _move_all(mut src: List[Chunk], mut dst: List[Chunk]):
    """Rust `Vec::append`: moves every element of `src` onto `dst`, leaving `src` empty."""
    for c in src:
        dst.append(c)
    src.clear()


def _ring_is(e: Optional[RingEffect], want: RingEffect) -> Bool:
    if not e:
        return False
    return e.value() == want


def _is_evict(e: Optional[OversizedEffect]) -> Bool:
    if not e:
        return False
    var v = e.value()
    match v:
        case OversizedEffect.Evict():
            return True
        case _:
            return False


struct StagingAtomics(Movable):
    """Monotonic eviction generations, the oversized-active flag, and the residency counters.

    Upstream keeps these in an `Arc` of atomics; here they are plain fields."""
    var normal_active_gen: UInt64
    var normal_burst_gen: UInt64
    var oversized_gen: UInt64
    var oversized_active: Bool
    var in_flight_bytes: UInt64
    var in_flight_chunks: Int
    var returned_bytes: UInt64
    var returned_chunks: Int
    var lost: UInt64
    var busy: Bool
    var submit_queued: Bool
    var oversized_in_flight: Int

    def __init__(out self):
        self.normal_active_gen = 0
        self.normal_burst_gen = 0
        self.oversized_gen = 0
        self.oversized_active = False
        self.in_flight_bytes = 0
        self.in_flight_chunks = 0
        self.returned_bytes = 0
        self.returned_chunks = 0
        self.lost = 0
        self.busy = False
        self.submit_queued = False
        self.oversized_in_flight = 0


struct Stats(Copyable, ImplicitlyCopyable, Equatable):
    """Rust `lib.rs` `Stats`: counters for tests and benchmarks."""
    var chunks: UInt64
    var writes: UInt64
    var bytes: UInt64
    var flushes: UInt64
    var submits: UInt64
    var direct: UInt64

    def __init__(out self):
        self.chunks = 0
        self.writes = 0
        self.bytes = 0
        self.flushes = 0
        self.submits = 0
        self.direct = 0

    def record_direct(mut self, bytes: UInt64):
        self.direct += 1
        self.writes += 1
        self.bytes += bytes


struct PendingWrite(Copyable, ImplicitlyCopyable):
    """A staged write waiting for `flush` or `submit`: `size` bytes at `src_offset` of the
    active chunk at index `src` (the Rust `Pending::Write`, buffer destination)."""
    var src: Int
    var src_offset: UInt64
    var size: UInt64
    var dst: UInt64
    var dst_offset: UInt64

    def __init__(out self, src: Int, src_offset: UInt64, size: UInt64, dst: UInt64, dst_offset: UInt64):
        self.src = src
        self.src_offset = src_offset
        self.size = size
        self.dst = dst
        self.dst_offset = dst_offset


struct CopyRecord(Copyable, ImplicitlyCopyable, Equatable):
    """One copy recorded into a command encoder stand-in: `size` bytes into buffer `dst` at
    `dst_offset`. The stand-in encoder is a `List[CopyRecord]`, in record order."""
    var dst: UInt64
    var dst_offset: UInt64
    var size: UInt64

    def __init__(out self, dst: UInt64, dst_offset: UInt64, size: UInt64):
        self.dst = dst
        self.dst_offset = dst_offset
        self.size = size


struct Submission(Copyable, Movable):
    """An encoded upload command buffer waiting in the FIFO submit queue."""
    var seq: UInt64
    var copies: List[CopyRecord]

    def __init__(out self, seq: UInt64, var copies: List[CopyRecord]):
        self.seq = seq
        self.copies = copies^


struct Flight(Copyable, Movable):
    """A chunk handed to the GPU, waiting for its map-on-submit callback (`Return` upstream)."""
    var chunk: Chunk
    var keep: Optional[KeepGen]
    var in_flight_size: UInt64
    var track_oversized: Bool
    var returns: Bool

    def __init__(
        out self,
        var chunk: Chunk,
        keep: Optional[KeepGen],
        in_flight_size: UInt64,
        track_oversized: Bool,
        returns: Bool,
    ):
        self.chunk = chunk
        self.keep = keep
        self.in_flight_size = in_flight_size
        self.track_oversized = track_oversized
        self.returns = returns


union KeepGen(Copyable, ImplicitlyCopyable):
    """A generation snapshot; the chunk is kept only while the generation is still current."""
    case NormalActive(UInt64)
    case NormalBurst(UInt64)
    case Oversized(UInt64)

    def is_live(self, atomics: StagingAtomics) -> Bool:
        match self:
            case KeepGen.NormalActive(g):
                return atomics.normal_active_gen == g
            case KeepGen.NormalBurst(g):
                return atomics.normal_burst_gen == g
            case KeepGen.Oversized(g):
                return atomics.oversized_gen == g


struct ReturnedQueue(Movable):
    """Returned-chunk queue, closed on teardown. Upstream guards it with a Mutex; here a
    single thread owns it, so no lock is taken."""
    var chunks: List[Chunk]
    var open: Bool

    def __init__(out self):
        self.chunks = List[Chunk]()
        self.open = True

    def invalidate_normal_burst(self, mut atomics: StagingAtomics):
        atomics.normal_burst_gen += 1

    def invalidate_normal_above_idle(self, mut atomics: StagingAtomics):
        atomics.normal_burst_gen += 1
        atomics.normal_active_gen += 1

    def invalidate_oversized(self, mut atomics: StagingAtomics):
        atomics.oversized_gen += 1

    def push(
        mut self,
        mut atomics: StagingAtomics,
        chunk: Chunk,
        done_size: UInt64,
        keep: Optional[KeepGen],
    ) -> Optional[Chunk]:
        """Enqueues a returning chunk if the queue is still open and `keep` is still live,
        returning `Some(chunk)` to drop otherwise."""
        if keep and not keep.value().is_live(atomics):
            return Optional(chunk)
        if not self.open:
            return Optional(chunk)
        self.chunks.append(chunk)
        atomics.returned_bytes += done_size
        atomics.returned_chunks += 1
        return None

    def take(mut self, mut atomics: StagingAtomics, mut out: List[Chunk]):
        """Drains all returned chunks in FIFO order into `out` and decrements the counters.
        `out` is cleared first; its allocation is handed to the queue in place of the drained one
        (the Rust `mem::swap`)."""
        out.clear()
        if not self.open or len(self.chunks) == 0:
            return
        out = self.chunks^
        self.chunks = List[Chunk]()
        _release(atomics, out)

    def close(mut self, mut atomics: StagingAtomics) -> List[Chunk]:
        """Closes the queue and returns queued chunks, which the caller drops."""
        if not self.open:
            return List[Chunk]()
        var out = self.chunks^
        self.chunks = List[Chunk]()
        self.open = False
        _release(atomics, out)
        return out^

    def is_empty(self) -> Bool:
        return not self.open or len(self.chunks) == 0


struct StagingResidency(Copyable, ImplicitlyCopyable, Equatable):
    """Logical backing-buffer residency snapshot for one staging ring."""
    var allocated_bytes: UInt64
    var used_bytes: UInt64
    var pinned_bytes: UInt64
    var evictable_bytes: UInt64
    var in_flight_bytes: UInt64
    var allocations: UInt32

    def __init__(out self):
        self.allocated_bytes = 0
        self.used_bytes = 0
        self.pinned_bytes = 0
        self.evictable_bytes = 0
        self.in_flight_bytes = 0
        self.allocations = 0


struct StagingState(Movable):
    """The staging ring state trim.rs operates on (`Inner` plus the shared atomics and queue)."""
    var atomics: StagingAtomics
    var returned: ReturnedQueue
    var active: List[Chunk]
    var free: List[Chunk]
    var returned_scratch: List[Chunk]
    var normal: RingState
    var oversized_free: List[Chunk]
    var oversized: OversizedState
    var stats: Stats
    var pending: List[PendingWrite]
    var pending_bytes: UInt64
    var staged_bytes: UInt64
    var recorded_active: Bool
    var submit_queue: List[Submission]
    var next_submit_seq: UInt64
    var completed_submit_seq: UInt64
    var flights: List[Flight]
    var submitted: List[CopyRecord]

    def __init__(out self):
        self.atomics = StagingAtomics()
        self.returned = ReturnedQueue()
        self.active = List[Chunk]()
        self.free = List[Chunk]()
        self.returned_scratch = List[Chunk]()
        self.normal = RingState.Burst()
        self.oversized_free = List[Chunk]()
        self.oversized = OversizedState.Cold()
        self.stats = Stats()
        self.pending = List[PendingWrite]()
        self.pending_bytes = 0
        self.staged_bytes = 0
        self.recorded_active = False
        self.submit_queue = List[Submission]()
        self.next_submit_seq = 0
        self.completed_submit_seq = 0
        self.flights = List[Flight]()
        self.submitted = List[CopyRecord]()

    def residency(self) -> StagingResidency:
        """Snapshots current logical staging-buffer residency."""
        var out = StagingResidency()
        var allocations: UInt64 = 0
        for c in self.active:
            var size = c.size
            out.allocated_bytes = _sat_add(out.allocated_bytes, size)
            out.used_bytes = _sat_add(out.used_bytes, min(c.used, size))
            out.pinned_bytes = _sat_add(out.pinned_bytes, size)
            allocations += 1
        for c in self.free:
            var size = c.size
            out.allocated_bytes = _sat_add(out.allocated_bytes, size)
            out.evictable_bytes = _sat_add(out.evictable_bytes, size)
            allocations += 1
        for c in self.oversized_free:
            var size = c.size
            out.allocated_bytes = _sat_add(out.allocated_bytes, size)
            out.evictable_bytes = _sat_add(out.evictable_bytes, size)
            allocations += 1
        var returned_bytes = self.atomics.returned_bytes
        var returned_chunks = self.atomics.returned_chunks
        out.allocated_bytes = _sat_add(out.allocated_bytes, returned_bytes)
        out.evictable_bytes = _sat_add(out.evictable_bytes, returned_bytes)
        allocations += UInt64(returned_chunks)
        var in_flight_bytes = self.atomics.in_flight_bytes
        var in_flight_chunks = self.atomics.in_flight_chunks
        out.allocated_bytes = _sat_add(out.allocated_bytes, in_flight_bytes)
        out.used_bytes = _sat_add(out.used_bytes, in_flight_bytes)
        out.in_flight_bytes = _sat_add(out.in_flight_bytes, in_flight_bytes)
        allocations += UInt64(in_flight_chunks)
        out.allocations = UInt32(min(allocations, 0xFFFFFFFF))
        return out^

    def step_oversized_no_receive(
        mut self,
        event: OversizedEvent,
        mut retired: List[Chunk],
    ) -> Optional[OversizedEffect]:
        """Advances the oversized state machine and, on `Evict`, invalidates in-flight
        recyclable oversized callbacks and drains `oversized_free` into `retired`."""
        var effect = oversized_step(self.oversized, event)
        self.atomics.oversized_active = self.oversized.is_active()
        if _is_evict(effect):
            self.returned.invalidate_oversized(self.atomics)
            _move_all(self.oversized_free, retired)
        return effect

    def trim(mut self):
        """Frees the chunks kept for reuse, those the GPU has handed back included. Chunks
        holding pending writes stay."""
        var retired = List[Chunk]()
        if _ring_is(ring_step(self.normal, RingEvent.TrimAll()), RingEffect.InvalidateAboveIdle):
            self.returned.invalidate_normal_above_idle(self.atomics)
        _ = self.step_oversized_no_receive(OversizedEvent.Trim(), retired)
        self.returned.take(self.atomics, self.returned_scratch)
        _move_all(self.returned_scratch, retired)
        _move_all(self.free, retired)

    def trim_oversized(mut self):
        """Frees retained oversized chunks, resets the oversized pool, transitions the normal
        ring to `SmallActive`, invalidates in-flight `> IDLE_KEEP_BYTES` returns so they drop on
        completion, and trims idle normal chunks down to `IDLE_KEEP_CHUNKS` / `IDLE_KEEP_BYTES`."""
        self.trim_oversized_for(False)

    def trim_oversized_for(mut self, shared_textures: Bool):
        """Like `trim_oversized`, additionally dropping the final idle chunk when
        `shared_textures` is True (unified memory with in-place shared-texture writes): idle
        free and returned chunks release at once, in-flight chunks drop once retired."""
        var retired = List[Chunk]()
        var drop_idle_chunk = shared_textures
        var effect: Optional[RingEffect]
        if drop_idle_chunk:
            effect = ring_step(self.normal, RingEvent.TrimAll())
        else:
            effect = ring_step(self.normal, RingEvent.SoftTrim())
        if _ring_is(effect, RingEffect.InvalidateAboveIdle):
            self.returned.invalidate_normal_above_idle(self.atomics)
        _ = self.step_oversized_no_receive(OversizedEvent.Trim(), retired)
        self.returned.take(self.atomics, self.returned_scratch)
        if drop_idle_chunk:
            _move_all(self.returned_scratch, retired)
            _move_all(self.free, retired)
        else:
            for c in self.returned_scratch:
                var chunk = c
                if chunk.size <= IDLE_KEEP_BYTES:
                    chunk.used = 0
                    self.free.append(chunk)
                else:
                    retired.append(chunk)
            self.returned_scratch.clear()
            ring_trim_free(self.free, IDLE_KEEP_CHUNKS, IDLE_KEEP_BYTES, retired)
