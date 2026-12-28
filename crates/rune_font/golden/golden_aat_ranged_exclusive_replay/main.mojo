from rune_font.be import Tag
from rune_font.shape_ranged import Feature
from rune_font.aat_morx_cluster_plan import aat_morx_plan_clusters


def pu16(mut out: List[UInt8], value: Int):
    out.append(UInt8((value >> 8) & 0xFF))
    out.append(UInt8(value & 0xFF))


def pu32(mut out: List[UInt8], value: Int):
    pu16(out, value >> 16)
    pu16(out, value)


def emit_case(
    chain: Span[UInt8, _], feat: Span[UInt8, _], features: Span[Feature, _],
    clusters: Span[UInt32, _],
) raises:
    var plan = aat_morx_plan_clusters(chain, features, feat, clusters, False)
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
    var first_features = List[Feature]()
    first_features.append(Feature.with_range(Tag.new("tnum"), 1, 10, 12))
    first_features.append(Feature.with_range(Tag.new("pnum"), 1, 12, 13))
    var first_clusters = List[UInt32]()
    first_clusters.append(UInt32(9)); first_clusters.append(UInt32(10)); first_clusters.append(UInt32(11))
    first_clusters.append(UInt32(12)); first_clusters.append(UInt32(12))
    emit_case(Span(chain), Span(feat), Span(first_features), Span(first_clusters))
    var overlap_gap_features = List[Feature]()
    overlap_gap_features.append(Feature.with_range(Tag.new("tnum"), 1, 10, 13))
    overlap_gap_features.append(Feature.with_range(Tag.new("pnum"), 1, 12, 14))
    overlap_gap_features.append(Feature.with_range(Tag.new("tnum"), 1, 16, 17))
    var overlap_gap_clusters = List[UInt32]()
    for cluster in range(9, 18):
        overlap_gap_clusters.append(UInt32(cluster))
    emit_case(Span(chain), Span(feat), Span(overlap_gap_features), Span(overlap_gap_clusters))
