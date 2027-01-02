# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/support.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_false, assert_true
from rune_paint.atlas import OutlineSupport
from rune_text_raster.raster.support import (
    RasterSupportState,
    lcd_ok,
    note_dual_source,
    note_outlines,
    with_dual_source_for_test,
)


def test_lcd_needs_queued_outline_fills_and_dual_source() raises:
    assert_false(lcd_ok(OutlineSupport.Drawn, Optional[Bool]()))
    assert_false(lcd_ok(OutlineSupport.Drawn, Optional[Bool](False)))
    assert_true(lcd_ok(OutlineSupport.Drawn, Optional[Bool](True)))
    assert_true(lcd_ok(OutlineSupport.MasksOnly, Optional[Bool](True)))
    assert_false(lcd_ok(OutlineSupport.Unavailable, Optional[Bool](True)))


def test_renderer_capabilities_are_owned_and_test_override_isolated() raises:
    var state = RasterSupportState()
    note_outlines(state, OutlineSupport.Drawn)
    note_dual_source(state, True)
    assert_true(state.lcd_ok())
    var isolated = with_dual_source_for_test(state, False)
    assert_false(isolated.lcd_ok())
    assert_true(state.lcd_ok())
    note_outlines(state, OutlineSupport.MasksOnly)
    assert_true(state.lcd_ok())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
