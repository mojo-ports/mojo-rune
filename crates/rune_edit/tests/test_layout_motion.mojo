# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/caret_motion_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true
from rune_core.text import Affinity
from rune_edit.layout_motion import (
    CaretStop,
    EditLayout,
    LayoutNavigator,
    SavedVisualCaret,
)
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


def _long_row(start: Int) -> List[CaretStop]:
    var stops = List[CaretStop]()
    for i in range(6):
        var affinity = Affinity.Upstream if i == 5 else Affinity.Downstream
        stops.append(CaretStop(start + i, Float32(i), affinity))
    return stops^


def test_vertical_motion_keeps_a_goal_column_for_each_caret() raises:
    var layout = EditLayout()
    layout.add_line(0, 5, _long_row(0))
    layout.add_line(
        5,
        6,
        List[CaretStop](
            [
                CaretStop(5, 0.0, Affinity.Downstream),
                CaretStop(6, 1.0, Affinity.Upstream),
            ]
        ),
    )
    layout.add_line(6, 11, _long_row(6))
    layout.add_line(11, 16, _long_row(11))
    layout.add_line(
        16,
        17,
        List[CaretStop](
            [
                CaretStop(16, 0.0, Affinity.Downstream),
                CaretStop(17, 1.0, Affinity.Upstream),
            ]
        ),
    )
    layout.add_line(17, 22, _long_row(17))

    var edit = TextEdit("abcdefghijklmnopqrstuv")
    edit.set_carets(List[Tuple[Int, Int]]([(2, 2), (13, 13)]))
    var nav = LayoutNavigator()
    nav.move_vertical(edit, layout, True)
    assert_equal(edit.carets(), List[Tuple[Int, Int]]([(6, 6), (17, 17)]))
    var saved = nav.snapshot_carets(edit)
    edit.set_caret(0)
    nav.restore_carets(edit, saved)
    assert_equal(edit.carets(), List[Tuple[Int, Int]]([(6, 6), (17, 17)]))
    nav.move_vertical(edit, layout, True)
    assert_equal(edit.carets(), List[Tuple[Int, Int]]([(8, 8), (19, 19)]))


def test_vertical_motion_retains_bidi_affinity_in_saved_carets() raises:
    var layout = EditLayout()
    layout.add_line(
        0,
        1,
        List[CaretStop](
            [
                CaretStop(0, 0.0),
                CaretStop(1, 1.0, Affinity.Downstream),
                CaretStop(1, 5.0, Affinity.Upstream),
            ]
        ),
    )
    layout.add_line(
        2,
        3,
        List[CaretStop](
            [
                CaretStop(2, 1.0, Affinity.Downstream),
                CaretStop(3, 5.0, Affinity.Upstream),
            ]
        ),
    )

    var edit = TextEdit("abc")
    edit.set_caret(1)
    var nav = LayoutNavigator()
    nav.restore_carets(
        edit,
        List[SavedVisualCaret](
            [SavedVisualCaret(1, 1, Optional[Float32](5.0), Affinity.Upstream)]
        ),
    )
    nav.move_vertical(edit, layout, True)
    assert_equal(edit.focus, 3)
    assert_true(nav.snapshot_carets(edit)[0].affinity == Affinity.Upstream)
    nav.move_vertical(edit, layout, False)
    assert_equal(edit.focus, 1)


def test_bidi_affinity_selects_the_visual_row_at_a_wrap_boundary() raises:
    var layout = EditLayout()
    layout.add_line(
        0,
        1,
        List[CaretStop](
            [CaretStop(0, 0.0), CaretStop(1, 1.0, Affinity.Upstream)]
        ),
    )
    layout.add_line(
        1,
        2,
        List[CaretStop]([CaretStop(1, 0.0), CaretStop(2, 1.0)]),
    )
    layout.add_line(
        2,
        3,
        List[CaretStop]([CaretStop(2, 0.0), CaretStop(3, 1.0)]),
    )

    var upstream = TextEdit("abcd")
    upstream.set_caret(1)
    var upstream_nav = LayoutNavigator()
    upstream_nav.restore_carets(
        upstream,
        List[SavedVisualCaret](
            [SavedVisualCaret(1, 1, Optional[Float32](1.0), Affinity.Upstream)]
        ),
    )
    upstream_nav.move_vertical(upstream, layout, True)
    assert_equal(upstream.focus, 2)

    var downstream = TextEdit("abcd")
    downstream.set_caret(1)
    var downstream_nav = LayoutNavigator()
    downstream_nav.restore_carets(
        downstream,
        List[SavedVisualCaret](
            [
                SavedVisualCaret(
                    1, 1, Optional[Float32](1.0), Affinity.Downstream
                )
            ]
        ),
    )
    downstream_nav.move_vertical(downstream, layout, True)
    assert_equal(downstream.focus, 3)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
