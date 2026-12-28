# Ported from Rune (https://github.com/anomalyco/rune), system_fonts/dispatch.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.sys.info import CompilationTarget
from std.testing import TestSuite, assert_true

from rune_text_fonts.collection import FontCollection
from rune_text_fonts.fonts_blob import BlobIds
from rune_text_fonts.sysfont_preload import SystemFontPreloader


def test_core_text_fallback_blobs_register_in_collection() raises:
    comptime if CompilationTarget.is_macos():
        var preloader = SystemFontPreloader[True]()
        var ids = BlobIds()
        var entries = preloader.preload_fallback_entries([UInt32(0x4E2D)], None, ids)
        assert_true(len(entries) > 0)

        var collection = FontCollection()
        var registered = 0
        var maps_han = False
        for entry in entries:
            var bytes = List[UInt8](entry.blob.as_bytes())
            var groups = collection.register_blob(entry.blob.id(), bytes^, None)
            registered += len(groups)
            for group in groups:
                for face in group.faces:
                    if collection.glyph_for(face, UInt32(0x4E2D)):
                        maps_han = True
        assert_true(registered > 0)
        assert_true(collection.family_count() > 0)
        assert_true(maps_han)
        preloader.rest()


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
