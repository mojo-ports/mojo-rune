from std.memory import bitcast
from rune_core.color import Color
from rune_core.tok import TextStyle
from rune_text_types.tt_pill import PillChip
from rune_text_types.tt_span import Span as TextSpan
from rune_text_types.tt_text_shape_hash import shape_key, text_hash


def main():
    var plain: List[TextSpan] = [TextSpan.new(0, 3)]
    var paint: List[TextSpan] = [TextSpan.new(0, 3).with_color(Color(0.0, 1.0, 0.0, 1.0))]
    var bold: List[TextSpan] = [TextSpan.new(0, 3).bold()]
    var style = TextStyle(12.0, 400.0)
    print("plain", text_hash("abc", Span(plain), style, 1.0))
    print("paint", text_hash("abc", Span(paint), style, 1.0))
    print("bold", text_hash("abc", Span(bold), style, 1.0))
    print("width", text_hash("abc", Span(plain), style, 1.0, Optional(Float32(20.0))))
    var empty_pills: List[PillChip[Int]] = []
    var padded_pill = PillChip[Int](0, 3)
    padded_pill.pad_x = Optional(Float32(4.0))
    var pills: List[PillChip[Int]] = [padded_pill^]
    print("shape", shape_key("abc", Span(plain), style, 1.0, False, Span(empty_pills)))
    print("wrap", shape_key("abc", Span(plain), style, 1.0, True, Span(empty_pills)))
    print("pill", shape_key("abc", Span(plain), style, 1.0, False, Span(pills)))
