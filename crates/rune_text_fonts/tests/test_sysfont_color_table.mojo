from std.os import remove, rmdir
from std.os.path import join
from std.pathlib import Path
from std.tempfile import mkdtemp
from std.testing import TestSuite, assert_false, assert_true

from rune_text_fonts.sysfont_color_table import file_has_color_table


def _sfnt(tag: String, count: UInt16 = 1) -> List[UInt8]:
    var bytes: List[UInt8] = [0, 1, 0, 0, UInt8(count >> 8), UInt8(count), 0, 0, 0, 0, 0, 0]
    bytes.extend(tag.as_bytes())
    bytes.extend(List[UInt8](length=12, fill=0))
    return bytes^


def test_sfnt_requires_a_complete_directory() raises:
    var dir = mkdtemp(prefix="rune-color-table-")
    var path = join(dir, "face.ttf")
    try:
        for tag in ["COLR", "CBDT", "sbix"]:
            Path(path).write_bytes(_sfnt(String(tag)))
            assert_true(file_has_color_table(path))
            assert_true(file_has_color_table(path, UInt32(0)))
            assert_false(file_has_color_table(path, UInt32(1)))
        for tag in ["CPAL", "cmap", "SVG "]:
            Path(path).write_bytes(_sfnt(String(tag)))
            assert_false(file_has_color_table(path))
        Path(path).write_bytes(_sfnt("COLR", 2))
        assert_false(file_has_color_table(path))
        Path(path).write_bytes(_sfnt("COLR", 1025))
        assert_false(file_has_color_table(path))
    finally:
        remove(path)
        rmdir(dir)


def test_collection_selects_faces_and_skips_invalid_directories() raises:
    var dir = mkdtemp(prefix="rune-color-table-")
    var path = join(dir, "faces.ttc")
    try:
        var bytes: List[UInt8] = [116, 116, 99, 102, 0, 1, 0, 0, 0, 0, 0, 3]
        bytes.extend([255, 255, 255, 255, 0, 0, 0, 24, 0, 0, 0, 52])
        bytes.extend(_sfnt("cmap"))
        bytes.extend(_sfnt("sbix"))
        Path(path).write_bytes(bytes)
        assert_true(file_has_color_table(path))
        assert_false(file_has_color_table(path, UInt32(0)))
        assert_false(file_has_color_table(path, UInt32(1)))
        assert_true(file_has_color_table(path, UInt32(2)))
        assert_false(file_has_color_table(path, UInt32(3)))
    finally:
        remove(path)
        rmdir(dir)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
