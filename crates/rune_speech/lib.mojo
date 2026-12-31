# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-speech/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Public `Speech` handle: FIFO text-to-speech over any `SpeechBackend`.

Single-threaded port. `Speech[B]` owns one backend `B` (no Arc, no Owner/Drop). Call `shutdown()`
when done, which Rust does from `Drop`. `Speech::fake`, `Speech::new` and the platform backends
are not here: they come with their own parts and pass their backend to `Speech[B](backend, ...)`.
"""

from rune_speech.machine import SpeechBackend, SpeechEngine
from rune_speech.model import (
    SpeechEvent,
    SpeechOptions,
    SpeechState,
    SpeechVoice,
    UtteranceId,
)


struct Speech[B: SpeechBackend](Movable):
    var engine: SpeechEngine[Self.B]

    def __init__(out self, var backend: Self.B):
        """Synthesizer with no wake callback."""
        self.engine = SpeechEngine[Self.B](backend^, False)

    def __init__(out self, var backend: Self.B, has_waker: Bool):
        """Synthesizer whose wake callback is installed (`has_waker`); see `wake_count()`."""
        self.engine = SpeechEngine[Self.B](backend^, has_waker)

    def set_waker(mut self):
        self.engine.has_waker = True

    def wake_count(self) -> Int:
        return self.engine.wake_count

    def is_available(mut self) -> Bool:
        return self.engine.is_available()

    def voices(mut self) -> List[SpeechVoice]:
        return self.engine.voices()

    def refresh_voices(mut self):
        self.engine.refresh_voices()

    def speak(mut self, text: String, options: SpeechOptions) -> UtteranceId:
        """Cancels any active and queued utterances and immediately starts speaking `text`."""
        return self.engine.speak(text, options)

    def enqueue(mut self, text: String, options: SpeechOptions) -> UtteranceId:
        """Appends `text` to the FIFO utterance queue, starting immediately when idle."""
        return self.engine.enqueue(text, options)

    def pause(mut self):
        self.engine.pause()

    def resume(mut self):
        self.engine.resume()

    def stop(mut self):
        self.engine.stop()

    def cancel(mut self, id: UtteranceId) -> Bool:
        """Cancels a specific active or queued utterance; `True` if it was found."""
        return self.engine.cancel(id)

    def state(self) -> SpeechState:
        return self.engine.state

    def is_speaking(self) -> Bool:
        return self.engine.state == SpeechState.Speaking

    def is_paused(self) -> Bool:
        return self.engine.state == SpeechState.Paused

    def is_active(self) -> Bool:
        return self.engine.has_active

    def queued_count(self) -> Int:
        return len(self.engine.queue)

    def active_utterance(self) -> Optional[UtteranceId]:
        if self.engine.has_active:
            return self.engine.active.id
        return None

    def active_word(self) -> Optional[Tuple[UtteranceId, Int, Int]]:
        if self.engine.has_active and self.engine.active.has_word:
            var a = self.engine.active
            return (a.id, a.word_start, a.word_end)
        return None

    def active_sentence(self) -> Optional[Tuple[UtteranceId, Int, Int]]:
        if self.engine.has_active and self.engine.active.has_sentence:
            var a = self.engine.active
            return (a.id, a.sentence_start, a.sentence_end)
        return None

    def take_events(mut self) -> List[SpeechEvent]:
        """Drains and returns all buffered events in FIFO order."""
        return self.engine.take_events()

    def deliver(mut self, event: SpeechEvent):
        """Platform event that arrived outside a backend call (the Rust `SpeechSink` methods)."""
        self.engine.deliver(event)

    def shutdown(mut self):
        """Stops playback and shuts the backend down (Rust `Drop` for the last handle)."""
        self.engine.shutdown()
