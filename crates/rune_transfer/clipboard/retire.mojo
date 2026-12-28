# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-transfer/src/clipboard/retire.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Idle-retiring worker slot: the state and retire decision of upstream `RetireSlot`.

Not ported: the OS thread, `mpsc` channels, `Condvar`, `JoinHandle` and the `Arc<dyn Fn>` factories.
Mojo 1.3 here has no threads or trait objects, and the rule is to keep code single-threaded. The
slot therefore keeps the worker id, the id counter and the keep-alive policy (nanoseconds, or None
for no keep-alive). Callers classify their own queued messages into `ControlMsg` and pass them in,
in arrival order, to `try_retire`. The upstream `resolve_keep_alive` closure is not ported: the
caller applies its policy before the slot is asked.
"""

from rune_time.clock import Instant


enum ControlMsg(Copyable, ImplicitlyCopyable, Equatable):
    """Classifies a queued message for idle-retirement draining."""

    case Wake
    case Shutdown
    case Work


enum RetireOutcome(Copyable, ImplicitlyCopyable, Equatable):
    """Result of `RetireSlot.try_retire`."""

    case Exit
    case Stay
    case Request


@fieldwise_init
struct RetireDecision(Copyable, ImplicitlyCopyable):
    """`outcome`, plus the index of the work message when the outcome is `Request`."""

    var outcome: RetireOutcome
    var request_index: Int


struct RetireSlot(Movable):
    """Lazy, restartable single-worker slot. Worker ids stand in for the spawned thread."""

    var forbid_spawn: Bool
    var worker_id: Int
    var next_id: Int
    var keep_alive: Optional[Int]

    def __init__(out self, forbid_spawn: Bool):
        self.forbid_spawn = forbid_spawn
        self.worker_id = 0
        self.next_id = 1
        self.keep_alive = None

    def ensure_worker(mut self) raises -> Int:
        """Returns the running worker id, starting one if idle. Raises where upstream panics on a
        forbidden spawn."""
        if self.worker_id != 0:
            return self.worker_id
        if self.forbid_spawn:
            raise Error("worker spawn forbidden in this slot")
        var id = self.next_id
        self.next_id += 1
        self.worker_id = id
        return id

    def set_keep_alive(mut self, keep_alive: Optional[Int]) -> Bool:
        """Updates the idle keep-alive. Returns whether a running worker must be woken."""
        var same = False
        if Bool(self.keep_alive) and Bool(keep_alive):
            same = self.keep_alive.value() == keep_alive.value()
        elif not Bool(self.keep_alive) and not Bool(keep_alive):
            same = True
        if same:
            return False
        self.keep_alive = keep_alive
        return self.worker_id != 0

    def is_running(self) -> Bool:
        return self.worker_id != 0

    def shutdown(mut self):
        """Stops the running worker, if any. Nothing to join in the single-threaded port."""
        self.worker_id = 0

    def try_retire(
        mut self,
        worker: Int,
        pending: List[ControlMsg],
        idle_since: Instant,
        now: Instant,
    ) -> RetireDecision:
        """Drains `pending` in order (Wake is discarded, Shutdown exits, Work is returned for
        processing), then retires the worker when its keep-alive has elapsed."""
        for k in range(len(pending)):
            if pending[k] == ControlMsg.Wake:
                continue
            if pending[k] == ControlMsg.Shutdown:
                return RetireDecision(RetireOutcome.Exit, -1)
            return RetireDecision(RetireOutcome.Request, k)
        if self.worker_id != worker:
            return RetireDecision(RetireOutcome.Exit, -1)
        if not Bool(self.keep_alive):
            return RetireDecision(RetireOutcome.Stay, -1)
        var due = idle_since.checked_add(self.keep_alive.value())
        if not Bool(due):
            return RetireDecision(RetireOutcome.Stay, -1)
        if now.nanos < due.value().nanos:
            return RetireDecision(RetireOutcome.Stay, -1)
        self.worker_id = 0
        return RetireDecision(RetireOutcome.Exit, -1)
