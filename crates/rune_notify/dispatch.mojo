# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/dispatch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Port of dispatch.rs (step 124.3): the process-wide click handler and the delivery of clicks.

Ported:
- `PendingGenerations` (cap, post, remove, is_current, complete, len): the bounded per-id
  generation tracker. Each `post(id)` mints a newer generation for `id`; a stale completion is
  rejected. Capacity is bounded and evicts the oldest entry.
- `Handler` as `RcDynFn1Raises[Click, None]` (rune_port_rt): a shared, raising click handler.
  It may raise; the delivery path logs "rune-notify: a click handler panicked" to stderr and
  drops the click (try/except, the wiki unwinding mapping for `catch_unwind`).
- `handler()` / `pending()` as process-wide state in one `Global` (rune_thread), each guarded
  by its own `Mutex`. Lock order is always handler before pending, as in the Rust code.
- `deliver` and `deliver_or_buffer` (optional dedup key), with `ClickInbox`: the bounded
  FIFO of buffered clicks plus the bounded dedup window. `ClickInbox` is the copy that
  `ios_format.rs` defines; it is held here because `deliver_or_buffer` owns its lock.

Not ported here: `on_click` (lib.rs, part 124.5) and the iOS-only `ios_format` items other than
`ClickInbox`. Locks are taken and released explicitly (no RAII guard) so that each one is
released on every path.
"""

from std.sys import stderr
from rune_port_rt.dyn_fn import RcDynFn1Raises
from rune_thread.global_state import Global
from rune_thread.sync import Mutex
from rune_notify.model import Click


comptime PENDING_GENERATIONS_MAX: Int = 512
comptime PENDING_CLICKS_MAX: Int = 32


struct PendingGenerations(Movable):
    """Monotonic generation per notification id, bounded by `cap`."""

    var cap: Int
    var next_seq: UInt64
    var ids: List[String]
    var seqs: List[UInt64]

    def __init__(out self, cap: Int):
        self.cap = cap
        self.next_seq = 1
        self.ids = List[String]()
        self.seqs = List[UInt64]()

    def __init__(out self):
        self.cap = PENDING_GENERATIONS_MAX
        self.next_seq = 1
        self.ids = List[String]()
        self.seqs = List[UInt64]()

    def _alloc_seq(mut self) -> UInt64:
        var seq: UInt64 = self.next_seq
        self.next_seq = seq + 1
        if self.next_seq == 0:
            self.next_seq = 1
        return seq

    def _index_of(self, id: String) -> Int:
        for i in range(len(self.ids)):
            if self.ids[i] == id:
                return i
        return -1

    def post(mut self, id: String) -> UInt64:
        """Mints a new generation for `id`, superseding an earlier in-flight post with the same
        id. Returns 0 when the capacity is zero. Evicts the oldest entry when over capacity."""
        if self.cap == 0:
            return 0
        var seq = self._alloc_seq()
        var at = self._index_of(id)
        if at >= 0:
            _ = self.ids.pop(at)
            _ = self.seqs.pop(at)
        self.ids.append(id)
        self.seqs.append(seq)
        while len(self.ids) > self.cap:
            _ = self.ids.pop(0)
            _ = self.seqs.pop(0)
        return seq

    def remove(mut self, id: String):
        """Invalidates any in-flight post for `id`, so its completion is skipped."""
        var at = self._index_of(id)
        if at >= 0:
            _ = self.ids.pop(at)
            _ = self.seqs.pop(at)

    def is_current(self, id: String, seq: UInt64) -> Bool:
        """True when `seq` is still the active in-flight generation for `id`."""
        if seq == 0:
            return False
        var at = self._index_of(id)
        return at >= 0 and self.seqs[at] == seq

    def complete(mut self, id: String, seq: UInt64) -> Bool:
        """Consumes (id, seq) if still current; True means the caller should submit."""
        if not self.is_current(id, seq):
            return False
        self.remove(id)
        return True

    def len(self) -> Int:
        return len(self.ids)


struct ClickInbox(Movable):
    """Bounded FIFO of buffered clicks plus a bounded window of recently seen dedup keys."""

    var max_pending: Int
    var max_seen: Int
    var pending: List[Click]
    var seen_keys: List[String]

    def __init__(out self, max_pending: Int):
        self.max_pending = max_pending
        self.max_seen = max_pending * 2
        self.pending = List[Click]()
        self.seen_keys = List[String]()

    def __init__(out self):
        self.max_pending = PENDING_CLICKS_MAX
        self.max_seen = PENDING_CLICKS_MAX * 2
        self.pending = List[Click]()
        self.seen_keys = List[String]()

    def record_seen(mut self, key: String) -> Bool:
        """Records `key` in the dedup window. False when `key` was already seen recently."""
        if self.max_seen == 0:
            return True
        for existing in self.seen_keys:
            if existing == key:
                return False
        if len(self.seen_keys) >= self.max_seen:
            _ = self.seen_keys.pop(0)
        self.seen_keys.append(key)
        return True

    def push_unchecked(mut self, click: Click):
        """Buffers `click`, dropping the oldest one when the queue is full."""
        if self.max_pending == 0:
            return
        if len(self.pending) >= self.max_pending:
            _ = self.pending.pop(0)
        self.pending.append(click.copy())

    def drain(mut self) -> List[Click]:
        """Drains all buffered clicks in FIFO arrival order."""
        var out = List[Click]()
        for c in self.pending:
            out.append(c.copy())
        self.pending.clear()
        return out^

    def len(self) -> Int:
        return len(self.pending)

    def clear(mut self):
        self.pending.clear()
        self.seen_keys.clear()


comptime Handler = RcDynFn1Raises[Click, NoneType]


struct DispatchState(Defaultable, Movable):
    """The process-wide handler and click inbox, each behind its own lock."""

    var handler_lock: Mutex
    var handler: Optional[Handler]
    var pending_lock: Mutex
    var inbox: ClickInbox

    def __init__(out self):
        self.handler_lock = Mutex()
        self.handler = None
        self.pending_lock = Mutex()
        self.inbox = ClickInbox()


comptime _Dispatch = Global["rune_notify.dispatch", DispatchState]


def _report_handler_panic():
    print("rune-notify: a click handler panicked", file=stderr)


def _run_handler(h: Handler, click: Click):
    """Runs one handler call. A raise is logged to stderr and the click is dropped, so it never
    unwinds into the platform callback that delivered it."""
    try:
        h(click.copy())
    except:
        _report_handler_panic()


def set_handler(var h: Optional[Handler]):
    """Installs (or clears, with None) the process-wide click handler."""
    var st = _Dispatch.get()
    st[].handler_lock.lock()
    st[].handler = h^
    st[].handler_lock.unlock()


def deliver(click: Click):
    """Delivers `click` to the handler when one is installed; otherwise the click is dropped.

    The handler is copied out and the lock released before it runs, so a handler that takes
    the same lock does not wait on this thread."""
    var st = _Dispatch.get()
    st[].handler_lock.lock()
    var h = st[].handler.copy()
    st[].handler_lock.unlock()
    if not h:
        return
    _run_handler(h.value().copy(), click.copy())


def deliver_or_buffer(click: Click, var dedup_key: Optional[String]):
    """Delivers `click` immediately when a handler is registered, or buffers it in FIFO order
    until one is. A `dedup_key` already seen recently drops the click. Always takes the handler
    lock before the pending lock (as `on_click` does), so a click racing with installation is
    neither lost nor deadlocked."""
    var st = _Dispatch.get()
    st[].handler_lock.lock()
    st[].pending_lock.lock()
    if dedup_key:
        if not st[].inbox.record_seen(dedup_key.value()):
            st[].pending_lock.unlock()
            st[].handler_lock.unlock()
            return
    var target = st[].handler.copy()
    if not target:
        st[].inbox.push_unchecked(click.copy())
    st[].pending_lock.unlock()
    st[].handler_lock.unlock()
    if target:
        _run_handler(target.value().copy(), click.copy())


def take_pending() -> List[Click]:
    """Drains the buffered clicks (FIFO). Used when a handler is installed."""
    var st = _Dispatch.get()
    st[].pending_lock.lock()
    var out = st[].inbox.drain()
    st[].pending_lock.unlock()
    return out^
