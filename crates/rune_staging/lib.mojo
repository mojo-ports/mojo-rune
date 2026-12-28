# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-staging/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Deviations (single-threaded port, no GPU in this slice):
# - `Staging` is a value type (`Movable`) that owns one `StagingState` (trim.mojo). Upstream is an
#   `Arc<StagingShared>` handle with a Mutex, a Condvar and in-flight wgpu callbacks. None of
#   that exists on one thread: `lock()`, `with_locked`, `StagingShared`, `LostGuard` and
#   `Return`'s Drop are replaced by direct calls on the state, and `Staging` is not `Clone`.
#   The `size_of::<Staging>() == 8` lock belongs to the Arc handle and is not ported.
# - Upstream `Staging::flush(&mut CommandEncoder)` and `record` take a `CommandEncoder`. Here they
#   take `mut log: List[CopyRecord]`, the stand-in encoder (copies in record order).
# - GPU completion (`encoder.map_buffer_on_submit` and `device.poll`) is `Staging.complete()`:
#   a caller runs it after the stand-in submission, as a `device.poll` would.
# - Chunks are size-only. `write_buffer` takes a destination id and offset, not a
#   `rune_gpu::Buffer`, and does not copy data (see ring.mojo).
# - The Direct and DirectTexture writer hooks, `write_texture_rows` and the texture copy paths,
#   `record_direct_write` with a real stat source, `cpu_heap_bytes`, and the wasm32 branch are
#   not ported: they need the rune_gpu hook registry and Device. The `Stats::direct` counter is
#   kept and driven only by `record_direct_write`.
# - `pub use` re-exports are not a Mojo feature. The names below are imported here so callers
#   can read them from `rune_staging.lib`.
# - `Staging::write_batch` is in batch.mojo, which lib imports (free functions over the state).
#
# Deferred tests (need rune_gpu Device/Queue, see tests/test_crate.mojo header): 17 of the 18
# upstream src/tests.rs tests, and the one reentrancy test (tests/test_reentrancy.mojo).
"""Per-frame staging of uploads through reused chunks: the `Staging` handle over `StagingState`."""

from rune_staging.ring import (
    CHUNK,
    KEEP_CHUNKS,
    KEEP_BYTES,
    KEEP_CHUNK_MAX,
    IDLE_KEEP_CHUNKS,
    IDLE_KEEP_BYTES,
    Chunk,
)
from rune_staging.rows import ROW_ALIGN, padded_row_bytes, try_unpad_rows, unpad_rows
from rune_staging.trim import StagingState, StagingResidency, Stats, CopyRecord
from rune_staging.batch import (
    BufferWrite,
    MAX_PENDING,
    stage_buffer_write,
    prepare_submit,
    flush_submit_queue,
    encode,
    copy_pending,
    complete_flights,
    step_oversized,
    write_batch,
)
from rune_staging.oversized import Event as OversizedEvent

comptime TEX_OFFSET_ALIGN: UInt64 = 512


struct Staging(Movable):
    """A staging ring: the chunks and the writes pending in them, plus the counters."""
    var state: StagingState

    def __init__(out self):
        self.state = StagingState()

    def write_buffer(mut self, dst: UInt64, offset: UInt64, size: UInt64):
        """Stages a write of `size` bytes into buffer `dst` at `offset`. Empty writes stage nothing."""
        if size == 0:
            return
        var retired = List[Chunk]()
        stage_buffer_write(self.state, dst, offset, size, retired)

    def write_batch(mut self, writes: List[BufferWrite]):
        """Stages each write in order, as `Staging::write_batch` does under one lock."""
        var retired = List[Chunk]()
        write_batch(self.state, writes, retired)

    def flush(mut self, mut log: List[CopyRecord]):
        """Records the pending writes into the encoder stand-in `log`, ahead of what is recorded
        after them. The encoder must be submitted: never submitted, the writes never land."""
        if not self.state.atomics.busy and not self.state.atomics.oversized_active:
            return
        var retired = List[Chunk]()
        if len(self.state.pending) == 0 and len(self.state.active) == 0:
            self.state.recorded_active = False
            self.state.atomics.busy = False
            _ = step_oversized(self.state, OversizedEvent.Flush(False), retired)
        else:
            encode(self.state, log, retired)
            self.state.stats.flushes += 1

    def record(mut self, mut log: List[CopyRecord]):
        """Records the pending copies into `log` but leaves their chunks mapped, so later writes
        share them. The next `flush` unmaps them."""
        if not self.state.atomics.busy:
            return
        if len(self.state.pending) == 0:
            return
        var copy_only = len(self.state.active) == 0
        if not copy_only:
            self.state.recorded_active = True
        copy_pending(self.state, log)
        if copy_only:
            self.state.atomics.busy = False
        self.state.stats.flushes += 1

    def submit(mut self):
        """Submits the pending writes now, ahead of anything submitted later."""
        if not self.state.atomics.busy and not self.state.atomics.submit_queued:
            return
        var retired = List[Chunk]()
        _ = prepare_submit(self.state, retired)
        flush_submit_queue(self.state)

    def complete(mut self):
        """Runs the map-on-submit callbacks of chunks the GPU has finished with (a `device.poll`)."""
        var retired = List[Chunk]()
        complete_flights(self.state, retired)

    def busy(self) -> Bool:
        """Whether writes are pending or chunks still mapped since the last `flush` or `submit`."""
        return self.state.atomics.busy

    def is_pending(self) -> Bool:
        """Whether writes are waiting for a `flush` or `submit`."""
        return len(self.state.pending) > 0

    def has_oversized_in_flight(self) -> Bool:
        """Whether recyclable oversized (> `KEEP_CHUNK_MAX`) chunks are on the GPU, awaiting return."""
        return self.state.atomics.oversized_in_flight > 0

    def in_flight_chunks(self) -> Int:
        """Staging chunks currently on the GPU awaiting completion."""
        return self.state.atomics.in_flight_chunks

    def lost(self) -> UInt64:
        """Chunks whose writes may never have landed because their encoder was dropped unsubmitted."""
        return self.state.atomics.lost

    def stats(self) -> Stats:
        return self.state.stats

    def record_direct_write(mut self, bytes: UInt64):
        """Records a direct in-place write made outside `Staging`."""
        self.state.stats.record_direct(bytes)

    def residency(self) -> StagingResidency:
        return self.state.residency()

    def trim(mut self):
        self.state.trim()

    def trim_oversized(mut self):
        self.state.trim_oversized()

    def trim_oversized_for(mut self, shared_textures: Bool):
        self.state.trim_oversized_for(shared_textures)

    def submitted(self) -> List[CopyRecord]:
        """Copies handed to the queue stand-in by `submit`, in submit order."""
        return self.state.submitted.copy()
