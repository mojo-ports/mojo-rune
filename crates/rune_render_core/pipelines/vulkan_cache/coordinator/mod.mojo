# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-render-core/src/pipelines/vulkan_cache/coordinator.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Single-flight dirty-generation coordinator (`SaveCoordinator`) for asynchronous pipeline cache
saves, and its decision and outcome unions.

Port notes:
- Mojo 1.3 has no threads, so the Rust `Mutex<SaveState>` is plain state owned by the struct, and the
  Rust `Condvar` (`spawn_done`) is dropped: nothing can notify a waiter. `wait_until_flushed` therefore
  returns whether the phase is already settled. `shutdown_and_join` latches shutdown and returns the
  `WorkerId` it would have joined (the join itself is a no-op: no thread exists).
- Rust `JoinHandle<()>` is `WorkerId` (see `state.mojo`).
- `mod handle` and `mod state` are imported by absolute path. Rust's `pub use handle::{...}` is not
  repeated here (Mojo 1.3 has no `__init__.mojo`; callers import `coordinator.handle` directly).
- Rust `coordinator/spawn.rs` (`try_begin_spawn_for`, `finish_spawn`, and the `try_begin_spawn` test helper)
  is ported into this file as struct methods (part 107.8), since Mojo 1.3 has no split `impl` blocks.
- `SaveCoordinator` implements `SaveSink` (see `storage.mojo`), which keeps storage from importing
  this module (no cycle).
