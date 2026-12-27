from rune_font.thai_pua import ThaiPuaCmap, apply_thai_pua_fallback


@fieldwise_init
struct TestCmap(ThaiPuaCmap):
    var mode: Int

    def map(self, cp: UInt32) -> UInt16:
        if 0xF700 <= cp <= 0xF71A and (self.mode == 1 or self.mode == 3):
            return UInt16(cp)
        if 0xF884 <= cp <= 0xF89E and (
            self.mode == 2 or self.mode == 3 or self.mode == 4
        ):
            return UInt16(cp)
        if self.mode == 5 and cp % 2 == 0:
            return UInt16(cp)
        return 0


def main():
    var marks: List[UInt32] = [
        0xE31, 0xE34, 0xE35, 0xE36, 0xE37, 0xE38, 0xE39, 0xE3A, 0xE47,
        0xE48, 0xE49, 0xE4A, 0xE4B, 0xE4C, 0xE4D, 0xE4E, 0xE1B, 0x61,
    ]
    var chars: List[UInt32] = [0, 0, 0, 0]
    var glyphs: List[UInt16] = [0, 0, 0, 0]
    for mode in range(6):
        var cmap = TestCmap(mode)
        for base in range(0xE00, 0xE61):
            chars[0] = UInt32(base) if base != 0xE60 else UInt32(0x61)
            for a in marks:
                chars[1] = a
                for b in marks:
                    chars[2] = b
                    for c in marks:
                        chars[3] = c
                        for index in range(4):
                            glyphs[index] = UInt16(chars[index])
                        apply_thai_pua_fallback(cmap, Span(chars), Span(glyphs))
                        print(glyphs[0], glyphs[1], glyphs[2], glyphs[3], ".")
