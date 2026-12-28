from std.sys import argv

from rune_font.aat_kerx_f1_adjustment import aat_kerx_f1_adjustment


def main() raises:
    with open(argv()[1], "r") as fixture:
        for line in fixture.read().split("\n"):
            if line.byte_length() == 0:
                continue
            var p = String(line).split("|")
            var result = aat_kerx_f1_adjustment(
                Int32(Int(String(p[0]))), String(p[1]) == "1", UInt8(Int(String(p[2]))),
                Int32(Int(String(p[3]))), Float32(Int(String(p[4]))), Float32(Int(String(p[5]))),
                Float32(Int(String(p[6]))),
            )
            print(String(result.attach_type) + ":" + String(result.attach_chain) + ":" + String(Int(result.x_advance)) + ":" + String(Int(result.x_offset)) + ":" + String(Int(result.y_offset)))
