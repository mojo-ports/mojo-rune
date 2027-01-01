# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/runtime_pods/frame.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Inline FIFO of `UInt64` ids (`InlineU64s`) and the frame capture queue (`CaptureQueue`).

`CaptureQueue` (part 89.7) keeps the capture callbacks in one list and the ids waiting for the
next frame in another, as upstream does. `enqueue_raw` skips upstream's `el::used::mark_frame_capture`
call, which is not ported.

Not ported: `AfterPresentedQueue` (it needs `AfterPresentedRequest` and `PresentedOutcome` from
frame/after_presented, not yet ported). `InlineU64s.retain`, `for_each` and `extend_outcomes` are
also left out: the first two take closures, the last needs `PresentedOutcome`.
"""

from rune_el.frame.capture import CaptureFn, CaptureKind, CaptureRequest


struct InlineU64s(Copyable, Movable):
    """FIFO of up to 2 ids stored inline, spilling to a list under deeper queueing."""

    var _len: Int
    var _inline: SIMD[DType.uint64, 2]
    var _has_overflow: Bool
    var _overflow: List[UInt64]

    def __init__(out self):
        self._len = 0
        self._inline = SIMD[DType.uint64, 2](0)
        self._has_overflow = False
        self._overflow = List[UInt64]()

    @staticmethod
    def from_one(v: UInt64) -> InlineU64s:
        var s = InlineU64s()
        s._len = 1
        s._inline[0] = v
        return s^

    @staticmethod
    def from_list(v: List[UInt64]) -> InlineU64s:
        var s = InlineU64s()
        if len(v) == 0:
            return s^
        if len(v) == 1:
            return InlineU64s.from_one(v[0])
        if len(v) == 2:
            s._len = 2
            s._inline[0] = v[0]
            s._inline[1] = v[1]
            return s^
        s._has_overflow = True
        s._overflow = v.copy()
        return s^

    def is_empty(self) -> Bool:
        if self._has_overflow:
            return len(self._overflow) == 0
        return self._len == 0

    def len(self) -> Int:
        if self._has_overflow:
            return len(self._overflow)
        return self._len

    def contains(self, v: UInt64) -> Bool:
        if self._has_overflow:
            for x in self._overflow:
                if x == v:
                    return True
            return False
        for i in range(self._len):
            if self._inline[i] == v:
                return True
        return False

    def push_back(mut self, v: UInt64):
        if self._has_overflow:
            self._overflow.append(v)
        elif self._len < 2:
            self._inline[self._len] = v
            self._len += 1
        else:
            # Spill the two inline ids, then the new one, to the overflow list.
            self._overflow = List[UInt64]()
            self._overflow.append(self._inline[0])
            self._overflow.append(self._inline[1])
            self._overflow.append(v)
            self._len = 0
            self._has_overflow = True

    def pop_front(mut self) -> Optional[UInt64]:
        if self._has_overflow:
            if len(self._overflow) == 0:
                return Optional[UInt64](None)
            var first = self._overflow[0]
            var rest = List[UInt64]()
            for i in range(1, len(self._overflow)):
                rest.append(self._overflow[i])
            self._overflow = rest^
            return Optional[UInt64](first)
        if self._len == 0:
            return Optional[UInt64](None)
        var first = self._inline[0]
        self._inline[0] = self._inline[1]
        self._len -= 1
        return Optional[UInt64](first)

    def clear(mut self):
        self._len = 0
        if self._has_overflow:
            self._overflow = List[UInt64]()

    def into_list(self) -> List[UInt64]:
        var out = List[UInt64]()
        if self._has_overflow:
            for x in self._overflow:
                out.append(x)
            return out^
        for i in range(self._len):
            out.append(self._inline[i])
        return out^


struct PendingCapture(Copyable, ImplicitlyCopyable):
    """One pending capture waiting for the next rendered frame."""

    var id: UInt64
    var rect: Optional[SIMD[DType.float32, 4]]
    var kind: CaptureKind

    def __init__(out self, id: UInt64, rect: Optional[SIMD[DType.float32, 4]], kind: CaptureKind):
        self.id = id
        self.rect = rect
        self.kind = kind


struct _CaptureCallback(Movable):
    """A capture callback still waiting for its frame, keyed by its id."""

    var id: UInt64
    var f: Optional[CaptureFn]

    def __init__(out self, id: UInt64, var f: CaptureFn):
        self.id = id
        self.f = Optional[CaptureFn](f^)

    def into_fn(mut self) -> Optional[CaptureFn]:
        return self.f.take()


struct CaptureQueue(Defaultable, Movable):
    """Per-runtime capture request queue and callback registry owned by `HostState`."""

    var next_id: UInt64
    var pending: List[PendingCapture]
    var callbacks: List[_CaptureCallback]

    def __init__(out self):
        self.next_id = 0
        self.pending = List[PendingCapture]()
        self.callbacks = List[_CaptureCallback]()

    def enqueue(mut self, var request: CaptureRequest):
        """Queues a request. A request whose callback was already taken is dropped."""
        var taken = request.take()
        if not taken:
            return
        self._enqueue_inner(request.rect, request.kind, taken.take())

    def enqueue_raw(mut self, rect: Optional[SIMD[DType.float32, 4]], kind: CaptureKind, var callback: CaptureFn):
        """Queues a callback directly (upstream's `--inspect-socket` `snap` path)."""
        self._enqueue_inner(rect, kind, callback^)

    def _enqueue_inner(mut self, rect: Optional[SIMD[DType.float32, 4]], kind: CaptureKind, var callback: CaptureFn):
        self.next_id += 1
        var id = self.next_id
        self.pending.append(PendingCapture(id, rect, kind))
        self.callbacks.append(_CaptureCallback(id, callback^))

    def has_pending(self) -> Bool:
        return len(self.pending) > 0

    def take_pending(mut self) -> List[PendingCapture]:
        """Claims every pending entry for the frame about to render."""
        var out = self.pending.copy()
        self.pending = List[PendingCapture]()
        return out^

    def take_callback(mut self, id: UInt64) -> Optional[CaptureFn]:
        """Removes and returns the callback for `id`, or None when it is not registered."""
        for i in range(len(self.callbacks)):
            if self.callbacks[i].id == id:
                var cb = self.callbacks.pop(i)
                return cb.into_fn()
        return None

    def take_all_unanswered_ids(mut self) -> List[UInt64]:
        """Drops every pending entry and returns the ids of all still-unanswered callbacks.

        A closing window uses this to answer each one once, including readbacks in flight.
        """
        self.pending = List[PendingCapture]()
        var ids = List[UInt64]()
        for i in range(len(self.callbacks)):
            ids.append(self.callbacks[i].id)
        return ids^

    def len_callbacks(self) -> Int:
        return len(self.callbacks)

    def clear(mut self):
        self.pending = List[PendingCapture]()
        self.callbacks = List[_CaptureCallback]()
