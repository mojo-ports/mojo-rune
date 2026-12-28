from rune_font.tests.test_use_reorder_layout import make_bengali_font, make_staged_bengali_font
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
    var staged_bytes = make_staged_bengali_font()
    var staged_font = FontRef(staged_bytes^)
    var staged_plan = ShapePlan(staged_font, Tag.new("bng3"), Direction.Ltr)
    print("schedule ", end="")
    for lookup in staged_plan.gsub_lookups:
        print(String(lookup.index) + ":" + String(lookup.stage) + ":" + String(lookup.mask) + " ", end="")
    print("|")
    var staged_texts: List[String] = ["অ", "অঅঅ"]
    for idx in range(len(staged_texts)):
        var shaped = staged_plan.shape(staged_font, staged_texts[idx])
        print("stage" + String(idx) + " ", end="")
        for glyph in shaped:
            print(String(glyph.gid) + ":" + String(glyph.cluster) + " ", end="")
        print("|")
