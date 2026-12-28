# Ported from Rune (https://github.com/anomalyco/rune), system_fonts/dispatch.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.sys.info import CompilationTarget
from std.testing import TestSuite, assert_true

from rune_text_fonts.collection import FontCollection
from rune_text_fonts.fonts_blob import BlobIds
from rune_text_fonts.sysfont_preload import SystemFontPreloader
from rune_text_fonts.sysfont_preload_collection import preload_and_register_system_fallback


def test_core_text_fallback_blobs_register_in_collection() raises:
    comptime if CompilationTarget.is_macos():
        var preloader = SystemFontPreloader[True]()
        var ids = BlobIds()
        var collection = FontCollection()
        var registered = preload_and_register_system_fallback(
            preloader, collection, [UInt32(0x4E2D)], None, ids
        )
        var maps_han = False
        for family in collection.families:
            for face in family.faces:
                if collection.glyph_for(face, UInt32(0x4E2D)):
                    maps_han = True
        assert_true(registered > 0)
        assert_true(collection.family_count() > 0)
        assert_true(maps_han)
        preloader.rest()


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
