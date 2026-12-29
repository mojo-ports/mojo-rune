from rune_font.use_syllable_masks import (
    UseSyllableMaskGlyph, clear_use_substitutions, record_use_pref,
    record_use_rphf, setup_use_rphf, setup_use_topographical_masks,
)


@fieldwise_init
struct Slot(UseSyllableMaskGlyph, Copyable, Deinitable):
    var tag: UInt8
    var category: UInt8
    var mask: UInt32
    var substituted: Bool

    def use_syllable(self) -> UInt8:
        return self.tag

    def use_category(self) -> UInt8:
        return self.category

    def set_use_category(mut self, category: UInt8):
        self.category = category

    def use_mask(self) -> UInt32:
        return self.mask

    def set_use_mask(mut self, mask: UInt32):
        self.mask = mask

    def was_substituted(self) -> Bool:
        return self.substituted

    def clear_substituted(mut self):
        self.substituted = False


def _slot_text(slots: List[Slot]) -> String:
    var line = String()
    for slot in slots:
        line += (
            String(slot.tag) + ":" + String(slot.category) + ":" + String(slot.mask)
            + ":" + String(Int(slot.substituted)) + " "
        )
    return line + "|"


def _test(kinds: Span[UInt8, _], mode: Int, active: UInt32, has_rphf: Bool):
    var slots = List[Slot]()
    for index in range(len(kinds)):
        var count = 1 + (index + mode) % 5
        var serial = UInt8(index // 2 + 1 if mode == 3 else index + 1)
        for offset in range(count):
            var category = UInt8(18 if (index + offset + mode) % 4 == 0 else 1)
            var mask = UInt32(0x80000053) | (UInt32(1) << UInt32(index + 16))
            slots.append(Slot((serial << 4) | kinds[index], category, mask, (index * 2 + offset + mode) % 4 == 1))
    setup_use_rphf[Slot](Span(slots), has_rphf)
    setup_use_topographical_masks[Slot](Span(slots), active)
    var line = _slot_text(slots)
    record_use_rphf[Slot](Span(slots), has_rphf)
    line += _slot_text(slots)
    record_use_pref[Slot](Span(slots))
    line += _slot_text(slots)
    clear_use_substitutions[Slot](Span(slots))
    print(line + _slot_text(slots))


def main():
    var kinds: List[UInt8] = [1, 3, 7, 8, 9]
    var masks: List[UInt32] = [0, 0x53, 0x42, 0x10, 0x80000053]
    for a in kinds:
        for b in kinds:
            for c in kinds:
                for d in kinds:
                    var input = [a, b, c, d]
                    for mode in range(4):
                        for active in masks:
                            _test(Span(input), mode, active, False)
                            _test(Span(input), mode, active, True)
    var empty = List[UInt8]()
    _test(Span(empty), 0, 0x53, True)
