from std.sys import argv

from rune_font.aat_kerx_simple_format0 import aat_kerx_simple_format0


def _hex_value(ch: UInt8) -> UInt8:
    if ch >= UInt8(ord('0')) and ch <= UInt8(ord('9')):
        return ch - UInt8(ord('0'))
    if ch >= UInt8(ord('a')) and ch <= UInt8(ord('f')):
        return ch - UInt8(ord('a')) + 10
    return ch - UInt8(ord('A')) + 10


def main() raises:
    with open(argv()[1], "r") as fixture:
        for line in fixture.read().split("\n"):
            if line.byte_length() == 0:
                continue
            var p = String(line).split("|")
            var body_bytes = List[UInt8]()
            var hex = String(p[0])
            for index in range(0, hex.byte_length(), 2):
                body_bytes.append((_hex_value(hex.as_bytes()[index]) << 4) | _hex_value(hex.as_bytes()[index + 1]))
            var enabled = List[UInt32]()
            for item in String(p[2]).split(","):
                if item.byte_length() > 0:
                    enabled.append(UInt32(Int(String(item))))
            var ids = List[UInt16]()
            for item in String(p[3]).split(","):
                if item.byte_length() > 0:
                    ids.append(UInt16(Int(String(item))))
            var clusters = List[UInt32]()
            for item in String(p[4]).split(","):
                if item.byte_length() > 0:
                    clusters.append(UInt32(Int(String(item))))
            var adv = List[Float32]()
            for item in String(p[5]).split(","):
                if item.byte_length() > 0:
                    adv.append(Float32(Int(String(item))))
            var y = List[Float32]()
            for item in String(p[6]).split(","):
                if item.byte_length() > 0:
                    y.append(Float32(Int(String(item))))
            var result = aat_kerx_simple_format0(Span(body_bytes), Span(ids), Span(clusters), Span(enabled), Span(adv), Span(y), String(p[1]) == "1")
            var out = String()
            for index in range(len(result[0])):
                if index > 0:
                    out += ","
                out += String(Int(result[0][index])) + ":" + String(Int(result[1][index]))
            print(out)
