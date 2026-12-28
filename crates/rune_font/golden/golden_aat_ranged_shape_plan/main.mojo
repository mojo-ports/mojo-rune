from rune_font.be import Tag
from rune_font.gpos import Direction
from rune_font.sfnt import FontRef
from rune_font.shaper import ShapePlan
from rune_font.shape_cluster import BufferClusterLevel
from rune_font.tests.test_aat_ranged_shape_plan import make_font, ranged_features


def main() raises:
    var bytes = make_font()
    var font = FontRef(bytes^)
    var features = ranged_features()
    var plan = ShapePlan(font, Tag.new("latn"), Direction.Ltr, raw_features=features)
    var chars: List[UInt32] = [UInt32(0x61), UInt32(0x62)]
    var clusters: List[UInt32] = [UInt32(0), UInt32(1)]
    var shaped = plan.shape_chars(
        font, chars, clusters, BufferClusterLevel.MonotoneCharacters,
        List[UInt32](), List[UInt32](), features, 1.0,
    )
    for glyph in shaped:
        print(String(glyph.gid) + ":" + String(glyph.cluster) + " ", end="")
    print("")
