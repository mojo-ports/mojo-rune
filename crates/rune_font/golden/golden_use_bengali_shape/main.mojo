from rune_font.tests.test_use_reorder_layout import make_bengali_font
from rune_font.be import Tag
from rune_font.gpos import Direction
from rune_font.sfnt import FontRef
from rune_font.shaper import ShapePlan


def main() raises:
    var bytes = make_bengali_font()
    var font = FontRef(bytes^)
    var plan = ShapePlan(font, Tag.new("bng3"), Direction.Ltr)
    var texts: List[String] = ["অা", "অ", "া", "াঅ"]
    for idx in range(len(texts)):
        var shaped = plan.shape(font, texts[idx])
        print(String(idx) + " ", end="")
        for glyph in shaped:
            print(String(glyph.gid) + ":" + String(glyph.cluster) + " ", end="")
        print("|")
