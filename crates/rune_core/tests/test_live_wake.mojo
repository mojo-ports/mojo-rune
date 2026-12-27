# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/live/wake_tests.rs (two sequential tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Build: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_core/tests/test_live_wake.mojo
# The interleaving walk (every_ordering_...) is in test_live_threads.mojo as a deterministic equivalent.
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_core.live_store import LiveStore


def test_hiding_during_publication_stays_silent_until_the_show() raises:
    var s = LiveStore()
    var w = s.new_wake()
    # Publisher makes the wake pending, then pauses before its callback.
    var stored = s.wake_set_pending(w)
    # A hide lands and finishes in that gap.
    s.wake_visible(w, False)
    # The publisher resumes.
    s.wake_after_publish(w, stored)
    assert_equal(s.wake_fires[Int(w)], 0)
    assert_equal(s.wake_fires_hidden[Int(w)], 0)
    assert_true(s.wake_probe(w)[1])
    # The show delivers exactly that one wake.
    s.wake_visible(w, True)
    assert_equal(s.wake_fires[Int(w)], 1)
    assert_equal(s.wake_fires_hidden[Int(w)], 0)


def test_showing_during_publication_wakes_once() raises:
    # Publisher first: its store, then the show, then its wake.
    var s1 = LiveStore()
    var w1 = s1.new_wake()
    s1.wake_visible(w1, False)
    var stored1 = s1.wake_set_pending(w1)
    s1.wake_visible(w1, True)
    s1.wake_after_publish(w1, stored1)
    assert_equal(s1.wake_fires[Int(w1)], 1)
    assert_equal(s1.wake_fires_hidden[Int(w1)], 0)

    # Show first: its store, then the publisher's store and wake, then the show's wake.
    var s2 = LiveStore()
    var w2 = s2.new_wake()
    s2.wake_visible(w2, False)
    var stored2 = s2.wake_set_visible(w2, True)
    s2.wake_notify(w2)
    s2.wake_after_visibility(w2, True, stored2)
    assert_equal(s2.wake_fires[Int(w2)], 1)
    assert_equal(s2.wake_fires_hidden[Int(w2)], 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
