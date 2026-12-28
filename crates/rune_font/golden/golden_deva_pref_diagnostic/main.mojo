from rune_font.tests.test_deva_pref_fixture import make_deva_pref_font
from rune_font.be import Tag
from rune_font.gpos import Direction
from rune_font.sfnt import FontRef
from rune_font.shaper import ShapePlan


def main() raises:
    var bytes = make_deva_pref_font()
    var font = FontRef(bytes^)
    var plan = ShapePlan(font, Tag.new("deva"), Direction.Ltr)
    print("schedule ", end="")
    for lookup in plan.gsub_lookups:
        print(String(lookup.index) + ":" + String(lookup.stage) + ":" + String(lookup.mask) + " ", end="")
    print("|")
    var shaped = plan.shape(font, "कि")
    print("shape ", end="")
    for glyph in shaped:
        print(String(glyph.gid) + ":" + String(glyph.cluster) + " ", end="")
    print("|")
