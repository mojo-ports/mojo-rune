# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/mmap.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.ffi import external_call
from std.os import remove, rmdir
from std.os.path import join
from std.pathlib import Path
from std.sys.info import CompilationTarget
from std.tempfile import mkdtemp
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_text_fonts.sysfont_file_loader import load_file


def test_mutable_font_files_are_owned_even_above_the_mapping_threshold() raises:
    var dir = mkdtemp(prefix="rune-font-loader-")
    var path = join(dir, "mutable.ttf")
    try:
        var before = List[UInt8](length=16 * 1024, fill=17)
        Path(path).write_bytes(before)
        var file = load_file(path)
        assert_true(Bool(file))
        assert_false(file.value().is_mapped())
        Path(path).write_bytes(List[UInt8]())
        assert_false(Bool(load_file(path)))
        assert_equal(len(file.value().as_bytes()), len(before))
        assert_equal(file.value().as_bytes()[0], UInt8(17))
    finally:
        remove(path)
        rmdir(dir)


def test_directory_and_fifo_are_rejected() raises:
    var dir = mkdtemp(prefix="rune-font-loader-")
    var path = join(dir, "fifo")
    var c_path = path + "\0"
    assert_equal(external_call["mkfifo", Int32](c_path.as_bytes().unsafe_ptr(), UInt32(0o600)), 0)
    try:
        assert_false(Bool(load_file(dir)))
        assert_false(Bool(load_file(path)))
    finally:
        remove(path)
        rmdir(dir)


def test_immutable_system_font_maps_through_a_symlink() raises:
    comptime if CompilationTarget.is_macos():
        var dir = mkdtemp(prefix="rune-font-loader-")
        var path = join(dir, "font.ttc")
        var c_path = path + "\0"
        var system = String("/System/Library/Fonts/Menlo.ttc")
        var c_system = system + "\0"
        assert_equal(external_call["symlink", Int32](
            c_system.as_bytes().unsafe_ptr(), c_path.as_bytes().unsafe_ptr()
        ), 0)
        try:
            var direct = load_file(system)
            var through_link = load_file(path)
            assert_true(Bool(direct))
            assert_true(Bool(through_link))
            assert_true(direct.value().is_mapped())
            assert_true(through_link.value().is_mapped())
            var a = direct.value().as_bytes()
            var b = through_link.value().as_bytes()
            assert_equal(len(a), len(b))
            for i in range(12):
                assert_equal(a[i], b[i])
        finally:
            remove(path)
            rmdir(dir)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
