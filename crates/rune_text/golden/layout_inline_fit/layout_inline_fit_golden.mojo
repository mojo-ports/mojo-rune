from std.collections import List
from rune_core.tok import TextStyle
from rune_text.engine.breaker.mod import BrokenParagraph
from rune_text.layout.inline_fit import (
    FitRooms,
    is_pad_str,
    mono_fits,
    predict_mono_fits,
)
from rune_text.layout.shape_styles.mod import ShapedPill
from rune_text_types.tt_span import Span, SpanStyle


def main():
    var cases = [
        String(""),
        String(" "),
        String("\v"),
        String("\u200b"),
        String("\u202f"),
        String("\u2066"),
        String("\u00a0"),
        String("é"),
        String("x"),
    ]
    var pad = String("pad")
    for s in cases:
        pad += " " + String(Int(is_pad_str(s)))
    print(pad)

    var text = String(" \u202f")
    var spans = List[Span]()
    spans.append(Span(0, 1).with_size(13.5))
    spans.append(Span(1, 4).with_size(9.6))
    var flat_styles = List[SpanStyle]()
    var pills = List[ShapedPill]()
    var tight = TextStyle(14.0, 400.0).lh(15.0)
    var strut: Tuple[Float32, Float32] = (
        Float32(10.0 / 14.0),
        Float32(3.0 / 14.0),
    )
    var pre = predict_mono_fits(
        text, spans, flat_styles, pills, tight, 1.0, strut, True
    )
    var fit = String("fit ") + String(len(pre[0]))
    for item in pre[0]:
        fit += (
            " "
            + String(item[0])
            + ":"
            + String(item[1])
            + ":"
            + String(item[2])
        )
    fit += " " + String(Int(pre[2]))
    print(fit)
    print(
        "rooms "
        + String(pre[1].kind)
        + " "
        + String(pre[1].inline_len)
        + " 0:1:"
        + String(pre[1].items[0][2])
        + " 1:4:"
        + String(pre[1].items[1][2])
    )

    var many_text = String("")
    var many_spans = List[Span]()
    for i in range(10):
        var start = many_text.byte_length()
        many_text += " "
        var size = Float32(13.5) if i % 2 == 0 else Float32(9.6)
        many_spans.append(Span(start, start + 1).with_size(size))
        many_text += "x"
    many_spans.append(Span(1, 2).with_mono())
    var many = predict_mono_fits(
        many_text, many_spans, flat_styles, pills, tight, 1.0, strut, True
    )
    print(
        "map "
        + String(many[1].kind)
        + " "
        + String(len(many[1].map_items))
        + " "
        + String(len(many[0]))
        + " "
        + String(Int(many[2]))
        + " "
        + String(Int(many[1].contains(0)))
        + " "
        + String(Int(many[1].contains(1)))
        + " "
        + String(Int(many[1].overlaps(0, 1)))
        + " "
        + String(Int(many[1].overlaps(1, 2)))
    )
    var post_rooms = FitRooms.empty()
    var empty_layout = BrokenParagraph.empty()
    var post = mono_fits(empty_layout, post_rooms, tight, 1.0, strut)
    print("post " + String(len(post)))
