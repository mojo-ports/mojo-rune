# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-speech/src/fake_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Unit tests for the `FakeBackend` deterministic test driver."""

from std.testing import TestSuite, assert_equal, assert_true
from rune_speech.fake import (
    FakeBackend,
    emit_sentence,
    emit_word_utf16,
    finish_active,
    set_voices,
    step_word,
)
from rune_speech.lib import Speech
from rune_speech.model import SpeechEventKind, SpeechOptions, SpeechState, SpeechVoice, SpeechVoiceQuality


def _sub(text: String, start: Int, end: Int) -> String:
    return String(text[byte=start:end])


def test_fake_speech_voices_step_word_pause_resume_and_utf16() raises:
    var speech = Speech[FakeBackend](FakeBackend())
    assert_true(speech.is_available())

    var voices = List[SpeechVoice]()
    voices.append(
        SpeechVoice("en-us-1", "Alex", "en-US")
        .with_quality(SpeechVoiceQuality.Enhanced)
        .with_default(True)
    )
    set_voices(speech, voices)
    assert_equal(len(speech.voices()), 1)
    assert_equal(speech.voices()[0].name, "Alex")
    var first_events = speech.take_events()
    assert_equal(len(first_events), 1)
    assert_true(first_events[0].kind == SpeechEventKind.VoicesChanged)

    var text = "Hello 😀 world"
    var opts = (
        SpeechOptions()
        .with_voice("en-us-1")
        .with_rate(Float32(1.25))
        .with_pitch(Float32(1.1))
        .with_volume(Float32(0.8))
    )
    var id = speech.speak(text, opts)
    assert_true(speech.state() == SpeechState.Speaking)
    assert_true(speech.is_speaking())
    assert_true(speech.is_active())

    # Step through words deterministically.
    var w1 = step_word(speech).value()
    assert_equal(_sub(text, w1[0], w1[1]), "Hello")
    var aw1 = speech.active_word().value()
    assert_true(aw1[0] == id)
    assert_equal(aw1[1], w1[0])
    assert_equal(aw1[2], w1[1])

    var w2 = step_word(speech).value()
    assert_equal(_sub(text, w2[0], w2[1]), "😀")

    # Pause / resume cycle.
    speech.pause()
    assert_true(speech.state() == SpeechState.Paused)
    assert_true(speech.is_paused())
    speech.resume()
    assert_true(speech.state() == SpeechState.Speaking)

    # Explicit UTF-16 word callback: "world" after the 2-unit emoji is at 6 + 2 + 1 = 9.
    assert_true(emit_word_utf16(speech, 9, 5))
    var aw2 = speech.active_word().value()
    assert_equal(aw2[1], 11)
    assert_equal(aw2[2], 16)
    assert_equal(_sub(text, 11, 16), "world")

    # Sentence boundary tracking.
    assert_true(emit_sentence(speech, 0, text.byte_length()))
    var as1 = speech.active_sentence().value()
    assert_equal(as1[1], 0)
    assert_equal(as1[2], text.byte_length())

    var w3 = step_word(speech).value()
    assert_equal(_sub(text, w3[0], w3[1]), "world")
    assert_true(not step_word(speech))

    assert_true(finish_active(speech))
    assert_true(speech.state() == SpeechState.Idle)
    assert_true(not speech.active_word())
    assert_true(not speech.active_sentence())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
