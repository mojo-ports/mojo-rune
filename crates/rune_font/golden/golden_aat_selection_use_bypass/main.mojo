from rune_font.be import Tag
from rune_font.gpos import Direction
from rune_font.sfnt import FontRef
from rune_font.shaper import ShapePlan
from rune_font.tests.test_aat_selection_use_bypass import (
    empty_kerx, make_bengali_font, unsupported_morx, with_table,
)


def report(name: String, bytes: List[UInt8]) raises:
    var owned = bytes.copy()
    var font = FontRef(owned^)
    var plan = ShapePlan(font, Tag.new("bng3"), Direction.Ltr)
    print(name + " " + String(Int(plan.use_morx_selected)) + " "
        + String(Int(plan.use_kerx)) + " " + String(len(plan.gsub_lookups)))


def main() raises:
    report("none", make_bengali_font())
    report("morx", with_table(make_bengali_font(), Tag.new("morx"), unsupported_morx()))
    report("kerx", with_table(make_bengali_font(), Tag.new("kerx"), empty_kerx()))
