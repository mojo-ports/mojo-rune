# Focused storage tests for step 42 logical Unicode context.
from std.testing import assert_equal, TestSuite
from rune_font.context import OuterContext


def glyphs(first: Int, second: Int) -> List[UInt16]:
    var out = List[UInt16]()
    out.append(UInt16(first))
    out.append(UInt16(second))
    return out^


def codepoints(first: Int, second: Int) -> List[UInt32]:
    var out = List[UInt32]()
    out.append(UInt32(first))
    out.append(UInt32(second))
    return out^


def test_default_and_glyph_only_constructor_keep_codepoint_context_empty() raises:
    var empty = OuterContext()
    assert_equal(len(empty.pre), 0)
    assert_equal(len(empty.post), 0)
    assert_equal(len(empty.pre_codepoints), 0)
    assert_equal(len(empty.post_codepoints), 0)

    var legacy = OuterContext(glyphs(1, 2), glyphs(3, 4))
    assert_equal(legacy.pre[0], UInt16(1))
    assert_equal(legacy.post[1], UInt16(4))
    assert_equal(len(legacy.pre_codepoints), 0)
    assert_equal(len(legacy.post_codepoints), 0)


def test_codepoint_context_order_and_copy() raises:
    # Pre is farthest-to-nearest; post is nearest-to-farthest.
    var outer = OuterContext(
        glyphs(10, 11),
        glyphs(20, 21),
        codepoints(0x61, 0x62),
        codepoints(0x63, 0x64),
    )
    var copied = outer.copy()
    assert_equal(copied.pre_codepoints[0], UInt32(0x61))
    assert_equal(copied.pre_codepoints[1], UInt32(0x62))
    assert_equal(copied.post_codepoints[0], UInt32(0x63))
    assert_equal(copied.post_codepoints[1], UInt32(0x64))
    assert_equal(copied.pre[1], UInt16(11))
    assert_equal(copied.post[0], UInt16(20))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
