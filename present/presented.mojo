# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/timing/presented.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Scanout-presentation feedback delivery (`on_frame_presented`) with in-order draining.

Deviations (single-threaded redesign, no trait objects or closures):
- `Arc<dyn PresentSource>` is the concrete `ScriptedPresentSource` (a queue of landed completions
  plus the watch flag). OS SEAM: the real source (CAMetalLayer presentedTime handlers on macOS,
  Choreographer/Vulkan elsewhere) must be written against the same three operations
  `poll_and_watch`, `poll_and_watch_up_to`, `set_watch`.
- The `OnFramePresented` hook is replaced by the `delivered` list (caller drains it with `take_delivered`).
- The `on_completion` closure of `drain_with` is replaced by `completions`, the (drawable_seq, presented_at)
  pairs seen by the most recent drain, in order.
- `rune_core::marks::on_display` is replaced by `first_on_display` (earliest-first recorded instant).
- `window: Option<Rc<str>>` is `String` + `has_window`; wasm gating is dropped (always compiled).
- Instants are `Int` ns; u64 seqs are `Int`.
"""

comptime MAX_PENDING: Int = 64


union PresentedOutcome(Copyable):
    case Presented(Optional[Int])
    case Discarded()

    def is_presented(self) -> Bool:
        match self:
            case PresentedOutcome.Presented(_):
                return True
            case _:
                return False

    def is_discarded(self) -> Bool:
        return not self.is_presented()

    def presented_at(self) -> Optional[Int]:
        match self:
            case PresentedOutcome.Presented(at):
                return at
            case _:
                return Optional[Int]()


@fieldwise_init
struct FramePresented(Copyable, ImplicitlyCopyable):
    var _seq: Int
    var _window: String
    var _has_window: Bool
    var _presented_at: Optional[Int]

    def seq(self) -> Int:
        return self._seq

    def window(self) -> Optional[String]:
        if self._has_window:
            return Optional[String](self._window)
        return Optional[String]()

    def presented_at(self) -> Optional[Int]:
        return self._presented_at


struct ScriptedPresentSource(Copyable):
    """Deterministic stand-in for the platform present source."""
    var landed_seq: List[Int]
    var landed_at: List[Optional[Int]]
    var watch: Bool
    var honour_max: Bool
    var set_watch_calls: List[Bool]  # every poll_and_watch*/set_watch call's flag, in order

    def __init__(out self, honour_max: Bool = True):
        self.landed_seq = List[Int]()
        self.landed_at = List[Optional[Int]]()
        self.watch = False
        self.honour_max = honour_max
        self.set_watch_calls = List[Bool]()

    def land(mut self, drawable_seq: Int, at: Optional[Int]):
        self.landed_seq.append(drawable_seq)
        self.landed_at.append(at)

    def poll_and_watch(mut self, mut out_seq: List[Int], mut out_at: List[Optional[Int]], watch: Bool):
        self.watch = watch
        self.set_watch_calls.append(watch)
        for i in range(len(self.landed_seq)):
            out_seq.append(self.landed_seq[i])
            out_at.append(self.landed_at[i])
        self.landed_seq.clear()
        self.landed_at.clear()

    def poll_and_watch_up_to(mut self, mut out_seq: List[Int], mut out_at: List[Optional[Int]], watch: Bool, max_drawable_seq: Int):
        if not self.honour_max:
            self.poll_and_watch(out_seq, out_at, watch)
            return
        self.watch = watch
        self.set_watch_calls.append(watch)
        var keep_seq = List[Int]()
        var keep_at = List[Optional[Int]]()
        for i in range(len(self.landed_seq)):
            if self.landed_seq[i] <= max_drawable_seq:
                out_seq.append(self.landed_seq[i])
                out_at.append(self.landed_at[i])
            else:
                keep_seq.append(self.landed_seq[i])
                keep_at.append(self.landed_at[i])
        self.landed_seq = keep_seq^
        self.landed_at = keep_at^

    def set_watch(mut self, watch: Bool):
        self.watch = watch
        self.set_watch_calls.append(watch)


comptime WATCH_IDLE: Int = 0
comptime WATCH_WATCHING: Int = 1
comptime ST_WAITING: Int = 0
comptime ST_READY: Int = 1


@fieldwise_init
struct _Pending(Copyable, ImplicitlyCopyable):
    var drawable_seq: Int
    var frame_seq: Int
    var status: Int
    var ready_at: Optional[Int]


def step_watch(mut state: Int, pending_event: Bool) -> Optional[Bool]:
    """`step_watch`; returns the `SetWatch(on)` effect, if any. `pending_event` is Pending, else Drained."""
    if state == WATCH_IDLE and pending_event:
        state = WATCH_WATCHING
        return Optional[Bool](True)
    if state == WATCH_WATCHING and not pending_event:
        state = WATCH_IDLE
        return Optional[Bool](False)
    return Optional[Bool]()


struct FramePresentReports(Copyable):
    var active: Bool
    var window: String
    var has_window: Bool
    var source: ScriptedPresentSource
    var has_source: Bool
    var pending: List[_Pending]  # front is index 0
    var watch: Int
    var delivered: List[FramePresented]
    var completions_seq: List[Int]
    var completions_at: List[Optional[Int]]
    var first_on_display: Optional[Int]

    def __init__(out self, active: Bool = False, window: Optional[String] = Optional[String]()):
        self.active = active
        self.has_window = Bool(window)
        self.window = window.value() if window else String("")
        self.source = ScriptedPresentSource()
        self.has_source = False
        self.pending = List[_Pending]()
        self.watch = WATCH_IDLE
        self.delivered = List[FramePresented]()
        self.completions_seq = List[Int]()
        self.completions_at = List[Optional[Int]]()
        self.first_on_display = Optional[Int]()

    def wanted(self) -> Bool:
        return self.active

    def has_pending(self) -> Bool:
        return self.active and len(self.pending) > 0

    def set_source(mut self, source: ScriptedPresentSource):
        if self.active:
            self.source = source.copy()
            self.has_source = True

    def take_delivered(mut self) -> List[FramePresented]:
        var d = self.delivered.copy()
        self.delivered.clear()
        return d^

    def _push(mut self, drawable_seq: Int, frame_seq: Int):
        if len(self.pending) >= MAX_PENDING:
            _ = self.pending.pop(0)
        self.pending.append(_Pending(drawable_seq, frame_seq, ST_WAITING, Optional[Int]()))

    def push_and_drain(mut self, drawable_seq: Int, frame_seq: Int):
        if not self.active or not self.has_source:
            return
        self._push(drawable_seq, frame_seq)
        self.drain()

    def push_pending(mut self, drawable_seq: Int, frame_seq: Int):
        if not self.active:
            return
        self._push(drawable_seq, frame_seq)

    def waiting_drawables(self) -> List[Int]:
        var out = List[Int]()
        if not self.active:
            return out^
        for i in range(len(self.pending)):
            if self.pending[i].status == ST_WAITING:
                out.append(self.pending[i].drawable_seq)
        return out^

    def _mark_ready(mut self, drawable_seq: Int, at: Optional[Int]):
        for i in range(len(self.pending)):
            if self.pending[i].drawable_seq == drawable_seq and self.pending[i].status == ST_WAITING:
                self.pending[i].status = ST_READY
                self.pending[i].ready_at = at
                return

    def _deliver_front(mut self):
        var ready = List[FramePresented]()
        while len(self.pending) > 0 and self.pending[0].status == ST_READY:
            var e = self.pending.pop(0)
            ready.append(FramePresented(e.frame_seq, self.window, self.has_window, e.ready_at))
        for i in range(len(ready)):
            var f = ready[i]
            if f._presented_at:
                self._record_first_on_display(f._presented_at.value())
            self.delivered.append(f)

    def _record_first_on_display(mut self, at: Int):
        if not self.first_on_display:
            self.first_on_display = Optional[Int](at)

    def apply_completions(mut self, seqs: List[Int], ats: List[Optional[Int]]):
        if not self.active or len(self.pending) == 0:
            return
        for i in range(len(seqs)):
            self._mark_ready(seqs[i], ats[i])
        self._deliver_front()

    def drop_pending(mut self):
        if self.active:
            self.pending.clear()

    def drain(mut self):
        self._drain_inner(Optional[Int]())

    def drain_up_to(mut self, max_drawable_seq: Int):
        self._drain_inner(Optional[Int](max_drawable_seq))

    def max_pending_drawable_seq(self) -> Optional[Int]:
        if not self.active or len(self.pending) == 0:
            return Optional[Int]()
        var m = self.pending[0].drawable_seq
        for i in range(len(self.pending)):
            m = max(m, self.pending[i].drawable_seq)
        return Optional[Int](m)

    def _drain_inner(mut self, max_drawable_seq: Optional[Int]):
        self.completions_seq.clear()
        self.completions_at.clear()
        if not self.active or len(self.pending) == 0 or not self.has_source:
            return
        _ = step_watch(self.watch, True)
        var out_seq = List[Int]()
        var out_at = List[Optional[Int]]()
        if max_drawable_seq:
            self.source.poll_and_watch_up_to(out_seq, out_at, True, max_drawable_seq.value())
        else:
            self.source.poll_and_watch(out_seq, out_at, True)
        for i in range(len(out_seq)):
            self.completions_seq.append(out_seq[i])
            self.completions_at.append(out_at[i])
            self._mark_ready(out_seq[i], out_at[i])
        var ready = List[FramePresented]()
        while len(self.pending) > 0 and self.pending[0].status == ST_READY:
            var e = self.pending.pop(0)
            ready.append(FramePresented(e.frame_seq, self.window, self.has_window, e.ready_at))
        if len(self.pending) == 0:
            var eff = step_watch(self.watch, False)
            if eff:
                self.source.set_watch(eff.value())
        for i in range(len(ready)):
            var f = ready[i]
            if f._presented_at:
                self._record_first_on_display(f._presented_at.value())
            self.delivered.append(f)

    def reset(mut self):
        self.drain()
        if not self.active:
            return
        if len(self.pending) > 0:
            self.pending.clear()
            var eff = step_watch(self.watch, False)
            if eff and self.has_source:
                self.source.set_watch(eff.value())

    def pending_len(self) -> Int:
        return len(self.pending) if self.active else 0

    def is_watching(self) -> Bool:
        return self.active and self.watch == WATCH_WATCHING
