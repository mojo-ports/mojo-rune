from rune_font.tibetan_vowels import TibetanVowelCmap, tibetan_vowel_decomposition


@fieldwise_init
struct TestCmap(TibetanVowelCmap):
    var state: Int

    def map(self, cp: UInt32) -> UInt16:
        var components: List[UInt32] = [
            0x0F71, 0x0F72, 0x0F74, 0x0F80, 0x0F81, 0x0FB2, 0x0FB3,
        ]
        var mapping = self.state
        for component in components:
            if cp == component:
                return UInt16(cp + 1) if mapping % 3 == 2 else UInt16(0)
            mapping = mapping // 3
        return 0


def main():
    for state in range(2187):
        var cmap = TestCmap(state)
        for cp in range(0x0EFF, 0x1001):
            var decomposition = tibetan_vowel_decomposition(cmap, UInt32(cp))
            var line = String()
            if decomposition:
                ref parts = decomposition.value()
                for i in range(parts.length):
                    line += String(parts.chars[i]) + ":" + String(parts.glyphs[i]) + " "
            print(line + ".")
