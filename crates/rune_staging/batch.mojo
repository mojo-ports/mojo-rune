# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-staging/src/batch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Deviations (single-threaded port, no GPU in this slice):
# - batch.rs adds methods to `Inner` and `Staging`. They are free functions over `StagingState`
#   (trim.mojo), because Mojo cannot add methods from another module and lib.mojo imports this
#   module. `lib.mojo`'s `Staging` wraps the state and forwards to these functions.
# - No Mutex, Condvar, SubmitGuard or thread ids. `flush_submit_queue` drains the FIFO on the one
#   thread; the upstream reentrancy rules (a callback on the submitting thread returns early and
#   the outer loop drains) cannot arise without threads, so they are not ported.
# - `StagingWriteGuard` holds the lock across writes upstream. With no lock, `write_batch` is the
#   same per-write loop as `Staging::write_buffer`, run over a list of `BufferWrite`s, and the
#   guard's Drop (retired clear, direct stat flush) has nothing to do.
# - The stand-in encoder is a `List[CopyRecord]` instead of a `rune_gpu::CommandEncoder`.
# - The Direct writer path (`rune_gpu::direct::try_direct`) is not ported: there is no rune_gpu
#   hook registry yet. Every write takes the staging path.
# - Chunks are size-only (see ring.mojo), so write data is not copied; only sizes, offsets and
#   copy records are tracked.
"""Staging submit queue, batch writes, and the stage / encode / return cycle over `StagingState`."""

from rune_gpu.gpu_types import COPY_BUFFER_ALIGNMENT, MAP_ALIGNMENT
from rune_staging.ring import (
    Chunk,
    Event as RingEvent,
    Effect as RingEffect,
    step as ring_step,
    insert_free,
    trim_active_free,
    consolidate_small_chunks,
    CONSOLIDATE_MIN_CHUNK_BYTES,
    ACTIVE_SMALL_FLUSH_BYTES,
    SMALL_ACTIVE_CHUNK_MAX,
    IDLE_KEEP_BYTES,
)
from rune_staging.oversized import (
    Event as OversizedEvent,
    Effect as OversizedEffect,
    Disposition,
    alloc_size as oversized_alloc_size,
    fits_reusable,
    OVERSIZED_KEEP_BYTES,
    OVERSIZED_KEEP_CHUNKS,
)
from rune_staging.trim import (
    StagingState,
    StagingAtomics,
    ReturnedQueue,
    KeepGen,
    Stats,
    PendingWrite,
    CopyRecord,
    Submission,
    Flight,
)

comptime KEEP_CHUNK_MAX: UInt64 = 2 << 20
comptime MAX_PENDING: UInt64 = 16 << 20


struct BufferWrite(Copyable, ImplicitlyCopyable):
    """One entry of a `write_batch`: `size` bytes into buffer `dst` at `dst_offset`."""
    var dst: UInt64
    var dst_offset: UInt64
    var size: UInt64

    def __init__(out self, dst: UInt64, dst_offset: UInt64, size: UInt64):
        self.dst = dst
        self.dst_offset = dst_offset
        self.size = size


def _is_evict(e: Optional[OversizedEffect]) -> Bool:
    if not e:
        return False
    match e.value():
        case OversizedEffect.Evict():
            return True
        case _:
            return False


def _is_recycle(e: Optional[OversizedEffect]) -> Bool:
    if not e:
        return False
    match e.value():
        case OversizedEffect.Chunk(d):
            match d:
                case Disposition.Recycle:
                    return True
                case _:
                    return False
        case _:
            return False


def _align_up(x: UInt64, m: UInt64) -> UInt64:
    """Rust `u64::next_multiple_of` for a non-zero `m`."""
    return (x + m - 1) // m * m


def _swap_remove_chunk(mut v: List[Chunk], i: Int) -> Chunk:
    """Rust `Vec::swap_remove`: the last element takes the removed slot."""
    var out = v[i]
    var last = len(v) - 1
    if i != last:
        v[i] = v[last]
    _ = v.pop()
    return out


def _oversized_bytes(s: StagingState) -> UInt64:
    var total: UInt64 = 0
    for c in s.oversized_free:
        total += c.size
    return total


def _alloc_chunk(mut s: StagingState, size: UInt64, recyclable: Bool) -> Chunk:
    s.stats.chunks += 1
    return Chunk(size, recyclable)


def step_oversized(
    mut s: StagingState,
    event: OversizedEvent,
    mut retired: List[Chunk],
) -> Optional[OversizedEffect]:
    """`Inner::step_oversized`: the state machine step, then `receive` on an `Evict`."""
    var effect = s.step_oversized_no_receive(event, retired)
    if _is_evict(effect):
        receive(s, retired)
    return effect


