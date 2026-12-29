# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/marks/spans_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# The 7 span tests (off_by_default, on_records_begin_end_pair, first_reach_wins, next_span_walks_slots,
# first_input_marks_once, pair_spans_matches_by_step, nested_span_recorded_first) are ported in
# tests/test_marks.mojo, since spans live in marks/mod.mojo (57.6's file).
# Deferred: timed_returns_the_step_s_value_and_times_it_only_while_on (needs a closure: `timed(names, step)`, not ported).
from std.testing import TestSuite


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
