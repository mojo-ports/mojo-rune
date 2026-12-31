# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-speech/src/fake.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Deterministic headless test driver for `Speech[FakeBackend]`.

Changes from Rust:
- Rust `FakeSpeech` is a cloneable `Arc<Mutex<..>>` handle with a sink. Here the state lives in
  `FakeBackend`, which `Speech` owns by value. The driver is the set of free functions below, which take
  `mut speech: Speech[FakeBackend]`. Each one builds the platform event and applies it with
  `speech.deliver(event)`, the same path the Rust sink takes.
- Reach the state through `speech.engine.backend` (for example `speech.engine.backend.spoken`).
- `FakeSpeech::into_backend` is `Speech[FakeBackend](FakeBackend())`.
"""

from rune_speech.lib import Speech
from rune_speech.machine import SpeechBackend
from rune_speech.model import (
    SpeechError,
    SpeechErrorKind,
    SpeechEvent,
    SpeechEventKind,
    SpeechOptions,
    SpeechVoice,
    UtteranceId,
)
from rune_speech.utf16 import Utf16Map, next_word_range


struct FakeUtterance(Copyable, Movable):
    """Record of an utterance submitted to the fake backend."""

    var id: UtteranceId
    var text: String
    var options: SpeechOptions

    def __init__(out self, id: UtteranceId, text: String, options: SpeechOptions):
        self.id = id
        self.text = text
        self.options = options


struct ActiveFake(Copyable, Movable):
    var id: UtteranceId
    var text: String
    var utf16: Utf16Map
    var started: Bool
    var word_cursor: Int

    def __init__(out self, id: UtteranceId, text: String):
        self.id = id
        self.text = text
        self.utf16 = Utf16Map(text)
        self.started = False
        self.word_cursor = 0


struct FakeBackend(SpeechBackend):
    var available: Bool
    var catalog: List[SpeechVoice]
    var spoken: List[FakeUtterance]
    var has_active: Bool
    var active: ActiveFake
    var stop_count: Int

    def __init__(out self):
        self.available = True
        self.catalog = List[SpeechVoice]()
        self.spoken = List[FakeUtterance]()
        self.has_active = False
        self.active = ActiveFake(UtteranceId(0), "")
        self.stop_count = 0

    def is_available(mut self) -> Bool:
        return self.available

    def voices(mut self) -> List[SpeechVoice]:
        return self.catalog.copy()

    def refresh_voices(mut self, mut outbox: List[SpeechEvent]):
        outbox.append(SpeechEvent(SpeechEventKind.VoicesChanged, UtteranceId(0)))

    def speak_utterance(
        mut self,
        id: UtteranceId,
        text: String,
        options: SpeechOptions,
        mut outbox: List[SpeechEvent],
    ) -> Optional[SpeechError]:
        if not self.available:
            return SpeechError(SpeechErrorKind.Unavailable, "fake speech unavailable")
        self.spoken.append(FakeUtterance(id, text, options))
        self.active = ActiveFake(id, text)
        self.has_active = True
        return None

    def pause(mut self, mut outbox: List[SpeechEvent]) -> Bool:
        if self.has_active:
            outbox.append(SpeechEvent(SpeechEventKind.Paused, self.active.id))
        return True

    def resume(mut self, mut outbox: List[SpeechEvent]) -> Bool:
        if self.has_active:
            outbox.append(SpeechEvent(SpeechEventKind.Resumed, self.active.id))
        return True

    def stop(mut self, mut outbox: List[SpeechEvent]):
        self.has_active = False
        self.stop_count += 1

    def peek_id(self) -> Optional[UtteranceId]:
        if not self.has_active:
            return None
        return self.active.id

    def mark_started(mut self) -> Optional[UtteranceId]:
        if not self.has_active:
            return None
        self.active.started = True
        return self.active.id

    def take_word(mut self) -> Optional[Tuple[UtteranceId, Int, Int, Bool]]:
        """Advances the word cursor. Returns (id, start, end, emit_started) or None at the end."""
        if not self.has_active:
            return None
        var r_opt = next_word_range(self.active.text, self.active.word_cursor)
        if not r_opt:
            return None
        var r = r_opt.value()
        self.active.word_cursor = r[1]
        var emit_start = not self.active.started
        self.active.started = True
        return (self.active.id, r[0], r[1], emit_start)

    def utf16_range(self, utf16_start: Int, utf16_len: Int) -> Tuple[Int, Int]:
        return self.active.utf16.range(utf16_start, utf16_len)

    def take_active(mut self) -> Optional[UtteranceId]:
        """Clears the active utterance (Rust `g.active.take()`) and returns its id."""
        if not self.has_active:
            return None
        self.has_active = False
        return self.active.id


def set_available(mut speech: Speech[FakeBackend], available: Bool):
    """Rust `FakeSpeech::set_available`."""
    speech.engine.backend.available = available


def set_voices(mut speech: Speech[FakeBackend], voices: List[SpeechVoice]):
    """Replaces the voice catalog and emits `VoicesChanged`."""
    speech.engine.backend.catalog = voices.copy()
    speech.deliver(SpeechEvent(SpeechEventKind.VoicesChanged, UtteranceId(0)))


def emit_started(mut speech: Speech[FakeBackend]) -> Bool:
    var id_opt = speech.engine.backend.mark_started()
    if not id_opt:
        return False
    speech.deliver(SpeechEvent(SpeechEventKind.Started, id_opt.value()))
    return True


def _word_event(kind: SpeechEventKind, id: UtteranceId, start: Int, end: Int) -> SpeechEvent:
    var e = SpeechEvent(kind, id)
    e.start = start
    e.end = end
    return e


def emit_word(mut speech: Speech[FakeBackend], start: Int, end: Int) -> Bool:
    """Emits `Word` with an explicit UTF-8 byte range."""
    var id_opt = speech.engine.backend.peek_id()
    if not id_opt:
        return False
    speech.deliver(_word_event(SpeechEventKind.Word, id_opt.value(), start, end))
    return True


def emit_word_utf16(mut speech: Speech[FakeBackend], utf16_start: Int, utf16_len: Int) -> Bool:
    """Maps a UTF-16 `(start, len)` span against the active text and emits `Word`."""
    if not speech.engine.backend.has_active:
        return False
    var r = speech.engine.backend.utf16_range(utf16_start, utf16_len)
    var id = speech.engine.backend.active.id
    speech.deliver(_word_event(SpeechEventKind.Word, id, r[0], r[1]))
    return True


def emit_sentence(mut speech: Speech[FakeBackend], start: Int, end: Int) -> Bool:
    """Emits `Sentence` with an explicit UTF-8 byte range."""
    if not speech.engine.backend.has_active:
        return False
    var id = speech.engine.backend.active.id
    speech.deliver(_word_event(SpeechEventKind.Sentence, id, start, end))
    return True


def step_word(mut speech: Speech[FakeBackend]) -> Optional[Tuple[Int, Int]]:
    """Advances to the next word of the active utterance. Emits `Started` on the first step if it has not
    been emitted, then `Word`. Returns the word's UTF-8 byte range."""
    var plan_opt = speech.engine.backend.take_word()
    if not plan_opt:
        return None
    var plan = plan_opt.value()
    var id = plan[0]
    if plan[3]:
        speech.deliver(SpeechEvent(SpeechEventKind.Started, id))
    speech.deliver(_word_event(SpeechEventKind.Word, id, plan[1], plan[2]))
    return (plan[1], plan[2])


def finish_active(mut speech: Speech[FakeBackend]) -> Bool:
    """Completes the active utterance with `Finished`, which advances the FIFO queue."""
    var id_opt = speech.engine.backend.take_active()
    if not id_opt:
        return False
    speech.deliver(SpeechEvent(SpeechEventKind.Finished, id_opt.value()))
    return True


def fail_active(mut speech: Speech[FakeBackend], error: SpeechError) -> Bool:
    """Fails the active utterance with `error`, which advances the FIFO queue."""
    var id_opt = speech.engine.backend.take_active()
    if not id_opt:
        return False
    var e = SpeechEvent(SpeechEventKind.Failed, id_opt.value())
    e.error = error
    speech.deliver(e)
    return True
