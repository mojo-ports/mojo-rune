# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-runtime/src/a11y/announcement.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for the window-scoped announcement queue."""

from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_runtime.a11y.announcement import Announcement, LiveRegion, MAX_QUEUED_PER_LANE


def test_say_installs_and_words_suffix_toggles() raises:
    var a = Announcement()
    a.say("saved", LiveRegion.Polite, True, 0.0)
    var w = a.words()
    assert_true(Bool(w))
    assert_equal(w.value()[0], "saved")
    assert_true(w.value()[1] == LiveRegion.Polite)
    a.mark_delivered()
    a.say("saved", LiveRegion.Polite, True, 1.0)
    # Repeating the same words changes the name through the suffix parity.
    assert_equal(a.words().value()[0], "saved\u200b")


def test_blank_and_off_are_ignored() raises:
    var a = Announcement()
    a.say("   ", LiveRegion.Polite, True, 0.0)
    a.say("hi", LiveRegion.Off, True, 0.0)
    assert_false(a.has_queued())
    assert_false(Bool(a.words()))


def test_assertive_preempts_undelivered_polite() raises:
    var a = Announcement()
    a.say("first", LiveRegion.Polite, True, 0.0)
    a.say("alert", LiveRegion.Assertive, True, 0.0)
    var w = a.words().value()
    assert_true(w[1] == LiveRegion.Assertive)
    var all = a.take_all()
    assert_equal(len(all), 2)
    assert_equal(all[0][0], "alert")
    assert_equal(all[1][0], "first")


def test_lane_is_bounded() raises:
    var a = Announcement()
    a.say("active", LiveRegion.Polite, True, 0.0)
    for i in range(MAX_QUEUED_PER_LANE + 3):
        a.say("p" + String(i), LiveRegion.Polite, True, 0.0)
    var all = a.take_all()
    assert_equal(len(all), 1 + MAX_QUEUED_PER_LANE)
    assert_equal(all[0][0], "active")
    assert_equal(all[1][0], "p3")


def test_recent_window() raises:
    var a = Announcement()
    a.say("x", LiveRegion.Polite, True, 100.0)
    assert_true(a.recent(1000.0))
    assert_false(a.recent(1700.0))


def test_note_region_settle_announces_once() raises:
    var a = Announcement()
    a.begin_region_settle_pass()
    a.note_region_settle(5, 1, "done", LiveRegion.Polite, False, True, 0.0)
    assert_true(a.has_queued() or Bool(a.words()))
    a.mark_delivered()
    var before = a.said
    a.begin_region_settle_pass()
    a.note_region_settle(5, 1, "done", LiveRegion.Polite, False, True, 0.0)
    assert_equal(a.said, before)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
