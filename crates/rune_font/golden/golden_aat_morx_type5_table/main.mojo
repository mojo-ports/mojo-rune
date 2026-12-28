from std.sys import argv
from rune_font.aat_morx_type5_table import aat_morx_apply_type5_table
from rune_font.otl import GlyphInfo

def hexv(ch: UInt8) -> UInt8:
    if ch >= UInt8(ord('0')) and ch <= UInt8(ord('9')): return ch - UInt8(ord('0'))
    if ch >= UInt8(ord('a')) and ch <= UInt8(ord('f')): return ch - UInt8(ord('a')) + 10
    return ch - UInt8(ord('A')) + 10

def main() raises:
    with open(argv()[1], "r") as input_file:
        for line in input_file.read().split("\n"):
            if line.byte_length() == 0: continue
            var p = String(line).split("|"); var hex = String(p[0]); var data = List[UInt8]()
            for i in range(0, hex.byte_length(), 2): data.append((hexv(hex.as_bytes()[i]) << 4) | hexv(hex.as_bytes()[i + 1]))
            var budget = UInt32(Int(String(p[1]))); var glyphs = List[GlyphInfo]()
            if String(p[3]) != "-":
                var cluster = UInt32(0)
                for item in String(p[3]).split(","):
                    glyphs.append(GlyphInfo(UInt16(Int(String(item))), cluster)); cluster += 1
            var result = aat_morx_apply_type5_table(Span(data), False, glyphs, UInt32(Int(String(p[2]))), budget)
            var ids = String(); var clusters = String(); var substituted = String()
            for i in range(len(glyphs)):
                if i > 0: ids += ","; clusters += ","; substituted += ","
                ids += String(glyphs[i].gid); clusters += String(glyphs[i].cluster)
                substituted += String(Int(glyphs[i].substituted))
            print(String(Int(result.supported)) + "|" + String(Int(result.expansion_limit_exceeded)) + "|" + String(result.budget_left) + "|" + ids + "|" + clusters + "|" + substituted)
