from std.sys import argv

from rune_font.aat_state_advance import aat_advance_state


def main() raises:
    with open(argv()[1], "r") as fixture:
        for line in fixture.read().split("\n"):
            if line.byte_length() == 0:
                continue
            var p = String(line).split(",")
            var result = aat_advance_state(
                UInt16(Int(String(p[0]))), UInt32(Int(String(p[1]))),
                UInt8(Int(String(p[2]))), UInt16(Int(String(p[3]))),
                Int(String(p[4])) != 0, Int(String(p[5])) != 0,
            )
            print(String(Int(result.advanced)) + " " + String(result.state) + " " + String(result.index) + " " + String(result.eot_steps))
