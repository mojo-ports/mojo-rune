from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text_types.tt_icon import Icon
from rune_text_types.tt_icon_data import IconCacheKey
from rune_text_types.tt_icon_source_value import IconSourceValue
from rune_text_types.tt_owned_icon_value import OwnedIconValue


def assert_key(key: IconCacheKey, generation: UInt64) raises:
    match key:
        case IconCacheKey.Dynamic(value):
            assert_equal(value, generation)
        case _:
            assert_true(False)


def test_static_and_dynamic_source_identity_and_projection() raises:
    var static = IconSourceValue.Static(77, Icon("catalog", 16.0, "<path/>"))
    var static_same = IconSourceValue.Static(77, Icon("other-copy", 20.0, "<circle/>"))
    var dynamic = IconSourceValue.Dynamic(OwnedIconValue.from_parts(9, "runtime", 24.0, "<path/>"))
    var dynamic_same = IconSourceValue.Dynamic(OwnedIconValue.from_parts(9, "new data", 25.0, "<circle/>"))
    assert_true(static.is_static())
    assert_false(static.is_dynamic())
    assert_true(dynamic.is_dynamic())
    assert_false(dynamic.is_static())
    assert_true(static.same_identity(static_same))
    assert_true(dynamic.same_identity(dynamic_same))
    assert_false(static.same_identity(dynamic))
    assert_equal(static.name(), "catalog")
    assert_equal(dynamic.name(), "runtime")
    assert_equal(static.body(), "<path/>")
    assert_equal(dynamic.view(), Float32(24.0))
    assert_true(Bool(static.view_box()))
    assert_key(dynamic.cache_key(), 9)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
