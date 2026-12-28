from rune_font.use_pre_merge import UsePreMergeGlyph, merge_use_pre_segment_clusters


@fieldwise_init
struct Slot(UsePreMergeGlyph):
    var id: Int
    var cat: UInt8
    var lig_comp: UInt8
    var cluster: UInt32

    def use_cluster(self) -> UInt32:
        return self.cluster

    def set_use_cluster(mut self, value: UInt32):
        self.cluster = value

    def is_use_pre(self) -> Bool:
        return (self.cat == 22 or self.cat == 23) and self.lig_comp == 0


def emit(length: Int, pattern: Int):
    var slots = List[Slot](capacity=length)
    var state = UInt32(0x1234567 + pattern * 991 + length * 17)
    for i in range(length):
        state = state * 1664525 + 1013904223
        var cat = UInt8((state >> 24) % 6)
        if cat == 0:
            cat = 22
        elif cat == 1:
            cat = 23
        var lig_comp = UInt8(0 if ((state >> 8) & 3) != 0 else 1)
        var cluster = UInt32((state >> 11) % UInt32(length + 5))
        if pattern == 1:
            cluster = UInt32(length - i // 2)
        elif pattern == 2:
            cluster = UInt32(i // 3)
        slots.append(Slot(i, cat, lig_comp, cluster))
    var last_pre = -1
    for i in range(1, length):
        if slots[i].is_use_pre():
            last_pre = i
    if last_pre < 1:
        last_pre = length - 1
        slots[last_pre].cat = 22
        slots[last_pre].lig_comp = 0
    merge_use_pre_segment_clusters[Slot](Span(slots), 0, last_pre)
    for slot in slots:
        print(String(slot.cluster) + " ", end="")
    print(".")


def main():
    for length in range(2, 80):
        for pattern in range(3):
            emit(length, pattern)
