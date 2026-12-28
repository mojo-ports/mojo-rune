# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/marks_tests.rs and marks/spans_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_equal, TestSuite
from rune_core.marks.mod import *


def count(m: Marks, name: String) -> Int:
    var n = 0
    var all = m.marks()
    for i in range(len(all)):
        if all[i].name == name:
            n += 1
    return n


def find(m: Marks, name: String) -> Optional[Int64]:
    var all = m.marks()
    for i in range(len(all)):
        if all[i].name == name:
            return Optional[Int64](all[i].at)
    return None


def test_mark_at_records_supplied_timestamp_and_keeps_first_wins() raises:
    var m = Marks()
    var earlier = now_ns() - 42_000_000
    var later = earlier + 20_000_000
    m.mark_at("test.mark_at.first_wins", earlier)
    m.mark_at("test.mark_at.first_wins", later)
    assert_equal(count(m, "test.mark_at.first_wins"), 1)
    assert_equal(find(m, "test.mark_at.first_wins").value(), earlier)


def test_scope_isolates_presented_and_on_display_marks() raises:
    var earlier = now_ns() - 25_000_000
    var later = earlier + 10_000_000
    var m = Marks()
    assert_true(m.counting())
    assert_equal(len(m.marks()), 0)
    m.on_display(earlier)
    m.on_display(later)
    assert_equal(find(m, "frame.first.on_display").value(), earlier)
    assert_true(m.on_display_recorded())
    assert_true(m.presented())
    assert_true(not m.counting())
    m.loop_waits()
    assert_equal(count(m, "frame.first.presented"), 1)
    assert_equal(count(m, "input.ready"), 1)
    assert_equal(count(m, "text.complete"), 1)
    assert_true(not m.presented())  # only the first present is "first"
    # A second store starts clean.
    var fresh = Marks()
    assert_true(fresh.counting())
    assert_equal(len(fresh.marks()), 0)


def test_totals_stop_once_presented() raises:
    var m = Marks()
    m.add("text.glyphs", 5)
    m.add("text.glyphs", 7)
    _ = m.presented()
    m.add("text.glyphs", 100)
    var ms = m.metrics()
    assert_equal(len(ms), 1)
    assert_equal(ms[0].total, 12)
    m.note("uber", "a")
    m.note("uber", "b")
    assert_equal(len(m.notes()), 1)
    assert_equal(m.notes()[0].value, "a")
    assert_true(m.noted("uber"))
    assert_true(not m.noted("adapter"))


def test_text_missed_delays_text_complete_and_inputs_mark_once() raises:
    var m = Marks()
    m.text_missed()
    assert_true(m.presented())
    assert_equal(count(m, "text.complete"), 0)
    _ = m.presented()
    assert_equal(count(m, "text.complete"), 1)
    m.input_arrived(True)
    m.input_arrived(True)
    m.input_arrived(False)
    m.input_handled(True)
    m.input_handled(False)
    assert_equal(count(m, "input.key.arrived"), 1)
    assert_equal(count(m, "input.press.arrived"), 1)
    assert_equal(count(m, "input.key.handled"), 1)
    assert_equal(count(m, "input.press.handled"), 1)


def test_spans_off_by_default_records_nothing() raises:
    var m = Marks()
    assert_true(not m.spans_on())
    var begin = m.span_start()
    assert_true(not begin)
    m.span_end(begin, "test.step.begin", "test.step.end")
    m.span_note("test.step", "installed")
    m.first_input("key")
    assert_true(not m.next_span(["test.wake.1.begin", "test.wake.2.begin"], ["test.wake.1.end", "test.wake.2.end"]))
    assert_equal(len(m.marks()), 0)
    assert_equal(len(m.notes()), 0)


def test_spans_on_records_begin_end_pair_and_note() raises:
    var m = Marks()
    m.record_spans()
    assert_true(m.spans_on())
    var begin = m.span_start()
    assert_true(Bool(begin))
    m.span_end(begin, "test.step.begin", "test.step.end")
    m.span_note("test.step", "installed")
    var all = m.spans()
    assert_equal(len(all), 1)
    assert_equal(all[0].name, "test.step")
    assert_equal(all[0].begin, begin.value())
    assert_true(all[0].end >= all[0].begin)
    assert_equal(len(m.notes()), 1)
    assert_equal(m.notes()[0].key, "test.step")
    assert_equal(m.notes()[0].value, "installed")


def test_first_reach_wins_for_spans() raises:
    var m = Marks()
    m.record_spans()
    var first = now_ns()
    m.span_end(Optional[Int64](first), "test.step.begin", "test.step.end")
    m.span_end(Optional[Int64](first + 5_000_000), "test.step.begin", "test.step.end")
    var all = m.spans()
    assert_equal(len(all), 1)
    assert_equal(all[0].begin, first)


def test_next_span_walks_slots_then_stops() raises:
    var m = Marks()
    m.record_spans()
    var b: List[String] = ["test.wake.1.begin", "test.wake.2.begin"]
    var e: List[String] = ["test.wake.1.end", "test.wake.2.end"]
    assert_equal(m.next_span(b, e).value(), 0)
    m.span_end(m.span_start(), b[0], e[0])
    assert_equal(m.next_span(b, e).value(), 1)
    m.span_end(m.span_start(), b[1], e[1])
    assert_true(not m.next_span(b, e))


def test_first_input_marks_once_with_its_kind() raises:
    var m = Marks()
    m.record_spans()
    m.first_input("press")
    m.first_input("key")
    assert_equal(count(m, "startup.input.first"), 1)
    assert_equal(len(m.notes()), 1)
    assert_equal(m.notes()[0].value, "press")


def test_pair_spans_matches_by_step_and_orders_by_begin() raises:
    var t0 = now_ns()
    var ms: Int64 = 1_000_000
    var marks = List[Mark]()
    marks.append(Mark("gpu.begin", t0))
    marks.append(Mark("startup.b.end", t0 + 9 * ms))
    marks.append(Mark("startup.b.begin", t0 + 4 * ms))
    marks.append(Mark("startup.a.begin", t0 + 1 * ms))
    marks.append(Mark("startup.a.end", t0 + 3 * ms))
    marks.append(Mark("startup.open.begin", t0 + 5 * ms))
    marks.append(Mark("startup.a.begin.end", t0 + 8 * ms))
    var spans = pair_spans(marks)
    assert_equal(len(spans), 2)  # unpaired begins are left out
    assert_equal(spans[0].name, "startup.a")
    assert_equal(spans[1].name, "startup.b")
    assert_equal(spans[0].duration(), 2 * ms)
    assert_equal(spans[1].duration(), 5 * ms)
    assert_true(spans[1].contains(t0 + 6 * ms))
    assert_true(not spans[1].contains(t0 + 10 * ms))


def test_nested_span_recorded_first_still_sorts_inside() raises:
    var t0 = now_ns()
    var ms: Int64 = 1_000_000
    var marks = List[Mark]()
    marks.append(Mark("inner.begin", t0 + 2 * ms))
    marks.append(Mark("inner.end", t0 + 4 * ms))
    marks.append(Mark("outer.begin", t0 + 1 * ms))
    marks.append(Mark("outer.end", t0 + 6 * ms))
    var spans = pair_spans(marks)
    assert_equal(spans[0].name, "outer")
    assert_equal(spans[1].name, "inner")
    assert_true(spans[0].contains(spans[1].begin) and spans[0].contains(spans[1].end))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
