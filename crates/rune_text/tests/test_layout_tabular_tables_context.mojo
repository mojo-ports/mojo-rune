# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/tabular/tables/context.rs tests.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Regression tests for contextual tabular lookup checks."""
from std.collections import List, Optional
from std.testing import assert_equal, assert_true, TestSuite

from rune_font.audit.context import ChainedSequenceContext, SequenceContext
from rune_font.audit.layout import LookupFlag
from rune_font.audit.slice import Bytes
from rune_font.be import GSUB
from rune_text.layout.tabular.tables.context import check_chained_context, check_sequence_context
from rune_text.layout.tabular.tables.run import PosGlyphs, RunState


def _be(words: List[UInt16]) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(len(words)):
        out.append(UInt8((words[i] >> 8) & 0xFF))
        out.append(UInt8(words[i] & 0xFF))
    return out^


def _state(glyphs: List[UInt16]) -> RunState:
    var out = RunState()
    for i in range(len(glyphs)):
        out.digit_slot.append(Optional[Int]())
        out.pos_glyphs.append(PosGlyphs.single(glyphs[i]))
    return out^


def _chain_f1(back0: UInt16, back1: UInt16) -> List[UInt8]:
    var words = List[UInt16]()
    for value in [UInt16(1), UInt16(8), UInt16(1), UInt16(14), UInt16(1), UInt16(1), UInt16(3), UInt16(1), UInt16(4), UInt16(2), back0, back1, UInt16(1), UInt16(0), UInt16(1), UInt16(0), UInt16(7)]:
        words.append(value)
    return _be(words)


def test_chained_backtrack_order_and_nested_target() raises:
    var state = _state([UInt16(1), UInt16(2), UInt16(3), UInt16(4)])
    var reverse_raw = _chain_f1(UInt16(2), UInt16(1))
    var reverse = ChainedSequenceContext.parse_subtable(Bytes(reverse_raw^), GSUB)
    var nested = List[Tuple[Int, UInt16]]()
    assert_true(check_chained_context(reverse, LookupFlag(0), state, nested))
    assert_equal(len(nested), 1)
    assert_equal(nested[0][0], 2)
    assert_equal(nested[0][1], UInt16(7))

    var forward_raw = _chain_f1(UInt16(1), UInt16(2))
    var forward = ChainedSequenceContext.parse_subtable(Bytes(forward_raw^), GSUB)
    var no_nested = List[Tuple[Int, UInt16]]()
    assert_true(check_chained_context(forward, LookupFlag(0), state, no_nested))
    assert_equal(len(no_nested), 0)


def test_chained_class_sequence_handles_more_than_inline_seen_classes() raises:
    var state = _state([UInt16(1), UInt16(2), UInt16(3), UInt16(4)])
    state.add_glyph_at(0, UInt16(10000))
    for gid in range(10000, 10015):
        state.add_glyph_at(1, UInt16(gid))

    var words = List[UInt16]()
    for value in [UInt16(2), UInt16(16), UInt16(26), UInt16(34), UInt16(70), UInt16(2), UInt16(0), UInt16(78), UInt16(2), UInt16(1), UInt16(10000), UInt16(10014), UInt16(0), UInt16(1), UInt16(1), UInt16(1), UInt16(1), UInt16(1), UInt16(10000), UInt16(15), UInt16(1), UInt16(2), UInt16(3), UInt16(4), UInt16(5), UInt16(6), UInt16(7), UInt16(8), UInt16(9), UInt16(10), UInt16(11), UInt16(12), UInt16(13), UInt16(14), UInt16(1), UInt16(1), UInt16(4), UInt16(1), UInt16(1), UInt16(1), UInt16(4), UInt16(1), UInt16(1), UInt16(2), UInt16(0), UInt16(1), UInt16(1), UInt16(1), UInt16(0), UInt16(9)]:
        words.append(value)
    var raw = _be(words)
    var context = ChainedSequenceContext.parse_subtable(Bytes(raw^), GSUB)
    var nested = List[Tuple[Int, UInt16]]()
    assert_true(check_chained_context(context, LookupFlag(0), state, nested))
    assert_equal(len(nested), 1)
    assert_equal(nested[0][0], 1)
    assert_equal(nested[0][1], UInt16(9))


def test_context_bounds_and_nested_digit_target_are_fail_closed() raises:
    var digit_state = RunState()
    digit_state.digit_slot.append(Optional[Int](0))
    var digit_set = List[UInt16]()
    for _ in range(10):
        digit_set.append(UInt16(1))
    digit_state.cur_digit.append(digit_set.copy())
    digit_state.observed_digits.append(digit_set.copy())
    digit_state.pos_glyphs.append(PosGlyphs.single(UInt16(1)))
    var raw = _be([UInt16(3), UInt16(1), UInt16(1), UInt16(12), UInt16(0), UInt16(0), UInt16(1), UInt16(1), UInt16(1)])
    var context = SequenceContext.parse_subtable(Bytes(raw^), GSUB)
    var nested = List[Tuple[Int, UInt16]]()
    assert_true(not check_sequence_context(context, LookupFlag(0), digit_state, nested))
    assert_equal(len(nested), 0)

    var short_state = _state([UInt16(1)])
    var out_of_bounds_raw = _be([UInt16(3), UInt16(2), UInt16(0), UInt16(10), UInt16(16), UInt16(1), UInt16(1), UInt16(1), UInt16(1), UInt16(1), UInt16(1)])
    var out_of_bounds = SequenceContext.parse_subtable(Bytes(out_of_bounds_raw^), GSUB)
    var none = List[Tuple[Int, UInt16]]()
    assert_true(check_sequence_context(out_of_bounds, LookupFlag(0), short_state, none))
    assert_equal(len(none), 0)

    var empty_state = RunState()
    var bad_sequence = _be([UInt16(3), UInt16(1), UInt16(0), UInt16(0)])
    var bad_chain = _be([UInt16(3), UInt16(0), UInt16(0), UInt16(0), UInt16(1), UInt16(0)])
    var sequence_rejected = True
    try:
        var bad = SequenceContext.parse_subtable(Bytes(bad_sequence^), GSUB)
        var ignored = List[Tuple[Int, UInt16]]()
        sequence_rejected = not check_sequence_context(bad, LookupFlag(0), empty_state, ignored)
    except:
        pass
    assert_true(sequence_rejected)
    var chain_rejected = True
    try:
        var bad = ChainedSequenceContext.parse_subtable(Bytes(bad_chain^), GSUB)
        var ignored = List[Tuple[Int, UInt16]]()
        chain_rejected = not check_chained_context(bad, LookupFlag(0), empty_state, ignored)
    except:
        pass
    assert_true(chain_rejected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
