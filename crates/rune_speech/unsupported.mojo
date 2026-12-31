# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-speech/src/unsupported.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Fallback backend for targets without a native text-to-speech implementation.

Every call reports unsupported (or does nothing), and the voice list is empty. Rust's
`Arc<dyn SpeechBackend>` return from `new(sink)` becomes a plain value: the caller passes it to
`Speech[UnsupportedBackend](UnsupportedBackend(), ...)`. It never emits events, so it takes no sink.
"""

from rune_speech.machine import SpeechBackend
from rune_speech.model import SpeechError, SpeechErrorKind, SpeechEvent, SpeechOptions, SpeechVoice, UtteranceId


struct UnsupportedBackend(SpeechBackend):
    def __init__(out self):
        pass

    def is_available(mut self) -> Bool:
        return False

    def voices(mut self) -> List[SpeechVoice]:
        return List[SpeechVoice]()

    def refresh_voices(mut self, mut outbox: List[SpeechEvent]):
        pass

    def speak_utterance(
        mut self,
        id: UtteranceId,
        text: String,
        options: SpeechOptions,
        mut outbox: List[SpeechEvent],
    ) -> Optional[SpeechError]:
        return SpeechError(SpeechErrorKind.Unsupported, "")

    def pause(mut self, mut outbox: List[SpeechEvent]) -> Bool:
        return False

    def resume(mut self, mut outbox: List[SpeechEvent]) -> Bool:
        return False

    def stop(mut self, mut outbox: List[SpeechEvent]):
        pass
