from std.memory import bitcast
from std.testing import TestSuite, assert_equal, assert_not_equal
from rune_core.tok import Family, TextStyle
from rune_core.color import Color
from rune_text_types.tt_span import Span as TextSpan
from rune_text_types.tt_pill import PillChip
from rune_text_types.tt_text_shape_hash import shape_key, text_hash


def test_paint_only_changes_do_not_invalidate_layout_hash() raises:
    var plain: List[TextSpan] = [TextSpan.new(0, 3)]
    var colored: List[TextSpan] = [TextSpan.new(0, 3).with_color(Color(0.0, 1.0, 0.0, 1.0))]
    var style = TextStyle(12.0, 400.0)
    assert_equal(text_hash("abc", Span(plain), style, 1.0), text_hash("abc", Span(colored), style, 1.0))


def test_layout_span_and_width_affect_hash() raises:
    var plain: List[TextSpan] = [TextSpan.new(0, 3)]
    var bold: List[TextSpan] = [TextSpan.new(0, 3).bold()]
    var style = TextStyle(12.0, 400.0)
    var base = text_hash("abc", Span(plain), style, 1.0)
    assert_not_equal(base, text_hash("abc", Span(bold), style, 1.0))
    assert_not_equal(base, text_hash("abc", Span(plain), style, 1.0, Optional(Float32(20.0))))


def test_shape_key_wrap_and_pill_layout_effects() raises:
    var spans: List[TextSpan] = []
    var empty_pills: List[PillChip[Int]] = []
    var pill: List[PillChip[Int]] = [PillChip[Int](0, 3)]
    var style = TextStyle(12.0, 400.0)
    var base = shape_key("abc", Span(spans), style, 1.0, False, Span(empty_pills))
    assert_not_equal(base, shape_key("abc", Span(spans), style, 1.0, True, Span(empty_pills)))
    assert_not_equal(base, shape_key("abc", Span(spans), style, 1.0, False, Span(pill)))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
