from rune_font.be import Tag
from rune_font.shape_ranged import Feature
from rune_font.aat_morx_cluster_plan import aat_morx_plan_clusters


def pu16(mut out: List[UInt8], value: Int):
    out.append(UInt8((value >> 8) & 0xFF))
    out.append(UInt8(value & 0xFF))


def pu32(mut out: List[UInt8], value: Int):
    pu16(out, value >> 16)
    pu16(out, value)


def main() raises:
    var chain = List[UInt8]()
    pu32(chain, 1); pu32(chain, 64); pu32(chain, 2); pu32(chain, 2)
    pu16(chain, 6); pu16(chain, 0); pu32(chain, 2); pu32(chain, 0xFFFFFFFD)
    pu16(chain, 6); pu16(chain, 1); pu32(chain, 4); pu32(chain, 0xFFFFFFFB)
    pu32(chain, 12); pu32(chain, 0x20000002); pu32(chain, 2)
    pu32(chain, 12); pu32(chain, 0x20000004); pu32(chain, 4)
    var feat = List[UInt8]()
    pu32(feat, 0x00010000); pu16(feat, 1); pu16(feat, 0); pu32(feat, 0)
    pu16(feat, 6); pu16(feat, 0); pu32(feat, 24); pu16(feat, 0x8000); pu16(feat, 0)
    var features = List[Feature]()
    features.append(Feature.with_range(Tag.new("tnum"), 1, 10, 12))
    features.append(Feature.with_range(Tag.new("pnum"), 1, 12, 13))
    var clusters = List[UInt32]()
    clusters.append(UInt32(9)); clusters.append(UInt32(10)); clusters.append(UInt32(11))
    clusters.append(UInt32(12)); clusters.append(UInt32(12))
    var plan = aat_morx_plan_clusters(Span(chain), Span(features), Span(feat), Span(clusters), False)
    if not plan:
        print("ERR")
        return
    for group_index in range(len(plan.value().groups)):
        if group_index != 0: print("|", end="")
        ref group = plan.value().groups[group_index]
        print(String(group.glyph_start) + "-" + String(group.glyph_end) + ":"
            + String(group.first_cluster) + "-" + String(group.last_cluster) + ":"
            + String(group.active_flags) + ":[", end="")
        for sub_index in range(len(group.subtables)):
            if sub_index != 0: print(";", end="")
            ref sub = group.subtables[sub_index]
            print(String(sub.subtable_type) + "," + String(sub.coverage) + ","
                + String(sub.flags) + "," + String(Int(sub.eligible)) + ","
                + String(Int(sub.reverse_glyphs)), end="")
        print("]", end="")
    print("")
