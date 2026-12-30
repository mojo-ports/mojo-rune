from std.collections import List, Optional
from std.math import inf, nan
from rune_core.tok import Family, TextStyle
from rune_text.engine.breaker.mod import BrokenParagraph
from rune_text.engine.shaped.mod import ShapedCluster, ShapedParagraph
from rune_text.engine.unicode import Whitespace
from rune_text.layout import indent, justify
from rune_text.layout.decorations import range as range_mod
from rune_text_types.engine_types import BaseDirection
from rune_text_types.tt_block import Block
from rune_text_types.tt_spec import LineLayout


def bits(v: Float32) -> String:
    return String(v.to_bits[DType.uint32]())


def main() raises:
    var indent_values: List[Float32] = [
        -2.0, -0.25, 0.0, 1.2, nan[DType.float32](), inf[DType.float32]()
    ]
    for i in range(len(indent_values)):
        print("indent " + bits(indent.indent_px(indent_values[i], 1.5)))

    var layouts = List[LineLayout]()
    layouts.append(LineLayout(3.0, -2.0, False))
    layouts.append(LineLayout(0.0, 0.0, True))
    var line_cases = List[Tuple[Int, Int, Float32, Bool, Optional[Float32]]]()
    line_cases.append((0, 0, Float32(4.0), False, Optional[Float32](100.0)))
    line_cases.append((0, 1, Float32(0.0), False, Optional[Float32](100.0)))
    line_cases.append((1, 0, Float32(0.0), True, Optional[Float32](100.0)))
    line_cases.append((3, 0, Float32(0.0), False, Optional[Float32]()))
    for i in range(len(line_cases)):
        var c = line_cases[i]
        var result = indent.resolve_line_box(
            layouts, c[0], c[1], 10.0, 5.0, c[2], c[3], 2.0, c[4], 80.0
        )
        print("line " + bits(result[0]) + " " + bits(result[1]) + " " + String(Int(result[2])))

    var shaped = ShapedParagraph.empty()
    shaped.text_len = 7
    shaped.clusters.append(ShapedCluster.new(0, 2, 1.0, 0, 1, True, Whitespace.None_, False, False, False, True))
    shaped.clusters.append(ShapedCluster.new(2, 1, 1.0, 1, 1, True, Whitespace.None_, False, False, False, True))
    shaped.clusters.append(ShapedCluster.new(3, 4, 1.0, 2, 1, True, Whitespace.None_, False, False, False, True))
    var layout = BrokenParagraph.empty()
    layout.shaped = shaped^
    for c in [(1, 4), (2, 3), (4, 4)]:
        var snapped = range_mod.snap_range_to_clusters(layout, c[0], c[1])
        print("snap " + String(snapped[0]) + " " + String(snapped[1]))

    var eligible_cases = List[Tuple[String, Int]]()
    eligible_cases.append(("hello", 0))
    eligible_cases.append(("a\tb", 1))
    eligible_cases.append(("שלום", 2))
    eligible_cases.append(("hello", 3))
    eligible_cases.append(("hello", 4))
    eligible_cases.append(("hello", 5))
    for ci in range(len(eligible_cases)):
        var c = eligible_cases[ci][0]
        var mode = eligible_cases[ci][1]
        var style = TextStyle(14.0, 400.0)
        var base = BaseDirection.Ltr
        if mode == 3:
            style.family = Family.Mono()
        elif mode == 4:
            base = BaseDirection.Rtl
        var test_blocks = List[Block]()
        if mode == 5:
            test_blocks.append(Block.Code())
        else:
            test_blocks.append(Block.Paragraph())
        print("eligible " + String(Int(justify.eligible(c, test_blocks, style, base))))
