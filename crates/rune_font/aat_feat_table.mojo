# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/feat.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded reader helpers for version 1.0 Apple AAT `feat` tables."""

def _feat_u16(data: Span[UInt8, _], offset: Int) -> UInt16:
    return (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])


def _feat_u32(data: Span[UInt8, _], offset: Int) -> UInt32:
    return (UInt32(data[offset]) << 24) | (UInt32(data[offset + 1]) << 16) | (UInt32(data[offset + 2]) << 8) | UInt32(data[offset + 3])


def feat_table_status(data: Span[UInt8, _]) -> UInt8:
    """0 for valid v1.0, 1 for malformed, 2 for an unsupported version."""
    if len(data) < 12:
        return 1
    if _feat_u32(data, 0) != 0x00010000:
        return 2
    var count = Int(_feat_u16(data, 4))
    if 12 + count * 12 > len(data):
        return 1
    return 0


def _feat_record(data: Span[UInt8, _], feature_type: UInt16) -> Optional[Tuple[UInt16, UInt32, UInt16]]:
    var lo = 0
    var hi = Int(_feat_u16(data, 4))
    while lo < hi:
        var mid = lo + (hi - lo) // 2
        var base = 12 + mid * 12
        var candidate = _feat_u16(data, base)
        if candidate < feature_type:
            lo = mid + 1
        elif candidate > feature_type:
            hi = mid
        else:
            return Tuple(_feat_u16(data, base + 2), _feat_u32(data, base + 4), _feat_u16(data, base + 8))
    return Optional[Tuple[UInt16, UInt32, UInt16]]()


def feat_is_exclusive(data: Span[UInt8, _], feature_type: UInt16) -> Bool:
    var record = _feat_record(data, feature_type)
    return record and (record.value()[2] & 0x8000) != 0


def feat_default_setting(data: Span[UInt8, _], feature_type: UInt16) -> Optional[UInt16]:
    var record = _feat_record(data, feature_type)
    if not record:
        return Optional[UInt16]()
    var fields = record.value()
    var count = Int(fields[0])
    if count == 0:
        return Optional[UInt16]()
    var flags = fields[2]
    var index = 0
    if flags & 0x4000 != 0:
        index = Int(flags & 0x00FF)
    if index >= count:
        return Optional[UInt16]()
    var offset = Int(fields[1]) + index * 4
    if offset + 2 > len(data):
        return Optional[UInt16]()
    return _feat_u16(data, offset)