def receive(mut s: StagingState, mut retired: List[Chunk]):
    """Moves chunks the GPU is done with to the free lists; overflow and evicted chunks go to
    `retired`."""
    var drained = List[Chunk]()
    s.returned.take(s.atomics, drained)
    for i in range(len(drained)):
        var chunk = drained[i]
        var size = chunk.size
        chunk.used = 0
        if size <= KEEP_CHUNK_MAX:
            insert_free(s.free, chunk, s.normal, retired)
        elif size <= OVERSIZED_KEEP_BYTES and s.oversized.accepts_returns():
            while len(s.oversized_free) >= OVERSIZED_KEEP_CHUNKS or _oversized_bytes(s) + size > OVERSIZED_KEEP_BYTES:
                if len(s.oversized_free) == 0:
                    break
                retired.append(s.oversized_free[0])
                _ = s.oversized_free.pop(0)
            s.oversized_free.append(chunk)
        else:
            retired.append(chunk)


def stage(
    mut s: StagingState,
    size_in: UInt64,
    align: UInt64,
    mut retired: List[Chunk],
) -> Tuple[Int, UInt64]:
    """Reserves `size` bytes (rounded up to 4) at `align` in an active chunk. Returns the active
    chunk's index and the offset of the reservation."""
    var size = _align_up(size_in, COPY_BUFFER_ALIGNMENT)
    var is_oversized = size > KEEP_CHUNK_MAX
    if size > ACTIVE_SMALL_FLUSH_BYTES:
        _ = ring_step(s.normal, RingEvent.LargeWrite())
    var recyclable = True
    if is_oversized:
        var poolable = oversized_alloc_size(size) <= OVERSIZED_KEEP_BYTES
        var eff = step_oversized(s, OversizedEvent.OversizedWrite(poolable), retired)
        recyclable = False
        if _is_recycle(eff):
            recyclable = True

    var index = -1
    for i in range(len(s.active)):
        var c = s.active[i]
        if (c.size > KEEP_CHUNK_MAX) == is_oversized and _align_up(c.used, align) + size <= c.size:
            index = i
            break
    if index < 0:
        receive(s, retired)
        var chunk: Chunk
        if is_oversized:
            var reused = -1
            if recyclable:
                var best: UInt64 = 0
                for j in range(len(s.oversized_free)):
                    var cs = s.oversized_free[j].size
                    if fits_reusable(cs, size) and (reused < 0 or cs < best):
                        reused = j
                        best = cs
            if reused >= 0:
                chunk = _swap_remove_chunk(s.oversized_free, reused)
                chunk.recyclable = True
            else:
                chunk = _alloc_chunk(s, oversized_alloc_size(size), recyclable)
        else:
            var best_free = -1
            for j in range(len(s.free)):
                var cs = s.free[j].size
                if cs >= size and (best_free < 0 or cs < s.free[best_free].size):
                    best_free = j
            if best_free >= 0:
                chunk = _swap_remove_chunk(s.free, best_free)
            else:
                var alloc_size_bytes = max(IDLE_KEEP_BYTES, _next_pow2(size))
                if alloc_size_bytes >= CONSOLIDATE_MIN_CHUNK_BYTES:
                    var has_large = False
                    for c in s.free:
                        if c.size >= CONSOLIDATE_MIN_CHUNK_BYTES:
                            has_large = True
                    for c in s.active:
                        if c.size >= CONSOLIDATE_MIN_CHUNK_BYTES and c.size <= KEEP_CHUNK_MAX:
                            has_large = True
                    _ = consolidate_small_chunks(s.free, retired, 0 if has_large else 1)
                chunk = _alloc_chunk(s, alloc_size_bytes, True)
        s.active.append(chunk)
        index = len(s.active) - 1

    var at = _align_up(s.active[index].used, align)
    s.active[index].used = at + size
    s.pending_bytes += size
    s.staged_bytes += size
    s.stats.writes += 1
    s.stats.bytes += size
    s.atomics.busy = True
    return (index, at)


def _next_pow2(x: UInt64) -> UInt64:
    var p: UInt64 = 1
    while p < x:
        p *= 2
    return p


def push_buffer_write(
    mut s: StagingState,
    src: Int,
    src_offset: UInt64,
    size: UInt64,
    dst: UInt64,
    dst_offset: UInt64,
):
    """Appends a buffer write to `pending`, merging it into the previous one when both the staging
    and destination ranges are contiguous on the same chunk and buffer."""
    var n = len(s.pending)
    if n > 0:
        var last = s.pending[n - 1]
        if (
            last.src == src
            and last.dst == dst
            and last.src_offset + last.size == src_offset
            and last.dst_offset + last.size == dst_offset
        ):
            s.pending[n - 1] = PendingWrite(src, last.src_offset, last.size + size, dst, last.dst_offset)
            return
    s.pending.append(PendingWrite(src, src_offset, size, dst, dst_offset))


def copy_pending(mut s: StagingState, mut log: List[CopyRecord]):
    """Records the pending copies into the encoder stand-in; their chunks stay mapped and active."""
    for p in s.pending:
        log.append(CopyRecord(p.dst, p.dst_offset, p.size))
    s.pending.clear()
    s.pending_bytes = 0


