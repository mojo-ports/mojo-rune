# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/installed/sfnt.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.os import remove, rmdir
from std.os.path import join
from std.pathlib import Path
from std.sys.info import CompilationTarget
from std.tempfile import mkdtemp
from std.testing import TestSuite, assert_false, assert_true

from rune_text_fonts.sysfont_monospace import file_is_monospace


def test_monospace_reads_post_or_panose() raises:
    var dir = mkdtemp(prefix="rune-monospace-")
    var path = join(dir, "font.ttf")
    try:
        var bytes = List[UInt8](length=102, fill=0)
        bytes[1] = 1
        bytes[5] = 2
        bytes[12] = 0x70  # post, offset 44, length 16
        bytes[13] = 0x6F
        bytes[14] = 0x73
        bytes[15] = 0x74
        bytes[23] = 44
        bytes[27] = 16
        bytes[28] = 0x4F  # OS/2, offset 60, length 42
        bytes[29] = 0x53
        bytes[30] = 0x2F
        bytes[31] = 0x32
        bytes[39] = 60
        bytes[43] = 42
        bytes[59] = 1
        Path(path).write_bytes(bytes)
        assert_true(file_is_monospace(path, 0))
        assert_false(file_is_monospace(path, 1))

        bytes[59] = 0
        bytes[92] = 2
        bytes[95] = 9
        Path(path).write_bytes(bytes)
        assert_true(file_is_monospace(path))
        bytes[95] = 8
        Path(path).write_bytes(bytes)
        assert_false(file_is_monospace(path))
    finally:
        remove(path)
        rmdir(dir)


def test_monospace_reads_an_installed_collection_face() raises:
    comptime if CompilationTarget.is_macos():
        assert_true(file_is_monospace("/System/Library/Fonts/Menlo.ttc", 0))
        assert_false(file_is_monospace("/System/Library/Fonts/Menlo.ttc", UInt32.max))
        assert_false(file_is_monospace("/System/Library/Fonts/Helvetica.ttc", 0))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
