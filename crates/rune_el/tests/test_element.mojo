# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true

from rune_core.color import Color
from rune_el.element import ElArena, ElId, col, el, row, text
from rune_layout.length import Len
from rune_layout.types import Display, FlexDirection, Position


@fieldwise_init
struct State:
    var presses: Int


def increment(mut state: State):
    state.presses += 1


def reset(mut state: State):
    state.presses = 0


def test_press_dispatch_and_roles() raises:
    var arena = ElArena[State]()
    var add = arena.append(el[State]().on_press(reset).on_press(increment))
    var empty = arena.append(el[State]())
    var clear = arena.append(text[State]("Reset").on_press(reset))
    var custom = arena.append(row[State]().role("heading").on_press(increment))
    var group = arena.append(col[State]().role("group").on_press(increment))
    assert_equal(arena.roles[Int(add)], "button")
    assert_equal(arena.roles[Int(empty)], "group")
    assert_equal(arena.roles[Int(clear)], "text")
    assert_equal(arena.roles[Int(custom)], "heading")
    assert_equal(arena.roles[Int(group)], "button")
    assert_equal(arena.explicit_groups[Int(group)], False)

    var state = State(2)
    arena.dispatch_press(add, state)
    assert_equal(state.presses, 3)
    arena.dispatch_press(empty, state)
    assert_equal(state.presses, 3)
    arena.dispatch_press(clear, state)
    assert_equal(state.presses, 0)


def test_builder_and_arena_fields() raises:
    var arena = ElArena[State]()
    var leaf = arena.append(text[State]("Rune").color(Color.BLACK()).wrap().key("label"))
    var spacer = arena.append(row[State]())
    var children: List[ElId] = [spacer]
    var parent_builder = (
        col[State]().size(120.0, 80.0).padding(4.0).gaps(7.0, 9.0)
        .fill(Color.WHITE()).radius(2.5).border(1.25, Color.BLACK())
        .child(leaf).children(children)
    )
    assert_equal(parent_builder.child_count(), 2)
    assert_equal(parent_builder.child_at(0), leaf)
    var parent = Int(arena.append(parent_builder))

    assert_equal(arena.children[parent][0], leaf)
    assert_equal(arena.children[parent][1], spacer)
    assert_equal(arena.keys[Int(leaf)].value(), "label")
    assert_true(arena.texts[Int(leaf)].value().wrap)
    assert_true(arena.texts[Int(leaf)].value().inked)
    assert_equal(arena.texts[Int(leaf)].value().content, "Rune")
    assert_true(arena.styles[parent].display() == Display.Flex)
    assert_true(arena.styles[parent].position() == Position.Relative)
    assert_true(arena.styles[parent].flex_direction() == FlexDirection.Column)
    assert_true(arena.styles[parent].size_w.eq(Len.length(120.0)))
    assert_true(arena.styles[parent].size_h.eq(Len.length(80.0)))
    assert_true(arena.styles[parent].gap_h.eq(Len.length(7.0)))
    assert_true(arena.styles[parent].gap_w.eq(Len.length(9.0)))
    assert_true(arena.styles[parent].border().left.eq(Len.zero()))
    assert_equal(arena.visuals[parent].border_width, 1.25)
    assert_equal(arena.visuals[parent].radii[0], 2.5)


def test_invalid_child_keeps_arena_in_sync() raises:
    var arena = ElArena[State]()
    var rejected = False
    try:
        _ = arena.append(row[State]().child(ElId(0)))
    except:
        rejected = True
    assert_true(rejected)
    var first = arena.append(row[State]())
    assert_equal(first, ElId(0))
    assert_equal(len(arena.styles), 1)
    assert_equal(len(arena.children), 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
