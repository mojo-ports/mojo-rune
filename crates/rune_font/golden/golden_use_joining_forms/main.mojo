from rune_font.tests.test_use_joining_forms import make_joining_font
from rune_font.be import Tag
from rune_font.gpos import Direction
from rune_font.sfnt import FontRef
from rune_font.shaper import ShapePlan


def main() raises:
    var bytes = make_joining_font()
    var font = FontRef(bytes^)
    var plan = ShapePlan(font, Tag.new("adlm"), Direction.Rtl)
    print("schedule ", end="")
    for lookup in plan.gsub_lookups:
        print(
            String(lookup.index) + ":" + String(lookup.stage) + ":" + String(lookup.mask)
            + ":" + String(Int(lookup.only_rtlm)) + " ", end="",
        )
    print("|")
    var texts: List[String] = ["ب", "بب", "ببب"]
    for index in range(len(texts)):
        var shaped = plan.shape(font, texts[index])
        print("case" + String(index) + " ", end="")
        for glyph in shaped:
            print(String(glyph.gid) + ":" + String(glyph.cluster) + " ", end="")
        print("|")
