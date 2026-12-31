# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-transfer/src/drag_out/macos/uti.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Upstream has no tests for this file; these check the mapping through UTType and CoreServices.
from std.testing import TestSuite, assert_true, assert_false
from rune_transfer.drag_out.macos.uti import ext_to_uti, mime_to_uti


def test_png_extension_resolves_to_a_data_uti() raises:
    var uti = ext_to_uti("png")
    assert_true(Bool(uti))
    # The system UTI database may synthesize a dynamic identifier on a fresh profile.
    assert_true(uti.value().startswith("public.") or uti.value().startswith("dyn."), uti.value())


def test_unregistered_mime_maps_to_a_dynamic_uti() raises:
    var uti = mime_to_uti("application/x-rune")
    assert_true(Bool(uti))
    assert_true(uti.value().startswith("dyn."), uti.value())


def test_empty_input_has_no_uti() raises:
    assert_false(Bool(mime_to_uti("")))
    assert_false(Bool(ext_to_uti("")))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
