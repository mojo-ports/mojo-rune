# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-speech/src/machine_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Unit tests for the single-active-utterance FIFO speech state machine.

Thread rule: the Rust `concurrent_speak_and_stop_*` test (4 threads) runs its operations in one
sequential interleaving here. The Rust waker closure that re-enters `Speech` becomes a `wake_count`
check (`has_waker` plus the counter), because Mojo has no closures.
"""

from std.math import inf, nan
from std.testing import TestSuite, assert_equal, assert_true
from rune_speech.fake import (
    FakeBackend,
    emit_started,
    emit_word,
    fail_active,
    finish_active,
    set_available,
)
from rune_speech.lib import Speech
from rune_speech.machine import MAX_EVENTS
from rune_speech.model import (
    MAX_UTTERANCE_BYTES,
    SpeechError,
    SpeechErrorKind,
    SpeechEvent,
    SpeechEventKind,
    SpeechOptions,
    SpeechState,
    UtteranceId,
)


def _fresh() -> Speech[FakeBackend]:
    return Speech[FakeBackend](FakeBackend())


def _is_failed(e: SpeechEvent, id: UtteranceId, kind: SpeechErrorKind) -> Bool:
    return e.kind == SpeechEventKind.Failed and e.id == id and e.error.kind == kind


def test_options_clamping_and_non_finite_ignored() raises:
    var opts = (
        SpeechOptions()
        .with_rate(Float32(10.0))
        .with_pitch(Float32(0.1))
        .with_volume(Float32(2.5))
        .with_rate(nan[DType.float32]())
        .with_pitch(inf[DType.float32]())
        .with_volume(-inf[DType.float32]())
    )
    assert_equal(opts.rate, Float32(4.0))
    assert_equal(opts.pitch, Float32(0.5))
    assert_equal(opts.volume, Float32(1.0))

    var cleared = (
        SpeechOptions()
        .with_voice("v1")
        .with_voice("")
        .with_language("en-US")
        .with_language("")
    )
    assert_true(not cleared.has_voice)
    assert_true(not cleared.has_language)


def test_speak_replaces_active_and_queued_utterances() raises:
    var speech = _fresh()
    var opts = SpeechOptions()

    var id1 = speech.enqueue("first", opts)
    var id2 = speech.enqueue("second", opts)
    assert_true(speech.active_utterance().value() == id1)
    assert_equal(speech.queued_count(), 1)

    var id3 = speech.speak("replacement", opts)
    assert_true(speech.active_utterance().value() == id3)
    assert_equal(speech.queued_count(), 0)
    assert_true(speech.state() == SpeechState.Speaking)

    var events = speech.take_events()
    assert_equal(len(events), 2)
    assert_true(events[0].kind == SpeechEventKind.Cancelled and events[0].id == id1)
    assert_true(events[1].kind == SpeechEventKind.Cancelled and events[1].id == id2)
    assert_equal(len(speech.engine.backend.spoken), 2)
    assert_true(speech.engine.backend.spoken[1].id == id3)


def test_enqueue_fifo_advances_on_finish_and_fail() raises:
    var speech = _fresh()
    var opts = SpeechOptions()

    var id1 = speech.enqueue("one", opts)
    var id2 = speech.enqueue("two", opts)
    var id3 = speech.enqueue("three", opts)
    assert_true(speech.active_utterance().value() == id1)
    assert_equal(speech.queued_count(), 2)

    assert_true(emit_started(speech))
    assert_true(finish_active(speech))
    assert_true(speech.active_utterance().value() == id2)
    assert_equal(speech.queued_count(), 1)

    assert_true(fail_active(speech, SpeechError(SpeechErrorKind.Backend, "boom")))
    assert_true(speech.active_utterance().value() == id3)
    assert_equal(speech.queued_count(), 0)

    assert_true(finish_active(speech))
    assert_true(not speech.active_utterance())
    assert_true(speech.state() == SpeechState.Idle)

    var events = speech.take_events()
    assert_equal(len(events), 4)
    assert_true(events[0].kind == SpeechEventKind.Started and events[0].id == id1)
    assert_true(events[1].kind == SpeechEventKind.Finished and events[1].id == id1)
    assert_true(events[2].kind == SpeechEventKind.Failed and events[2].id == id2)
    assert_true(events[2].error == SpeechError(SpeechErrorKind.Backend, "boom"))
    assert_true(events[3].kind == SpeechEventKind.Finished and events[3].id == id3)


def test_cancel_queued_and_active_utterances() raises:
    var speech = _fresh()
    var opts = SpeechOptions()

    var id1 = speech.enqueue("one", opts)
    var id2 = speech.enqueue("two", opts)
    var id3 = speech.enqueue("three", opts)

    # Cancel a queued utterance without disturbing the active one.
    assert_true(speech.cancel(id2))
    assert_true(not speech.cancel(id2))
    assert_true(speech.active_utterance().value() == id1)
    assert_equal(speech.queued_count(), 1)

    # Cancel the active utterance: advances immediately to id3.
    assert_true(speech.cancel(id1))
    assert_true(speech.active_utterance().value() == id3)
    assert_equal(speech.queued_count(), 0)

    var events = speech.take_events()
    assert_equal(len(events), 2)
    assert_true(events[0].kind == SpeechEventKind.Cancelled and events[0].id == id2)
    assert_true(events[1].kind == SpeechEventKind.Cancelled and events[1].id == id1)


def test_max_utterance_bytes_and_empty_whitespace_handling() raises:
    var speech = _fresh()
    var opts = SpeechOptions()

    var huge = String("a") * (MAX_UTTERANCE_BYTES + 1)
    var bad_id = speech.speak(huge, opts)
    assert_true(speech.state() == SpeechState.Idle)
    assert_equal(len(speech.engine.backend.spoken), 0)
    var events = speech.take_events()
    assert_equal(len(events), 1)
    assert_true(_is_failed(events[0], bad_id, SpeechErrorKind.InvalidInput))

    var empty_id = speech.speak("   \t\n  ", opts)
    assert_true(speech.state() == SpeechState.Idle)
    assert_equal(len(speech.engine.backend.spoken), 0)
    events = speech.take_events()
    assert_equal(len(events), 1)
    assert_true(events[0].kind == SpeechEventKind.Finished and events[0].id == empty_id)

    # A queued empty utterance finishes deterministically, in FIFO order, when its turn comes.
    var real_id = speech.enqueue("hi", opts)
    var ws_id = speech.enqueue("   ", opts)
    var tail_id = speech.enqueue("bye", opts)
    assert_true(finish_active(speech))
    assert_true(speech.active_utterance().value() == tail_id)
    events = speech.take_events()
    assert_equal(len(events), 2)
    assert_true(events[0].kind == SpeechEventKind.Finished and events[0].id == real_id)
    assert_true(events[1].kind == SpeechEventKind.Finished and events[1].id == ws_id)


def test_bounded_ring_evicts_word_events_before_lifecycle_events() raises:
    var speech = _fresh()
    var id = speech.speak("hello world", SpeechOptions())
    assert_true(emit_started(speech))
    for i in range(MAX_EVENTS + 40):
        if i % 2 == 0:
            assert_true(emit_word(speech, 0, 5))
        else:
            assert_true(emit_word(speech, 6, 11))
    assert_true(finish_active(speech))

    var events = speech.take_events()
    assert_equal(len(events), MAX_EVENTS)
    assert_true(events[0].kind == SpeechEventKind.Started and events[0].id == id)
    assert_true(events[len(events) - 1].kind == SpeechEventKind.Finished)
    assert_true(events[len(events) - 1].id == id)


def test_waker_counts_every_wake_and_reads_state() raises:
    # Rust: a closure that re-enters `Speech` runs outside the mutex. Mojo: the waker is a flag plus a
    # counter, and the owner reads `wake_count()` after each call. Re-entry needs no check here.
    var speech = Speech[FakeBackend](FakeBackend(), True)
    var _id = speech.speak("hello world", SpeechOptions())
    assert_true(speech.state() == SpeechState.Speaking)
    assert_true(emit_started(speech))
    assert_true(emit_word(speech, 0, 5))
    assert_true(finish_active(speech))
    assert_true(speech.wake_count() >= 4)


def test_shutdown_stops_and_shuts_down_backend() raises:
    # Rust: drop of the last clone calls stop and shutdown. Mojo: `Speech` has no Drop, so the test calls
    # `shutdown()` explicitly, which is the Drop replacement (see lib.mojo).
    var speech = _fresh()
    var _id = speech.speak("keep going", SpeechOptions())
    assert_equal(speech.engine.backend.stop_count, 0)
    assert_true(speech.is_active())

    speech.shutdown()
    assert_equal(speech.engine.backend.stop_count, 1)
    # Late fake events after shutdown are safely ignored.
    assert_true(not finish_active(speech))


def test_deep_synchronously_failing_queue_advances_iteratively() raises:
    var speech = _fresh()
    var opts = SpeechOptions()

    # Keep the first utterance active while queuing 2,000 utterances, then mark the backend unavailable.
    var first = speech.enqueue("seed", opts)
    var count = 2000
    var last_id = first
    for i in range(count):
        last_id = speech.enqueue(String("item ", i), opts)
    assert_equal(speech.queued_count(), count)

    set_available(speech, False)
    assert_true(finish_active(speech))
    assert_true(speech.state() == SpeechState.Idle)
    assert_equal(speech.queued_count(), 0)
    assert_true(not speech.active_utterance())

    var events = speech.take_events()
    assert_equal(len(events), MAX_EVENTS)
    assert_true(_is_failed(events[len(events) - 1], last_id, SpeechErrorKind.Unavailable))


def test_speak_and_stop_interleaved_keep_backend_serialized_with_state() raises:
    # Thread rule: the Rust test spawns 4 threads. This runs the same operations as one sequential
    # interleaving (thread t outer, operation i inner).
    var speech = _fresh()
    var opts = SpeechOptions()
    for t in range(4):
        for i in range(50):
            var id = speech.speak(String("t", t, "-", i), opts)
            if i % 7 == 0:
                _ = speech.cancel(id)
    speech.stop()
    assert_true(speech.state() == SpeechState.Idle)
    assert_true(not speech.active_utterance())
    assert_equal(speech.queued_count(), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
