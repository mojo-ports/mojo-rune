# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/used.rs (latch behaviour).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Upstream has no tests for used.rs; these check the latch rules the file states.
from std.testing import TestSuite, assert_true, assert_false

from rune_core.render_used import RenderUsed
from rune_el.el.used import ElUsed


def test_every_latch_starts_false() raises:
    var u = ElUsed()
    assert_false(u.selection_used())
    assert_false(u.clipboard_used())
    assert_false(u.drag_out_used())
    assert_false(u.popup_menu_used())
    assert_false(u.file_dialog_used())
    assert_false(u.share_used())
    assert_false(u.retained_region_used())
    assert_false(u.virtual_grid_used())


def test_edit_implies_selection_and_marks_layer_isolation() raises:
    var u = ElUsed()
    var r = RenderUsed()
    u.mark_edit(r)
    assert_true(u.selection_used())
    assert_true(r.layer_isolation_used())


def test_selection_folds_into_clipboard_drag_out_and_popup_menu() raises:
    var u = ElUsed()
    var r = RenderUsed()
    u.mark_selection(r)
    assert_true(u.clipboard_used())
    assert_true(u.drag_out_used())
    assert_true(u.popup_menu_used())
    assert_false(u.file_dialog_used())


def test_clipboard_alone_does_not_imply_selection() raises:
    var u = ElUsed()
    u.mark_clipboard()
    assert_true(u.clipboard_used())
    assert_false(u.selection_used())


def test_shader_marks_wgsl_compiler() raises:
    var u = ElUsed()
    var r = RenderUsed()
    u.mark_shader(r)
    assert_true(r.wgsl_compiler_used())


def test_retained_region_marks_layer_isolation() raises:
    var u = ElUsed()
    var r = RenderUsed()
    u.mark_retained_region(r)
    assert_true(u.retained_region_used())
    assert_true(r.layer_isolation_used())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
