from std.sys import argv

from rune_font.be import Tag
from rune_font.shape_ranged import Feature
from rune_font.aat_morx_cluster_plan import aat_morx_plan_clusters


def hex_value(ch: UInt8) -> UInt8:
    if ch >= UInt8(ord('0')) and ch <= UInt8(ord('9')):
        return ch - UInt8(ord('0'))
    if ch >= UInt8(ord('a')) and ch <= UInt8(ord('f')):
        return ch - UInt8(ord('a')) + 10
    return ch - UInt8(ord('A')) + 10


def tag4(value: String) -> Tag:
    var bytes = value.as_bytes()
    return Tag.from_u32(
        (UInt32(bytes[0]) << 24) | (UInt32(bytes[1]) << 16)
        | (UInt32(bytes[2]) << 8) | UInt32(bytes[3])
    )


def parse_hex(value: String) -> List[UInt8]:
    var result = List[UInt8]()
    if value == "-":
        return result^
    for i in range(0, value.byte_length(), 2):
        result.append((hex_value(value.as_bytes()[i]) << 4) | hex_value(value.as_bytes()[i + 1]))
    return result^


def main() raises:
    with open(argv()[1], "r") as fixture:
        for line in fixture.read().split("\n"):
            if line.byte_length() == 0:
                continue
            var parts = String(line).split("|")
            var feat = parse_hex(String(parts[0]))
            var features = List[Feature]()
            if String(parts[1]) != "-":
                for row in String(parts[1]).split(";"):
                    var setting_and_range = String(row).split("@")
                    var setting = String(setting_and_range[0]).split("=")
                    var range = String(setting_and_range[1]).split(":")
                    var end = 0x7FFFFFFFFFFFFFFF if String(range[1]) == "max" else Int(String(range[1]))
                    features.append(Feature.with_range(
                        tag4(String(setting[0])), UInt32(Int(String(setting[1]))),
                        Int(String(range[0])), end,
                    ))
            var chain = parse_hex(String(parts[2]))
            var clusters = List[UInt32]()
            if String(parts[3]) != "-":
                for cluster in String(parts[3]).split(","):
                    clusters.append(UInt32(Int(String(cluster))))
            var result = aat_morx_plan_clusters(
                Span(chain), Span(features), Span(feat), Span(clusters), String(parts[4]) == "1",
            )
            if not result:
                print("ERR")
                continue
            var output = String()
            for group_index in range(len(result.value().groups)):
                if group_index != 0:
                    output += "|"
                ref group = result.value().groups[group_index]
                output += (
                    String(group.glyph_start) + "-" + String(group.glyph_end) + ":"
                    + String(group.first_cluster) + "-" + String(group.last_cluster) + ":"
                    + String(group.active_flags) + ":["
                )
                for sub_index in range(len(group.subtables)):
                    if sub_index != 0:
                        output += ";"
                    ref sub = group.subtables[sub_index]
                    output += (
                        String(sub.subtable_type) + "," + String(sub.coverage) + ","
                        + String(sub.flags) + "," + String(Int(sub.eligible)) + ","
                        + String(Int(sub.reverse_glyphs))
                    )
                output += "]"
            print(output)
