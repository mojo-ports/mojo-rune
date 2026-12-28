from std.memory import bitcast
from std.testing import TestSuite, assert_equal

from rune_font.be import Tag
from rune_font.gpos import Direction
from rune_font.sfnt import FontRef
from rune_font.shaper import ShapePlan


def test_new_peninim_bet_sheva_dagesh_shape_plan_matches_rust() raises:
    var font = FontRef(
        open("/System/Library/Fonts/Supplemental/NewPeninimMT.ttc", "r").read_bytes()
    )
    var plan = ShapePlan(font, Tag.new("hebr"), Direction.Rtl)
    assert_equal(plan.use_morx_dispatch, False)
    var shaped = plan.shape(font, "בְּ")
    assert_equal(len(shaped), 3)
    assert_equal(Int(shaped[0].gid), 136)
    assert_equal(Int(shaped[0].cluster), 2)
    assert_equal(bitcast[DType.uint32](shaped[0].x_offset), UInt32(1103888384))
    assert_equal(Int(shaped[1].gid), 117)
    assert_equal(Int(shaped[1].cluster), 2)
    assert_equal(bitcast[DType.uint32](shaped[1].x_offset), UInt32(1120337920))
    assert_equal(Int(shaped[2].gid), 144)
    assert_equal(Int(shaped[2].cluster), 0)
    assert_equal(bitcast[DType.uint32](shaped[2].x_advance), UInt32(1146454016))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
