# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-host/src/window/retire.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Non-blocking retirement of GPU resources a resting window or a hidden or parked overlay gives
back: the retry state machine, the poll planners, and the constants.

Ported here: `Retire` (its state machine), `VisibleRestPoll` and `plan_visible_rest_poll`,
`should_poll_trim_unused`, and the retry constants.

Deviations from Rust:
- No threads, no `Arc`/`Weak`, no closures in Mojo 1.3. `Retire<G>` holds no GPU handle. Its
  `done` flag is a plain Bool the caller sets from the GPU's work-done notification, and each
  event carries `done` where upstream read the shared `AtomicBool`.
- Upstream `poll(PollType::Poll)` and `on_submitted_work_done` are performed by the caller. The
  caller reports the poll outcome (`poll_busy`, `work_done_now`) back into the state machine.
- `Duration` and `Instant` are `Int` nanoseconds (rune_core.pacing_time).
- `should_poll_trim_unused` takes the result of `rest::should_poll_after_resource_drop` as
  `after_resource_drop_poll`, since that needs `rune_gpu::Backend` (not ported here).

Deferred (need Renderer, Gpu, RuntimeCore, residency or GpuResourceUsage, which are not ported
under crates/rune_host): `has_staging_in_flight_above_idle`, `gpu_resources_dropped`,
`republish_residency`, `give_back`, `give_back_with_drop`, `trim_unused`, `trim_unused_with_drop`,
`retire_now` and `poll_due` on a `Gpu`, `RetireSet` and its helpers (`dedup_shared_arcs`,
`drain_host_gpus_for_drop`, `trim_spare_to_warm`, `take_gpu`).
"""

from rune_core.machine import Effects
from rune_core.pacing_time import from_millis
from rune_host.window.state.rest import should_poll_on_idle_rest


def initial_retry() -> Int:
    """First retry interval after a non-blocking poll finds work still in flight (16 ms)."""
    return from_millis(16)


def max_retry() -> Int:
    """Upper bound on the backoff while waiting for a busy or stalled GPU (250 ms)."""
    return from_millis(250)


enum VisibleRestPoll(Copyable, ImplicitlyCopyable, Equatable):
    # Skip: skip polling and leave any existing Retire state untouched.
    # ClearLost: clear any pending Retire state because the device is lost after a drop.
    # PollOnce: one non-blocking poll without arming deferred retry.
    # RetireNow: one non-blocking poll via retire_now, arming deferred retry if work is in flight.

    case Skip
    case ClearLost
    case PollOnce
    case RetireNow


def plan_visible_rest_poll(
    gpu_lost: Bool,
    is_macos: Bool,
    oversized_in_flight: Bool,
    released_damage: Bool,
    dropped_resources: Bool,
) -> VisibleRestPoll:
    """Plans the single post-trim poll action for visible idle rest, coalescing the macOS /
    oversized-upload idle poll with drop-triggered retirement."""
    if released_damage or dropped_resources:
        if gpu_lost:
            return VisibleRestPoll.ClearLost
        return VisibleRestPoll.RetireNow
    if not gpu_lost and should_poll_on_idle_rest(is_macos, oversized_in_flight):
        return VisibleRestPoll.PollOnce
    return VisibleRestPoll.Skip


def should_poll_trim_unused(
    gpu_lost: Bool,
    is_macos: Bool,
    oversized_in_flight: Bool,
    staging_in_flight_above_idle: Bool,
    after_resource_drop_poll: Bool,
    extra_dropped: Bool,
) -> Bool:
    """Whether `trim_unused` should issue a single post-trim non-blocking poll."""
    if gpu_lost:
        return False
    return (
        extra_dropped
        or staging_in_flight_above_idle
        or should_poll_on_idle_rest(is_macos, oversized_in_flight)
        or after_resource_drop_poll
    )


enum RetireKind(Copyable, ImplicitlyCopyable, Equatable):
    # Idle: nothing is waiting for the GPU to finish.
    # Pending: work submitted before a hide or park is still in flight.

    case Idle
    case Pending


enum RetireEventKind(Copyable, ImplicitlyCopyable, Equatable):
    # Busy: an immediate non-blocking poll after dropping resources found work still in flight.
    # Due: a retry deadline may have arrived.
    # StillBusy: the due poll ran and found the work still in flight.
    # Finished: the work retired, the device was lost, or the device was dropped.

    case Busy
    case Due
    case StillBusy
    case Finished


struct RetireEvent(Copyable, ImplicitlyCopyable):
    var kind: RetireEventKind
    var now: Int
    var done: Bool

    def __init__(out self, kind: RetireEventKind, now: Int = 0, done: Bool = False):
        self.kind = kind
        self.now = now
        self.done = done

    @staticmethod
    def busy(done: Bool, now: Int) -> RetireEvent:
        return RetireEvent(RetireEventKind.Busy, now, done)

    @staticmethod
    def due(now: Int) -> RetireEvent:
        return RetireEvent(RetireEventKind.Due, now)

    @staticmethod
    def still_busy(now: Int) -> RetireEvent:
        return RetireEvent(RetireEventKind.StillBusy, now)

    @staticmethod
    def finished() -> RetireEvent:
        return RetireEvent(RetireEventKind.Finished)


enum RetireEffect(Copyable, ImplicitlyCopyable, Equatable):
    # PollNow: one non-blocking poll on the pending device; the caller feeds back StillBusy or
    # Finished (via retire_due).

    case PollNow


struct Retire(Copyable, ImplicitlyCopyable, Defaultable):
    """Deferred non-blocking GPU retirement for a window or an overlay. Default is Idle."""

    var kind: RetireKind
    var done: Bool
    var due: Int
    var delay: Int

    def __init__(out self):
        self.kind = RetireKind.Idle
        self.done = False
        self.due = 0
        self.delay = 0

    def is_pending(self) -> Bool:
        return self.kind == RetireKind.Pending

    def is_active(self) -> Bool:
        """Pending, and the tracked submission has not retired yet."""
        return self.kind == RetireKind.Pending and not self.done

    def mark_done(mut self):
        """The GPU's work-done notification for the tracked submission."""
        self.done = True

    def deadline(self) -> Optional[Int]:
        if self.is_active():
            return self.due
        return None

    def step(mut self, event: RetireEvent) -> Effects[RetireEffect]:
        var out = Effects[RetireEffect]()
        if event.kind == RetireEventKind.Busy:
            self.kind = RetireKind.Pending
            self.done = event.done
            self.delay = initial_retry()
            self.due = event.now + self.delay
            return out^
        if event.kind == RetireEventKind.Due:
            if self.kind == RetireKind.Idle:
                return out^
            if self.done:
                self.clear()
                return out^
            if self.due <= event.now:
                out.push(RetireEffect.PollNow)
            return out^
        if event.kind == RetireEventKind.StillBusy:
            if self.kind == RetireKind.Pending:
                if self.done:
                    self.clear()
                else:
                    self.delay = min(self.delay * 2, max_retry())
                    self.due = event.now + self.delay
            return out^
        # Finished
        self.clear()
        return out^

    def clear(mut self):
        self.kind = RetireKind.Idle
        self.done = False
        self.due = 0
        self.delay = 0

    def retire_now_with(mut self, gpu_lost: Bool, poll_busy: Bool, work_done_now: Bool, now: Int):
        """One non-blocking poll already ran (`poll_busy`: it reported work still in flight).
        `work_done_now` is whether the work-done notification fired synchronously when it was
        registered. Never polls a second time after registering, so a submission that drained in
        that window is cleared by the next due poll instead."""
        if gpu_lost:
            self.clear()
            return
        if not poll_busy:
            self.clear()
            return
        if work_done_now:
            self.clear()
            return
        _ = self.step(RetireEvent.busy(False, now))

    def run_visible_rest_poll(
        mut self,
        plan: VisibleRestPoll,
        poll_busy: Bool,
        work_done_now: Bool,
        now: Int,
    ) -> Bool:
        """Executes `plan` with the caller's poll outcome. Returns true whenever a poll ran, so the
        caller trims any staging chunks the poll returned."""
        if plan == VisibleRestPoll.Skip:
            return False
        if plan == VisibleRestPoll.ClearLost:
            self.clear()
            return False
        if plan == VisibleRestPoll.PollOnce:
            return True
        self.retire_now_with(False, poll_busy, work_done_now, now)
        return True

    def poll_due(mut self, now: Int, gpu_gone: Bool, gpu_lost: Bool, poll_busy: Bool) -> Bool:
        """Runs a due poll. `gpu_gone`: the tracked device has dropped. `gpu_lost`: it is lost.
        `poll_busy`: the caller's non-blocking poll reported work in flight. Returns true when a
        pending retirement finishes."""
        var was_pending = self.is_pending()
        if self.is_pending() and gpu_gone:
            self.clear()
            return True
        var effects = self.step(RetireEvent.due(now))
        for i in range(len(effects)):
            if effects.items[i] == RetireEffect.PollNow:
                if gpu_gone or gpu_lost:
                    self.clear()
                    return True
                var still_busy = poll_busy and not self.done
                if still_busy and self.is_active():
                    _ = self.step(RetireEvent.still_busy(now))
                else:
                    self.clear()
        return was_pending and self.kind == RetireKind.Idle
