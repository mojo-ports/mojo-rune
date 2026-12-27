# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/morx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""AAT insertion action-array bounds and glyph-id insertion primitive."""

def aat_insert_glyph_ids(
    mut glyphs: List[UInt16], at: Int, actions: Span[UInt8, _],
    action_index: Int, count: Int, max_len: Int,
) -> UInt8:
    """Return 0 for an invalid action range, 1 when inserted, 2 on expansion limit."""
    if action_index < 0 or count < 0 or action_index > (len(actions) // 2):
        return 0
    var byte_offset = action_index * 2
    var byte_length = count * 2
    if byte_length > len(actions) - byte_offset:
        return 0
    if at < 0 or at > len(glyphs):
        return 0
    if len(glyphs) + count > max_len:
        return 2
    var values = List[UInt16]()
    for index in range(count):
        var offset = byte_offset + index * 2
        values.append((UInt16(actions[offset]) << 8) | UInt16(actions[offset + 1]))
    var original_len = len(glyphs)
    for _ in range(count):
        glyphs.append(0)
    var tail_len = original_len - at
    var index = tail_len
    while index > 0:
        index -= 1
        glyphs[at + count + index] = glyphs[at + index]
    for index in range(count):
        glyphs[at + index] = values[index]
    return 1
