from std.sys import argv

from rune_font.aat_kerx_f4_glyf_anchors import aat_kerx_f4_glyf_anchors


def _hex_value(ch: UInt8) -> UInt8:
    if ch >= UInt8(ord('0')) and ch <= UInt8(ord('9')):
        return ch - UInt8(ord('0'))
    if ch >= UInt8(ord('a')) and ch <= UInt8(ord('f')):
        return ch - UInt8(ord('a')) + 10
    return ch - UInt8(ord('A')) + 10


def _hex_bytes(hex: String) -> List[UInt8]:
    var data = List[UInt8]()
    for i in range(0, hex.byte_length(), 2):
        data.append((_hex_value(hex.as_bytes()[i]) << 4) | _hex_value(hex.as_bytes()[i + 1]))
    return data^


def _points(raw: String) raises -> Tuple[List[Float32], List[Float32]]:
    var xs = List[Float32]()
    var ys = List[Float32]()
    for point in raw.split(";"):
        if point.byte_length() == 0:
            continue
        var xy = String(point).split(",")
        xs.append(Float32(Int(String(xy[0]))))
        ys.append(Float32(Int(String(xy[1]))))
    return (xs^, ys^)


def main() raises:
    with open(argv()[1], "r") as fixture:
        for line in fixture.read().split("\n"):
            if line.byte_length() == 0:
                continue
            var p = String(line).split("|")
            var actions = _hex_bytes(String(p[0]))
            var mark = _points(String(p[4]))
            var curr = _points(String(p[5]))
            var result = aat_kerx_f4_glyf_anchors(Span(actions), UInt32(Int(String(p[1]))), Span(mark[0]), Span(mark[1]), Span(curr[0]), Span(curr[1]))
            if result:
                var value = result.value()
                print(String(Int(value[0])) + ":" + String(Int(value[1])) + ":" + String(Int(value[2])) + ":" + String(Int(value[3])))
            else:
                print("-")
