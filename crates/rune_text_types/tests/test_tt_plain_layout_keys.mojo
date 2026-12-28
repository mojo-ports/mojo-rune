from std.testing import TestSuite, assert_equal, assert_not_equal
from rune_core.tok import TextStyle
from rune_text_types.tt_plain_layout_keys import plain_layout_keys


def test_empty_family_hash_and_unwrapped_width_keep_shape_identity() raises:
    var style = TextStyle(12.0, 400.0)
    var keys = plain_layout_keys("abc", style, 1.0, None, 0)
    assert_equal(keys[0], keys[1])
    assert_equal(keys[1], keys[2])


def test_family_features_and_width_mix_at_the_correct_layers() raises:
    var style = TextStyle(12.0, 400.0)
    var plain = plain_layout_keys("abc", style, 1.0, None, 0)
    var family = plain_layout_keys("abc", style, 1.0, None, 0x1234)
    var width = plain_layout_keys("abc", style, 1.0, Optional(Float32(20.0)), 0)
    assert_equal(plain[0], family[0])
    assert_not_equal(plain[1], family[1])
    assert_not_equal(plain[2], width[2])


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
