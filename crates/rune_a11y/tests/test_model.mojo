# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-a11y/src/model.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_true

from rune_a11y.geometry import Affine
from rune_a11y.model.mod import NodeId
from rune_a11y.model.props import (
    clear_character_lengths,
    clear_character_positions,
    clear_description,
    clear_transform,
    clear_word_starts,
    new_node,
    set_character_lengths,
    set_character_positions,
    set_description,
    set_next_on_line,
    set_transform,
    set_word_starts,
)
from rune_a11y.roles import Role


def test_eq_treats_cleared_empty_more_and_text_run_as_none() raises:
    var plain = new_node(Role.TextRun)

    var cleared_more = new_node(Role.TextRun)
    set_description(cleared_more, "temp")
    clear_description(cleared_more)
    set_transform(cleared_more, Affine.scale(2.0))
    clear_transform(cleared_more)
    assert_true(Bool(cleared_more.more) and cleared_more.more.value().is_empty())
    assert_true(plain == cleared_more)
    assert_true(cleared_more == plain)
    assert_true(plain.eq_ignoring_geometry(cleared_more))
    assert_true(cleared_more.eq_ignoring_geometry(plain))

    var with_transform = new_node(Role.TextRun)
    set_transform(with_transform, Affine.scale(2.0))
    assert_true(not (Bool(with_transform.more) and with_transform.more.value().is_empty()))
    assert_true(not (plain == with_transform))
    assert_true(not (with_transform == plain))
    assert_true(plain.eq_ignoring_geometry(with_transform))

    var cleared_run = new_node(Role.TextRun)
    set_character_lengths(cleared_run, [1])
    clear_character_lengths(cleared_run)
    set_word_starts(cleared_run, [0])
    clear_word_starts(cleared_run)
    set_character_positions(cleared_run, [0.0])
    clear_character_positions(cleared_run)
    assert_true(Bool(cleared_run.text_run) and cleared_run.text_run.value().is_empty())
    assert_true(plain == cleared_run)
    assert_true(cleared_run == plain)
    assert_true(plain.eq_ignoring_geometry(cleared_run))
    assert_true(cleared_run.eq_ignoring_geometry(plain))

    var nonempty_run = new_node(Role.TextRun)
    set_next_on_line(nonempty_run, NodeId(9))
    assert_true(not (plain == nonempty_run))
    assert_true(not plain.eq_ignoring_geometry(nonempty_run))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