def encode(
    mut s: StagingState,
    mut log: List[CopyRecord],
    mut retired: List[Chunk],
):
    """Records the pending copies, then hands every active chunk to the GPU: it is unmapped and
    waits in `flights` until `complete_flights` runs its map-on-submit callback."""
    s.recorded_active = False
    copy_pending(s, log)
    var uploaded_bytes = s.staged_bytes
    s.staged_bytes = 0
    var trim_normal = False
    var eff = ring_step(s.normal, RingEvent.Flush(uploaded_bytes))
    if eff and eff.value() == RingEffect.TrimToSmallActive:
        trim_normal = True
    var normal_keep_chunk_max = s.normal.keep_chunk_max()
    if trim_normal:
        s.returned.invalidate_normal_burst(s.atomics)
        receive(s, retired)
        trim_active_free(
            s.free,
            s.active,
            s.normal.keep_bytes(),
            normal_keep_chunk_max,
            retired,
        )
    var had_oversized = False
    for chunk in s.active:
        var size = chunk.size
        var is_oversized = size > KEEP_CHUNK_MAX
        if is_oversized and size <= OVERSIZED_KEEP_BYTES:
            had_oversized = True
        var recycle = chunk.recyclable and (is_oversized or size <= normal_keep_chunk_max)
        s.atomics.in_flight_bytes += size
        s.atomics.in_flight_chunks += 1
        if not recycle:
            retired.append(chunk)
            s.flights.append(Flight(chunk, None, size, False, False))
            continue
        if is_oversized:
            s.atomics.oversized_in_flight += 1
        var keep: Optional[KeepGen] = None
        if is_oversized:
            keep = Optional(KeepGen.Oversized(s.atomics.oversized_gen))
        elif size > SMALL_ACTIVE_CHUNK_MAX:
            keep = Optional(KeepGen.NormalBurst(s.atomics.normal_burst_gen))
        elif size > IDLE_KEEP_BYTES:
            keep = Optional(KeepGen.NormalActive(s.atomics.normal_active_gen))
        s.flights.append(Flight(chunk, keep, size, is_oversized, True))
    s.active.clear()
    s.atomics.busy = False
    _ = step_oversized(s, OversizedEvent.Flush(had_oversized), retired)


def complete_flights(mut s: StagingState, mut retired: List[Chunk]):
    """Runs the map-on-submit callbacks of every chunk handed to the GPU, in order: each live
    chunk goes back to the returned queue, and the in-flight counters drop."""
    var flights = s.flights^
    s.flights = List[Flight]()
    for f in flights:
        s.atomics.in_flight_bytes -= f.in_flight_size
        s.atomics.in_flight_chunks -= 1
        if f.track_oversized:
            s.atomics.oversized_in_flight -= 1
        if not f.returns:
            continue
        if f.keep and not f.keep.value().is_live(s.atomics):
            continue
        var dropped = s.returned.push(s.atomics, f.chunk, f.in_flight_size, f.keep)
        if dropped:
            retired.append(dropped.value())


def prepare_submit(mut s: StagingState, mut retired: List[Chunk]) -> Optional[UInt64]:
    """Encodes the pending writes into a command buffer stand-in and appends it to the FIFO
    submit queue. Returns its sequence number, or None when nothing is pending."""
    if len(s.pending) == 0:
        return None
    s.atomics.submit_queued = True
    var log = List[CopyRecord]()
    encode(s, log, retired)
    s.stats.submits += 1
    s.next_submit_seq += 1
    var seq = s.next_submit_seq
    s.submit_queue.append(Submission(seq, log^))
    s.atomics.submit_queued = True
    return Optional(seq)


def flush_submit_queue(mut s: StagingState):
    """Drains `submit_queue` in strict FIFO order: each command buffer's copies move to
    `submitted` (the queue stand-in), and `completed_submit_seq` advances."""
    while len(s.submit_queue) > 0:
        var sub = s.submit_queue.pop(0)
        for c in sub.copies:
            s.submitted.append(c)
        s.completed_submit_seq = max(s.completed_submit_seq, sub.seq)
    if s.completed_submit_seq >= s.next_submit_seq:
        s.atomics.submit_queued = False


def needs_auto_submit(s: StagingState, size: UInt64) -> Bool:
    """Whether a write of `size` bytes must first submit what is pending (`MAX_PENDING`)."""
    var aligned = _align_up(size, COPY_BUFFER_ALIGNMENT)
    return not s.recorded_active and s.pending_bytes + aligned > MAX_PENDING


def stage_buffer_write(
    mut s: StagingState,
    dst: UInt64,
    dst_offset: UInt64,
    size: UInt64,
    mut retired: List[Chunk],
):
    """Stages one buffer write, submitting first when `MAX_PENDING` would be exceeded
    (`with_stage_lock`)."""
    while needs_auto_submit(s, size):
        var seq = prepare_submit(s, retired)
        if not seq:
            break
        flush_submit_queue(s)
    var staged = stage(s, size, MAP_ALIGNMENT, retired)
    push_buffer_write(s, staged[0], staged[1], size, dst, dst_offset)


def write_batch(mut s: StagingState, writes: List[BufferWrite], mut retired: List[Chunk]):
    """`StagingWriteGuard::write_buffer` for each entry, in order. Zero-sized writes stage nothing."""
    for w in writes:
        if w.size == 0:
            continue
        stage_buffer_write(s, w.dst, w.dst_offset, w.size, retired)
