from rune_text_types.tt_edit_hint_registry import EditHintRegistry


def main():
    var registry = EditHintRegistry()
    registry.note_preedit(100, 5, 7, 11, 0xAA, (UInt64(0xBB), UInt32(1), UInt32(2), UInt32(3)))
    registry.certify_shape(100, 5, 0xBB, 0xCC)
    print("pre", registry.hint_content_hash(100, 5).value(), registry.lookup(100, 5).value().certified_shape_key.value())
    registry.note_previous_edit(100, 5, 7, 11, None)
    print("invalidated", UInt8(Bool(registry.lookup(100, 5).value().certified_shape_key)))
    registry.note_edit(100, 7, 2, 2, 0xB0)
    registry.note_edit(200, 1, 2, 3, 0xC0)
    registry.evict_model(2)
    print("evicted", UInt8(Bool(registry.lookup(100, 7))), UInt8(Bool(registry.lookup(200, 1))))
    for i in range(8):
        registry.note_edit(UInt(i + 1), 1, UInt64(i), UInt64(i), UInt64(i))
    registry.note_edit(99, 1, 99, 99, 99)
    print("ring", UInt8(Bool(registry.lookup(1, 1))), UInt8(Bool(registry.lookup(2, 1))), UInt8(Bool(registry.lookup(99, 1))))
