from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text_types.tt_icon_data import IconCacheKey
from rune_text_types.tt_owned_icon_value import OwnedIconValue


def assert_dynamic_key(key: IconCacheKey, generation: UInt64) raises:
    match key:
        case IconCacheKey.Dynamic(value):
            assert_equal(value, generation)
        case IconCacheKey.Static(_):
            assert_true(False)


def test_owned_value_exposes_data_hash_size_and_cache_identity() raises:
    var icon = OwnedIconValue.from_parts(9, "star", 24.0, "<path/>")
    assert_equal(icon.id(), UInt64(9))
    assert_equal(icon.name(), StringSpan("star"))
    assert_equal(icon.view(), Float32(24.0))
    assert_equal(icon.body(), StringSpan("<path/>"))
    assert_equal(icon.approx_bytes(), UInt(67))
    assert_dynamic_key(icon.cache_key(), 9)
    assert_true(icon.content_hash() != UInt64(0))
    assert_equal(icon.data().name, StringSpan("star"))


def test_identity_and_content_are_independent() raises:
    var a = OwnedIconValue.from_parts(1, "star", 24.0, "<path/>")
    var same_content = OwnedIconValue.from_parts(2, "star", 24.0, "<path/>")
    var changed_content = OwnedIconValue.from_parts(1, "star", 25.0, "<path/>")
    assert_false(a.same_identity(same_content))
    assert_true(a.same_content(same_content))
    assert_true(a.same_identity(changed_content))
    assert_false(a.same_content(changed_content))


def test_svg_constructor_uses_zero_view() raises:
    var icon = OwnedIconValue.svg(33, "raw", "<svg viewBox=\"0 0 12 12\"></svg>")
    assert_equal(icon.view(), Float32(0.0))
    assert_dynamic_key(icon.cache_key(), 33)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
