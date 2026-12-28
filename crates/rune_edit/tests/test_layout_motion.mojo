# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/caret_motion_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal
from rune_edit.layout_motion import CaretStop, EditLayout, LayoutNavigator
from rune_edit.single_line import TextEdit


def _layout() -> EditLayout:
    var layout = EditLayout()
    layout.add_line(
        0,
        2,
        List[CaretStop]([CaretStop(0, 0), CaretStop(1, 1), CaretStop(2, 2)]),
    )
    layout.add_line(
        2,
        4,
        List[CaretStop]([CaretStop(2, 0), CaretStop(3, 1), CaretStop(4, 2)]),
    )
    layout.add_line(
        4,
        6,
        List[CaretStop]([CaretStop(4, 0), CaretStop(5, 1), CaretStop(6, 2)]),
    )
    return layout^


def test_vertical_motion_keeps_goal_column_over_short_visual_lines() raises:
    var edit = TextEdit("abcdef")
    edit.set_caret(1)
    var layout = _layout()
    var nav = LayoutNavigator()
    nav.move_vertical(edit, layout, True)
    assert_equal(edit.focus, 3)
    nav.move_vertical(edit, layout, True)
    assert_equal(edit.focus, 5)
    nav.move_vertical(edit, layout, False)
    assert_equal(edit.focus, 3)


def test_page_motion_uses_rows_and_shift_extends_selection() raises:
    var edit = TextEdit("abcdef")
    edit.set_caret(5)
    var layout = _layout()
    var nav = LayoutNavigator()
    nav.move_page(edit, layout, False, True, 2)
    assert_equal((edit.anchor, edit.focus), (5, 1))
    nav.reset()
    nav.move_page(edit, layout, True, False, 2)
    assert_equal((edit.anchor, edit.focus), (5, 5))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
