# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-speech/src/machine.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Single-active-utterance FIFO speech state machine, bounded event ring, and backend trait.

Single-threaded port (thread rule): no Mutex, Arc, atomics or Weak sink. Changes from Rust:
- `Arc<dyn SpeechBackend>` becomes a generic `B: SpeechBackend` stored by value in `SpeechEngine[B]`.
- The backend cannot call the engine during a call. It appends its platform events to the `outbox` list
  passed in; the engine applies them right after the call returns, in the same order. Events that
  arrive outside a call go through `SpeechEngine.deliver`.
- `Waker` (`Arc<dyn Fn()>`) becomes a `has_waker` flag and a `wake_count` counter: every place where
  Rust invokes the waker increments `wake_count`. The owner reads the counter to decide what to do.
- `DrainGuard` (unwind safety) is dropped: Mojo has no unwinding here.
- The `Owner` drop hook is `Speech.shutdown()` in lib.mojo; Mojo has no Drop-order guarantee to rely on.
"""

from std.math import isfinite
from rune_speech.model import (
    MAX_UTTERANCE_BYTES,
    SpeechError,
    SpeechErrorKind,
    SpeechEvent,
    SpeechEventKind,
    SpeechOptions,
    SpeechState,
    SpeechVoice,
    UtteranceId,
)


comptime MAX_EVENTS: Int = 256


trait SpeechBackend(Deinitable, Movable):
    """Platform or fake speech backend driven by the FIFO state machine.

    Every method that can produce platform events takes `outbox` and appends to it.
    """

    def is_available(mut self) -> Bool:
        ...

    def voices(mut self) -> List[SpeechVoice]:
        ...

    def refresh_voices(mut self, mut outbox: List[SpeechEvent]):
        ...

    def speak_utterance(
        mut self,
        id: UtteranceId,
        text: String,
        options: SpeechOptions,
        mut outbox: List[SpeechEvent],
    ) -> Optional[SpeechError]:
        ...

    def pause(mut self, mut outbox: List[SpeechEvent]) -> Bool:
        ...

    def resume(mut self, mut outbox: List[SpeechEvent]) -> Bool:
        ...

    def stop(mut self, mut outbox: List[SpeechEvent]):
        ...

    def shutdown(mut self, mut outbox: List[SpeechEvent]):
        self.stop(outbox)


struct QueuedUtterance(Copyable, ImplicitlyCopyable):
    var id: UtteranceId
    var text: String
    var options: SpeechOptions

    def __init__(out self, id: UtteranceId, text: String, options: SpeechOptions):
        self.id = id
        self.text = text
        self.options = options


struct ActiveUtterance(Copyable, ImplicitlyCopyable):
    var id: UtteranceId
    var text: String
    var started_emitted: Bool
    var has_word: Bool
    var word_start: Int
    var word_end: Int
    var has_sentence: Bool
    var sentence_start: Int
    var sentence_end: Int

    def __init__(out self, id: UtteranceId, text: String):
        self.id = id
        self.text = text
        self.started_emitted = False
        self.has_word = False
        self.word_start = 0
        self.word_end = 0
        self.has_sentence = False
        self.sentence_start = 0
        self.sentence_end = 0


enum BackendOpKind(Copyable, ImplicitlyCopyable):
    case Stop
    case Speak
    case Pause
    case Resume
    case Shutdown


struct BackendOp(Copyable, ImplicitlyCopyable):
    """Ordered backend command. `utt` is only used by `Speak`."""

    var kind: BackendOpKind
    var utt: QueuedUtterance

    def __init__(out self, kind: BackendOpKind, utt: QueuedUtterance):
        self.kind = kind
        self.utt = utt


def _is_char_boundary(text: String, idx: Int) -> Bool:
    if idx == text.byte_length():
        return True
    if idx > text.byte_length():
        return False
    var b = text.as_bytes()[idx]
    return (b & 0xC0) != 0x80


def _validate_range(text: String, start0: Int, end0: Int) -> Optional[Tuple[Int, Int]]:
    var n = text.byte_length()
    var start = min(max(start0, 0), n)
    var end = max(min(end0, n), start)
    if _is_char_boundary(text, start) and _is_char_boundary(text, end):
        return (start, end)
    return None


def _oversized_error(length: Int) -> SpeechError:
    return SpeechError(
        SpeechErrorKind.InvalidInput,
        String("utterance length ", length, " bytes exceeds maximum ", MAX_UTTERANCE_BYTES, " bytes"),
    )


def _is_blank(text: String) -> Bool:
    return text.strip().byte_length() == 0


struct SpeechEngine[B: SpeechBackend](Movable):
    """Core state and owned backend. Used by `Speech` in lib.mojo."""

    var backend: Self.B
    var next_id: UInt64
    var state: SpeechState
    var has_active: Bool
    var active: ActiveUtterance
    var queue: List[QueuedUtterance]
    var events: List[SpeechEvent]
    var pending_ops: List[BackendOp]
    var draining_ops: Bool
    var has_waker: Bool
    var wake_count: Int
    var shut_down: Bool

    def __init__(out self, var backend: Self.B, has_waker: Bool):
        self.backend = backend^
        self.next_id = 1
        self.state = SpeechState.Idle
        self.has_active = False
        self.active = ActiveUtterance(UtteranceId(0), "")
        self.queue = List[QueuedUtterance]()
        self.events = List[SpeechEvent]()
        self.pending_ops = List[BackendOp]()
        self.draining_ops = False
        self.has_waker = has_waker
        self.wake_count = 0
        self.shut_down = False

    def _wake(mut self):
        if self.has_waker:
            self.wake_count += 1

    def _invoke(mut self, flag: Bool):
        if flag:
            self.wake_count += 1

    def _alloc_id(mut self) -> UtteranceId:
        var raw = self.next_id
        self.next_id += 1
        return UtteranceId(raw)

    def _push_event(mut self, event: SpeechEvent):
        if len(self.events) >= MAX_EVENTS:
            var idx = -1
            for i in range(len(self.events)):
                if self.events[i].is_boundary():
                    idx = i
                    break
            if idx >= 0:
                _ = self.events.pop(idx)
            elif event.is_boundary():
                # Ring is full of lifecycle events: never evict a lifecycle event for a boundary.
                return
            else:
                _ = self.events.pop(0)
        self.events.append(event)

    def _cancel_active_and_queue(mut self) -> Bool:
        var had_active = False
        if self.has_active:
            had_active = True
            self.has_active = False
            self._push_event(SpeechEvent(SpeechEventKind.Cancelled, self.active.id))
        while len(self.queue) > 0:
            var queued = self.queue.pop(0)
            self._push_event(SpeechEvent(SpeechEventKind.Cancelled, queued.id))
        self.state = SpeechState.Idle
        return had_active

    def _advance_queue(mut self) -> Optional[QueuedUtterance]:
        while len(self.queue) > 0:
            var nxt = self.queue.pop(0)
            if _is_blank(nxt.text):
                self._push_event(SpeechEvent(SpeechEventKind.Finished, nxt.id))
                continue
            self.active = ActiveUtterance(nxt.id, nxt.text)
            self.has_active = True
            self.state = SpeechState.Speaking
            return nxt
        self.state = SpeechState.Idle
        return None

    def _enqueue_op(mut self, kind: BackendOpKind, utt: QueuedUtterance) -> Bool:
        self.pending_ops.append(BackendOp(kind, utt))
        if self.draining_ops:
            return False
        self.draining_ops = True
        return True

    def _enqueue_plain(mut self, kind: BackendOpKind) -> Bool:
        return self._enqueue_op(kind, QueuedUtterance(UtteranceId(0), "", SpeechOptions()))

    def _begin_or_resolve(
        mut self, id: UtteranceId, text: String, options: SpeechOptions
    ) -> Optional[QueuedUtterance]:
        var n = text.byte_length()
        if n > MAX_UTTERANCE_BYTES:
            var e = SpeechEvent(SpeechEventKind.Failed, id)
            e.error = _oversized_error(n)
            self._push_event(e)
            self.state = SpeechState.Idle
            return None
        if _is_blank(text):
            self._push_event(SpeechEvent(SpeechEventKind.Finished, id))
            self.state = SpeechState.Idle
            return None
        self.active = ActiveUtterance(id, text)
        self.has_active = True
        self.state = SpeechState.Speaking
        return QueuedUtterance(id, text, options)

    def speak(mut self, text: String, options: SpeechOptions) -> UtteranceId:
        """Replaces any active and queued utterances with `text`."""
        var id = self._alloc_id()
        if self.shut_down:
            return id
        var need_stop = self._cancel_active_and_queue()
        var start_next = self._begin_or_resolve(id, text, options)
        var drain = False
        if need_stop:
            drain = self._enqueue_plain(BackendOpKind.Stop) or drain
        if start_next:
            drain = self._enqueue_op(BackendOpKind.Speak, start_next.value()) or drain
        var extra = False
        if drain:
            extra = self.drain_backend_ops()
        self._invoke(self.has_waker or extra)
        return id

    def enqueue(mut self, text: String, options: SpeechOptions) -> UtteranceId:
        """Appends `text` to the FIFO queue, starting immediately when idle."""
        var id = self._alloc_id()
        if self.shut_down:
            return id
        if text.byte_length() > MAX_UTTERANCE_BYTES:
            var e = SpeechEvent(SpeechEventKind.Failed, id)
            e.error = _oversized_error(text.byte_length())
            self._push_event(e)
            self._invoke(self.has_waker)
            return id
        if not self.has_active and len(self.queue) == 0:
            var start_next = self._begin_or_resolve(id, text, options)
            var drain = False
            if start_next:
                drain = self._enqueue_op(BackendOpKind.Speak, start_next.value())
            var extra = False
            if drain:
                extra = self.drain_backend_ops()
            self._invoke(self.has_waker or extra)
            return id
        self.queue.append(QueuedUtterance(id, text, options))
        return id

    def pause(mut self):
        if self.shut_down or self.state != SpeechState.Speaking or not self.has_active:
            return
        if self._enqueue_plain(BackendOpKind.Pause):
            var wake = self.drain_backend_ops()
            self._invoke(wake)

    def resume(mut self):
        if self.shut_down or self.state != SpeechState.Paused or not self.has_active:
            return
        if self._enqueue_plain(BackendOpKind.Resume):
            var wake = self.drain_backend_ops()
            self._invoke(wake)

    def stop(mut self):
        var before = len(self.events)
        var need_stop = self._cancel_active_and_queue()
        var drain = False
        if need_stop:
            drain = self._enqueue_plain(BackendOpKind.Stop)
        var had_events = len(self.events) > before or need_stop
        var extra = False
        if drain:
            extra = self.drain_backend_ops()
        self._invoke(extra or (had_events and self.has_waker))

    def cancel(mut self, id: UtteranceId) -> Bool:
        if self.has_active and self.active.id == id:
            self.has_active = False
            self._push_event(SpeechEvent(SpeechEventKind.Cancelled, id))
            var drain = self._enqueue_plain(BackendOpKind.Stop)
            var nxt = self._advance_queue()
            if nxt:
                drain = self._enqueue_op(BackendOpKind.Speak, nxt.value()) or drain
            var extra = False
            if drain:
                extra = self.drain_backend_ops()
            self._invoke(self.has_waker or extra)
            return True
        for i in range(len(self.queue)):
            if self.queue[i].id == id:
                _ = self.queue.pop(i)
                self._push_event(SpeechEvent(SpeechEventKind.Cancelled, id))
                self._invoke(self.has_waker)
                return True
        return False

    def shutdown(mut self):
        if self.shut_down:
            return
        self.shut_down = True
        self.has_active = False
        self.queue.clear()
        self.state = SpeechState.Idle
        self.has_waker = False
        self.pending_ops.clear()
        if self._enqueue_plain(BackendOpKind.Shutdown):
            _ = self.drain_backend_ops()

    def take_events(mut self) -> List[SpeechEvent]:
        var outbox = List[SpeechEvent]()
        for e in self.events:
            outbox.append(e)
        self.events.clear()
        return outbox^

    def drain_backend_ops(mut self) -> Bool:
        """Runs queued backend ops in state-transition order. Returns true when a waker is due.

        Synchronous backend failures advance the queue inside this loop (no recursion).
        """
        var deferred = False
        while True:
            if len(self.pending_ops) == 0:
                self.draining_ops = False
                break
            var op = self.pending_ops.pop(0)
            if op.kind == BackendOpKind.Stop:
                var outbox = List[SpeechEvent]()
                self.backend.stop(outbox)
                self._apply_outbox(outbox)
            elif op.kind == BackendOpKind.Pause:
                var outbox = List[SpeechEvent]()
                _ = self.backend.pause(outbox)
                self._apply_outbox(outbox)
            elif op.kind == BackendOpKind.Resume:
                var outbox = List[SpeechEvent]()
                _ = self.backend.resume(outbox)
                self._apply_outbox(outbox)
            elif op.kind == BackendOpKind.Shutdown:
                var outbox = List[SpeechEvent]()
                self.backend.shutdown(outbox)
                self._apply_outbox(outbox)
            else:
                var nxt = op.utt
                var still_active = not self.shut_down and self.has_active and self.active.id == nxt.id
                if not still_active:
                    continue
                var outbox = List[SpeechEvent]()
                var err = self.backend.speak_utterance(nxt.id, nxt.text, nxt.options, outbox)
                self._apply_outbox(outbox)
                if err:
                    var failed = err.value()
                    if not self.shut_down and self.has_active and self.active.id == nxt.id:
                        self.has_active = False
                        var e = SpeechEvent(SpeechEventKind.Failed, nxt.id)
                        e.error = failed
                        self._push_event(e)
                        var following = self._advance_queue()
                        if following:
                            self.pending_ops.append(BackendOp(BackendOpKind.Speak, following.value()))
                        if not deferred:
                            deferred = self.has_waker
        return deferred

    def _apply_outbox(mut self, outbox: List[SpeechEvent]):
        # Only inside a drain: nested drain requests are impossible (draining_ops is set), so the
        # drain flag from `_apply_sink` is always False here and ignored.
        for e in outbox:
            var r = self._apply_sink(e)
            self._invoke(r[0])

    def deliver(mut self, event: SpeechEvent):
        """Applies a platform event that arrived outside a backend call, then runs any due ops."""
        var r = self._apply_sink(event)
        var extra = False
        if r[1]:
            extra = self.drain_backend_ops()
        self._invoke(r[0] or extra)

    def _apply_sink(mut self, event: SpeechEvent) -> Tuple[Bool, Bool]:
        """Returns (wake, drain_needed). Mirrors the Rust `handle_*` methods."""
        var k = event.kind
        var id = event.id
        if k == SpeechEventKind.VoicesChanged:
            if self.shut_down:
                return (False, False)
            self._push_event(event)
            return (self.has_waker, False)
        if k == SpeechEventKind.Started:
            if self.shut_down or not self.has_active:
                return (False, False)
            if self.active.id != id or self.active.started_emitted:
                return (False, False)
            self.active.started_emitted = True
            self.state = SpeechState.Speaking
            self._push_event(event)
            return (self.has_waker, False)
        if k == SpeechEventKind.Word or k == SpeechEventKind.Sentence:
            if self.shut_down or not self.has_active or self.active.id != id:
                return (False, False)
            var valid = _validate_range(self.active.text, event.start, event.end)
            if not valid:
                return (False, False)
            var rng = valid.value()
            var e = event
            e.start = rng[0]
            e.end = rng[1]
            if k == SpeechEventKind.Word:
                self.active.has_word = True
                self.active.word_start = rng[0]
                self.active.word_end = rng[1]
            else:
                self.active.has_sentence = True
                self.active.sentence_start = rng[0]
                self.active.sentence_end = rng[1]
            self._push_event(e)
            return (self.has_waker, False)
        if k == SpeechEventKind.Paused:
            if self.shut_down or self.state == SpeechState.Paused:
                return (False, False)
            if not self.has_active or self.active.id != id:
                return (False, False)
            self.state = SpeechState.Paused
            self._push_event(event)
            return (self.has_waker, False)
        if k == SpeechEventKind.Resumed:
            if self.shut_down or self.state != SpeechState.Paused:
                return (False, False)
            if not self.has_active or self.active.id != id:
                return (False, False)
            self.state = SpeechState.Speaking
            self._push_event(event)
            return (self.has_waker, False)
        # Finished, Cancelled and Failed: terminal for the active utterance.
        if self.shut_down or not self.has_active or self.active.id != id:
            return (False, False)
        self.has_active = False
        self._push_event(event)
        var nxt = self._advance_queue()
        var drain = False
        if nxt:
            drain = self._enqueue_op(BackendOpKind.Speak, nxt.value())
        return (self.has_waker, drain)

    def is_available(mut self) -> Bool:
        return self.backend.is_available()

    def voices(mut self) -> List[SpeechVoice]:
        return self.backend.voices()

    def refresh_voices(mut self):
        var outbox = List[SpeechEvent]()
        self.backend.refresh_voices(outbox)
        self._apply_outbox(outbox)