- Generation counters use plain `+` (`wrapping_add` is not needed: they cannot reach 2^64 in practice).
"""

from rune_render_core.pipelines.vulkan_cache.coordinator.state import (
    SavePhase,
    SaveState,
    SpawningWorker,
    WorkerId,
)
from rune_render_core.pipelines.vulkan_cache.storage import SaveSink, SyncOutcome


union ReleaseDecision(Copyable, ImplicitlyCopyable):
    """Outcome of requesting a handle release on `SaveCoordinator` at rest/park time."""

    # Clean, idle, and unpinned: drop `CacheHandleState.Open` immediately outside the store mutex.
    case ReleaseNow()
    # Dirty, idle, and unpinned: flush asynchronously using the atomically captured `ticket`.
    case FlushThenRelease(UInt64)
    # Save is already spawning or running: deferred release armed on the in-flight worker.
    case DeferredToInFlightSave()
    # An active internal compile borrow or long-lived external clone pins the handle open.
    case Pinned()
    # Device is shutting down: eviction owns teardown.
    case ShuttingDown()


union BeginSpawn(Copyable):
    """Outcome of claiming the single-flight save slot (`try_begin_spawn_for`, part 107.8).

    Spawn(gen_id, prev_worker): claimed the slot; join `prev_worker` (if any) before spawning.
    AlreadyCleanRelease(ticket): clean, idle, unpinned while a still-current release was requested.
    Skip(): shutting down, clean without a release request, or another save is in flight.
    """

    case Spawn(UInt64, Optional[WorkerId])
    case AlreadyCleanRelease(UInt64)
    case Skip()


union FinishStep(Copyable):
    """Outcome of completing one save iteration (`finish_step_with_release`).

    Continue(next_gen): another compile arrived while saving; loop for this newer generation.
    Done(release_ticket): save drained, failed or shutdown latched; if `release_ticket` is set, the
    caller may drop the handle for that ticket.
    """

    case Continue(UInt64)
    case Done(Optional[UInt64])


union FinishSpawnAction(Copyable, ImplicitlyCopyable):
    """Follow-up action returned by `finish_spawn` (part 107.8) when a fast worker completed first."""

    case Done()
    case Release(UInt64)
    case Respawn(Optional[UInt64])


def _is_unpinned(s: SaveState) -> Bool:
    return not s.pinned_external and s.active_borrows == 0


def _is_settled(phase: SavePhase) -> Bool:
    var snap = phase.copy()
    match snap:
        case SavePhase.Idle(_):
            return True
        case SavePhase.Shutdown(_, _):
            return True
        case SavePhase.Spawning(_, _):
            return False
        case SavePhase.Running(_, _):
            return False


def _is_idle(phase: SavePhase) -> Bool:
    var snap = phase.copy()
    match snap:
        case SavePhase.Idle(_):
            return True
        case _:
            return False


def _is_shutdown(phase: SavePhase) -> Bool:
    var snap = phase.copy()
    match snap:
        case SavePhase.Shutdown(_, _):
            return True
        case _:
            return False


def _cancel_release(mut phase: SavePhase):
    var snap = phase.copy()
    match snap:
        case SavePhase.Spawning(_, worker):
            phase = SavePhase.Spawning(None, worker)
        case SavePhase.Running(worker, _):
            phase = SavePhase.Running(worker, None)
        case SavePhase.Idle(_):
            pass
        case SavePhase.Shutdown(_, _):
            pass


def _latch_shutdown(mut phase: SavePhase):
    var snap = phase.copy()
    match snap:
        case SavePhase.Idle(last_worker):
            phase = SavePhase.Shutdown(False, last_worker)
        case SavePhase.Spawning(_, _):
            phase = SavePhase.Shutdown(True, None)
        case SavePhase.Running(worker, _):
            phase = SavePhase.Shutdown(False, worker)
        case SavePhase.Shutdown(_, _):
            pass


def _filter_ticket(ticket: Optional[UInt64], unpinned: Bool, activity_gen: UInt64) -> Optional[UInt64]:
    """`release_when_idle.filter(|&t| unpinned && t == activity_gen)`."""
    if unpinned and ticket and ticket.value() == activity_gen:
        return ticket
    return None


def _bytes_equal(a: List[UInt8], b: List[UInt8]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def _abort_phase(mut phase: SavePhase):
    """`Running` -> `Idle` keeping the worker; `Spawning` -> `Spawning(AbortedOrFailed)`; else unchanged."""
    var snap = phase.copy()
    match snap:
        case SavePhase.Running(worker, _):
            phase = SavePhase.Idle(worker)
        case SavePhase.Spawning(_, _):
            phase = SavePhase.Spawning(None, SpawningWorker.AbortedOrFailed)
        case SavePhase.Idle(_):
            pass
        case SavePhase.Shutdown(_, _):
            pass


struct SaveCoordinator(SaveSink, Movable):
    """Single-flight dirty-generation coordinator for asynchronous pipeline cache saves.

    Coalesces rapid compiles, skips unchanged writes, and coordinates deferred handle release after
    flushing. Shutdown latches, so no save starts after it."""

    var state: SaveState

    def __init__(out self, var initial_hash: Optional[List[UInt8]]):
        self.state = SaveState(
            0, 0, 0, 0, 0, False, initial_hash^, SavePhase.Idle(None)
        )

    def reopen_gen(self) -> UInt64:
        """Current on-disk persistence generation for stale-reopen detection."""
        return self.state.reopen_gen

    def mark_dirty(mut self):
        """A new render pipeline was created against the device's `PipelineCache`."""
        self.state.dirty_gen += 1
        self.state.activity_gen += 1
        _cancel_release(self.state.phase)

    def begin_borrow(mut self):
        """Records an active internal compile borrow; cancels any armed deferred release."""
        self.state.active_borrows += 1
        self.state.activity_gen += 1
        _cancel_release(self.state.phase)

    def end_borrow(mut self):
        if self.state.active_borrows > 0:
            self.state.active_borrows -= 1

    def pin_external(mut self):
        """Pins the handle open after a long-lived external clone is handed out."""
        self.state.pinned_external = True
        self.state.activity_gen += 1
        _cancel_release(self.state.phase)

    def note_reopened(
        mut self,
        var loaded_hash: Optional[List[UInt8]],
        expected_reopen_gen: UInt64,
        external: Bool,
    ):
        """A released handle was reopened from disk. `loaded_hash` is `None` if the file was absent or
        invalid; that clears `last_hash` when still on `expected_reopen_gen`, so the next save writes it."""
        if external:
            self.state.pinned_external = True
        else:
            self.state.active_borrows += 1
        self.state.activity_gen += 1
        _cancel_release(self.state.phase)
        if not loaded_hash and self.state.dirty_gen == self.state.flushed_gen and self.state.reopen_gen == expected_reopen_gen:
            self.state.last_hash = None

    def has_pending(self) -> Bool:
        """True when unsaved compilations are waiting and no save is in flight."""
        return _is_idle(self.state.phase) and self.state.dirty_gen != self.state.flushed_gen

    def request_release(mut self) -> ReleaseDecision:
        """Decides whether `release_disk_cache()` can drop the handle now, must flush dirty pipelines
        with the captured ticket, should arm a deferred release on an in-flight save, or must keep it pinned."""
        if _is_shutdown(self.state.phase):
            return ReleaseDecision.ShuttingDown()
        if not _is_unpinned(self.state):
            return ReleaseDecision.Pinned()
        var clean = self.state.dirty_gen == self.state.flushed_gen
        var ticket = self.state.activity_gen
        var snap = self.state.phase.copy()
        match snap:
            case SavePhase.Idle(_):
                if clean:
                    return ReleaseDecision.ReleaseNow()
                return ReleaseDecision.FlushThenRelease(ticket)
            case SavePhase.Spawning(_, worker):
                var w = worker
                if w == SpawningWorker.FinishedOk and clean:
                    return ReleaseDecision.ReleaseNow()
                if w == SpawningWorker.AbortedOrFailed:
                    return ReleaseDecision.DeferredToInFlightSave()
                self.state.phase = SavePhase.Spawning(Optional[UInt64](ticket), w)
                return ReleaseDecision.DeferredToInFlightSave()
            case SavePhase.Running(worker, _):
                self.state.phase = SavePhase.Running(worker, Optional[UInt64](ticket))
                return ReleaseDecision.DeferredToInFlightSave()
            case SavePhase.Shutdown(_, _):
                return ReleaseDecision.ShuttingDown()

    def can_release_for_ticket(self, ticket: UInt64) -> Bool:
        """True if the coordinator is idle, clean, unpinned and untouched since `ticket` was issued,
        so dropping the handle cannot race a new compile."""
        var snap = self.state.phase.copy()
        var idle = False
        match snap:
            case SavePhase.Idle(_):
                idle = True
            case SavePhase.Spawning(_, worker):
                idle = worker == SpawningWorker.FinishedOk
            case _:
                idle = False
        return (
            idle
            and _is_unpinned(self.state)
            and self.state.dirty_gen == self.state.flushed_gen
            and self.state.activity_gen == ticket
        )

    def clear_unpersistable_dirty(mut self, ticket: UInt64) -> Bool:
        """Advances `flushed_gen = dirty_gen` when disk persistence is unavailable and `ticket` is still
        current, idle and unpinned, so the driver handle can be released instead of staying dirty."""
        if not _is_idle(self.state.phase) or not _is_unpinned(self.state) or self.state.activity_gen != ticket:
            return False
        self.state.flushed_gen = self.state.dirty_gen
        return True

    def try_begin_flush(mut self) -> Optional[UInt64]:
        """Test hook: claims the idle slot for a flush and returns the generation to save."""
        if self.state.dirty_gen == self.state.flushed_gen:
            return None
        var snap = self.state.phase.copy()
        match snap:
            case SavePhase.Idle(last_worker):
                self.state.phase = SavePhase.Running(last_worker, None)
                return Optional[UInt64](self.state.dirty_gen)
            case _:
                return None

    def is_shutdown(self) -> Bool:
        """True once shutdown has been requested (device evicted or dropping)."""
        return _is_shutdown(self.state.phase)

    def mark_shutdown(mut self):
        """Non-blocking shutdown latch."""
        _latch_shutdown(self.state.phase)

    def wait_until_flushed(self) -> Bool:
        """Single-threaded: no save can finish while the caller waits, so this reports whether the phase
        is already settled (Idle or Shutdown). Rust waits up to a timeout on a Condvar here."""
        return _is_settled(self.state.phase)

    def shutdown_and_join(mut self) -> Optional[WorkerId]:
        """Latches shutdown and returns the worker the caller would join. No thread exists, so the join
        is a no-op, and a spawning phase cannot finish while we wait (it is latched and left)."""
        _latch_shutdown(self.state.phase)
        var snap = self.state.phase.copy()
        match snap:
            case SavePhase.Shutdown(spawning, worker):
                self.state.phase = SavePhase.Shutdown(spawning, None)
                return worker
            case _:
                return None

    def should_write(self, payload_hash: List[UInt8]) -> Bool:
        """True when `payload_hash` differs from the last loaded or saved payload hash."""
        if self.state.last_hash:
            return not _bytes_equal(self.state.last_hash.value(), payload_hash)
        return True

    def clear_last_hash(mut self):
        """Clears the recorded on-disk hash and advances `reopen_gen` (e.g. after deleting an oversized
        cache file)."""
        self.state.last_hash = None
        self.state.reopen_gen += 1

    def finish_step_with_release(mut self, attempted_gen: UInt64, outcome: SyncOutcome) -> FinishStep:
        """Records completion of `attempted_gen`: returns a newer generation to save, or finishes the
        flush (optionally with a verified deferred-release ticket). On `Failed`, `flushed_gen` is NOT
        advanced and no ticket is emitted, so dirty pipelines stay retryable."""
        var snap = outcome.copy()
        match snap:
            case SyncOutcome.Persisted(hash, wrote_disk):
                self.state.flushed_gen = attempted_gen
                self.state.last_hash = Optional[List[UInt8]](hash.copy())
                if wrote_disk:
                    self.state.reopen_gen += 1
            case SyncOutcome.Cleared():
                self.state.flushed_gen = attempted_gen
            case SyncOutcome.Failed():
                _abort_phase(self.state.phase)
                return FinishStep.Done(None)

        if _is_shutdown(self.state.phase):
            return FinishStep.Done(None)
        if self.state.dirty_gen != self.state.flushed_gen:
            return FinishStep.Continue(self.state.dirty_gen)

        var unpinned = _is_unpinned(self.state)
        var activity_gen = self.state.activity_gen
        var phase_snap = self.state.phase.copy()
        var release_ticket = Optional[UInt64](None)
        match phase_snap:
            case SavePhase.Running(worker, release_when_idle):
                self.state.phase = SavePhase.Idle(worker)
                release_ticket = _filter_ticket(release_when_idle, unpinned, activity_gen)
            case SavePhase.Spawning(release_when_idle, _):
                release_ticket = _filter_ticket(release_when_idle, unpinned, activity_gen)
                self.state.phase = SavePhase.Spawning(None, SpawningWorker.FinishedOk)
            case _:
                pass
        return FinishStep.Done(release_ticket)

    def finish_step(mut self, attempted_gen: UInt64, persisted_hash: Optional[List[UInt8]]) -> Optional[UInt64]:
        """Test helper: `Some(next_gen)` when another save iteration is required."""
        var outcome = SyncOutcome.Cleared()
        if persisted_hash:
            outcome = SyncOutcome.Persisted(persisted_hash.value().copy(), True)
        var step = self.finish_step_with_release(attempted_gen, outcome)
        var snap = step.copy()
        match snap:
            case FinishStep.Continue(next_gen):
                return Optional[UInt64](next_gen)
            case FinishStep.Done(_):
                return None

    def abort_flush(mut self):
        """Releases the in-flight slot without advancing `flushed_gen` (panic or shutdown abort)."""
        _abort_phase(self.state.phase)


    def try_begin_spawn_for(mut self, release_ticket: Optional[UInt64]) -> BeginSpawn:
        """Claims the single in-flight save slot. A previously finished worker comes back in
        `BeginSpawn.Spawn`'s second field for the caller to join before `finish_spawn`."""
        var clean = self.state.dirty_gen == self.state.flushed_gen
        var gen_id = self.state.dirty_gen
        var effective_release = _filter_ticket(release_ticket, _is_unpinned(self.state), self.state.activity_gen)
        var snap = self.state.phase.copy()
        match snap:
            case SavePhase.Shutdown(_, _):
                return BeginSpawn.Skip()
            case SavePhase.Spawning(_, worker):
                if effective_release:
                    var ticket = effective_release.value()
                    if worker == SpawningWorker.FinishedOk and clean:
                        return BeginSpawn.AlreadyCleanRelease(ticket)
                    if worker == SpawningWorker.Running or worker == SpawningWorker.FinishedOk:
                        self.state.phase = SavePhase.Spawning(Optional[UInt64](ticket), worker)
                return BeginSpawn.Skip()
            case SavePhase.Running(worker, _):
                if effective_release:
                    self.state.phase = SavePhase.Running(worker, Optional[UInt64](effective_release.value()))
                return BeginSpawn.Skip()
            case SavePhase.Idle(last_worker):
                if clean:
                    if effective_release:
                        return BeginSpawn.AlreadyCleanRelease(effective_release.value())
                    return BeginSpawn.Skip()
                self.state.phase = SavePhase.Spawning(effective_release, SpawningWorker.Running)
                return BeginSpawn.Spawn(gen_id, last_worker)

    def finish_spawn(mut self, worker: Optional[WorkerId]) -> FinishSpawnAction:
        """Publishes the spawned worker (or restores `Idle` when the spawn failed) and reports any
        follow-up release or respawn needed because a fast worker finished before this call. The
        Rust condvar notify is dropped: no thread can be waiting."""
        var clean = self.state.dirty_gen == self.state.flushed_gen
        var unpinned = _is_unpinned(self.state)
        var activity_gen = self.state.activity_gen
        var snap = self.state.phase.copy()
        match snap:
            case SavePhase.Spawning(release_when_idle, outcome):
                if not worker:
                    self.state.phase = SavePhase.Idle(None)
                    return FinishSpawnAction.Done()
                var h = worker.value()
                if outcome == SpawningWorker.Running:
                    self.state.phase = SavePhase.Running(Optional[WorkerId](h), release_when_idle)
                    return FinishSpawnAction.Done()
                if outcome == SpawningWorker.FinishedOk:
                    self.state.phase = SavePhase.Idle(Optional[WorkerId](h))
                    var eligible = _filter_ticket(release_when_idle, unpinned, activity_gen)
                    if not clean:
                        return FinishSpawnAction.Respawn(eligible)
                    if eligible:
                        return FinishSpawnAction.Release(eligible.value())
                    return FinishSpawnAction.Done()
                # AbortedOrFailed: keep the handle so the next spawn can join it.
                self.state.phase = SavePhase.Idle(Optional[WorkerId](h))
                return FinishSpawnAction.Done()
            case SavePhase.Shutdown(_, existing):
                var kept = existing
                if worker:
                    kept = worker
                self.state.phase = SavePhase.Shutdown(False, kept)
                return FinishSpawnAction.Done()
            case _:
                return FinishSpawnAction.Done()

    def try_begin_spawn(mut self) -> Optional[UInt64]:
        """Test helper (Rust `cfg(test)`): claims a spawn with no release request. The prior worker
        join is a no-op in Mojo, so only the generation is returned."""
        var step = self.try_begin_spawn_for(None)
        var snap = step.copy()
        match snap:
            case BeginSpawn.Spawn(gen_id, _):
                return Optional[UInt64](gen_id)
            case _:
                return None
