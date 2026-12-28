# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/audit/value.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`GPOS` `ValueFormat`, `ValueRecord`, and `Device`/`VariationIndex` table audit views.

Deviations (correctness-preserving):
- `ValueFormat` constants are module-level `comptime VF_*` UInt16 values (`ValueFormat` holds `raw`).
- Rust `Result` is `raise` with the upstream `Display` text.
- `DeviceOrVariationIndex::Device.delta_values` is a `Bytes` window (zero-copy, see slice.mojo).
"""
from rune_font.be import GPOS, ERR_OVERFLOW, ERR_UNSUPPORTED, invalid_table
from rune_font.audit.slice import Bytes
from rune_font.audit.arrays import req_subtable

comptime VARIATION_INDEX_FORMAT: UInt16 = 0x8000

comptime VF_EMPTY: UInt16 = 0x0000
comptime VF_X_PLACEMENT: UInt16 = 0x0001
comptime VF_Y_PLACEMENT: UInt16 = 0x0002
comptime VF_X_ADVANCE: UInt16 = 0x0004
comptime VF_Y_ADVANCE: UInt16 = 0x0008
comptime VF_X_PLACEMENT_DEVICE: UInt16 = 0x0010
comptime VF_Y_PLACEMENT_DEVICE: UInt16 = 0x0020
comptime VF_X_ADVANCE_DEVICE: UInt16 = 0x0040
comptime VF_Y_ADVANCE_DEVICE: UInt16 = 0x0080
comptime VF_ANY_DEVICE_OR_VARIDX: UInt16 = 0x00F0


struct ValueFormat(Copyable, ImplicitlyCopyable, Equatable):
    """Bitmask describing which fields are present in a `GPOS` `ValueRecord`."""

    var raw: UInt16

    def __init__(out self, raw: UInt16):
        self.raw = raw

    def bits(self) -> UInt16:
        return self.raw

    def is_empty(self) -> Bool:
        return self.raw == 0

    def contains(self, other: ValueFormat) -> Bool:
        return (self.raw & other.raw) == other.raw

    def intersects(self, other: ValueFormat) -> Bool:
        return (self.raw & other.raw) != 0

    def __eq__(self, o: ValueFormat) -> Bool:
        return self.raw == o.raw

    @staticmethod
    def from_raw(raw: UInt16) raises -> ValueFormat:
        """Validates that `raw` sets no reserved upper bits (`0xFF00`)."""
        if (raw & 0xFF00) != 0:
            raise Error(ERR_UNSUPPORTED)
        return ValueFormat(raw)

    def byte_len(self) raises -> Int:
        """Encoded byte length of a `ValueRecord`, rejecting reserved bits (`0xFF00`)."""
        if (self.raw & 0xFF00) != 0:
            raise Error(ERR_UNSUPPORTED)
        var n = 0
        for i in range(16):
            if ((self.raw >> UInt16(i)) & 1) != 0:
                n += 1
        return n * 2


struct ValueRecord(Copyable, ImplicitlyCopyable, Equatable):
    """Decoded static `GPOS` `ValueRecord` plus raw `Offset16` device/variation-index offsets.

    Device/variation-index offsets are relative to the enclosing `SinglePos` or `PairPos` Format 2
    subtable, or to the enclosing `PairSet` for `PairPos` Format 1.
    """

    var x_placement: Int16
    var y_placement: Int16
    var x_advance: Int16
    var y_advance: Int16
    var x_placement_device: UInt16
    var y_placement_device: UInt16
    var x_advance_device: UInt16
    var y_advance_device: UInt16

    def __init__(out self):
        self.x_placement = 0
        self.y_placement = 0
        self.x_advance = 0
        self.y_advance = 0
        self.x_placement_device = 0
        self.y_placement_device = 0
        self.x_advance_device = 0
        self.y_advance_device = 0

    def __eq__(self, o: ValueRecord) -> Bool:
        return (
            self.x_placement == o.x_placement
            and self.y_placement == o.y_placement
            and self.x_advance == o.x_advance
            and self.y_advance == o.y_advance
            and self.x_placement_device == o.x_placement_device
            and self.y_placement_device == o.y_placement_device
            and self.x_advance_device == o.x_advance_device
            and self.y_advance_device == o.y_advance_device
        )

    @staticmethod
    def parse(data: Bytes, offset: Int, format: ValueFormat) raises -> ValueRecord:
        """Parses a `ValueRecord` at `offset` in `data` with the given `format`."""
        var err = invalid_table(GPOS)
        var size = format.byte_len()
        var bits = format.raw
        var rec = ValueRecord()
        if bits == 0:
            return rec
        if offset < 0 or offset + size > data.len():
            raise err^
        var off = offset
        if (bits & 0x0001) != 0:
            var v = data.i16(off)
            if not v:
                raise err^
            rec.x_placement = v.value()
            off += 2
        if (bits & 0x0002) != 0:
            var v = data.i16(off)
            if not v:
                raise err^
            rec.y_placement = v.value()
            off += 2
        if (bits & 0x0004) != 0:
            var v = data.i16(off)
            if not v:
                raise err^
            rec.x_advance = v.value()
            off += 2
        if (bits & 0x0008) != 0:
            var v = data.i16(off)
            if not v:
                raise err^
            rec.y_advance = v.value()
            off += 2
        if (bits & 0x0010) != 0:
            var v = data.u16(off)
            if not v:
                raise err^
            rec.x_placement_device = v.value()
            off += 2
        if (bits & 0x0020) != 0:
            var v = data.u16(off)
            if not v:
                raise err^
            rec.y_placement_device = v.value()
            off += 2
        if (bits & 0x0040) != 0:
            var v = data.u16(off)
            if not v:
                raise err^
            rec.x_advance_device = v.value()
            off += 2
        if (bits & 0x0080) != 0:
            var v = data.u16(off)
            if not v:
                raise err^
            rec.y_advance_device = v.value()
        return rec

    def has_device_tables(self) -> Bool:
        return (
            self.x_placement_device != 0
            or self.y_placement_device != 0
            or self.x_advance_device != 0
            or self.y_advance_device != 0
        )

    def is_zero_static(self) -> Bool:
        return self.x_placement == 0 and self.y_placement == 0 and self.x_advance == 0 and self.y_advance == 0


struct DeviceTable(Copyable):
    """`Device` table (formats 1-3): size range, delta format and packed delta words."""

    var start_size: UInt16
    var end_size: UInt16
    var delta_format: UInt16
    var delta_values: Bytes

    def __init__(out self, start_size: UInt16, end_size: UInt16, delta_format: UInt16, var delta_values: Bytes):
        self.start_size = start_size
        self.end_size = end_size
        self.delta_format = delta_format
        self.delta_values = delta_values^


struct VariationIndex(Copyable, ImplicitlyCopyable):
    """`VariationIndex` table (format `0x8000`): outer and inner delta-set indices."""

    var outer: UInt16
    var inner: UInt16

    def __init__(out self, outer: UInt16, inner: UInt16):
        self.outer = outer
        self.inner = inner


union DeviceOrVariationIndex(Copyable):
    """Validated `Device` (formats 1-3) or `VariationIndex` (`0x8000`) table."""

    case Device(DeviceTable)
    case VariationIndex(VariationIndex)


def parse_device_table(parent: Bytes, offset: UInt16) raises -> Optional[DeviceOrVariationIndex]:
    """Optional `Device` or `VariationIndex` at `offset` inside `parent` (`0` = `None`)."""
    if offset == 0:
        return None
    var err = invalid_table(GPOS)
    var dev = req_subtable(parent, Int(offset), GPOS)
    var a = dev.u16(0)
    var b = dev.u16(2)
    var fmt = dev.u16(4)
    if not a or not b or not fmt:
        raise err^
    var format_ = fmt.value()
    if format_ == VARIATION_INDEX_FORMAT:
        return Optional[DeviceOrVariationIndex](
            DeviceOrVariationIndex.VariationIndex(VariationIndex(a.value(), b.value()))
        )
    var per_word = 8 if format_ == 1 else (4 if format_ == 2 else 2)
    if format_ != 1 and format_ != 2 and format_ != 3:
        raise Error(ERR_UNSUPPORTED)
    if a.value() > b.value():
        raise err^
    var sizes = Int(b.value() - a.value()) + 1
    var words = (sizes + per_word - 1) // per_word
    var len_bytes = words * 2
    if len_bytes > 0xFFFFFFFF:
        raise Error(ERR_OVERFLOW)
    var delta = dev.slice(6, len_bytes)
    if not delta:
        raise err^
    return Optional[DeviceOrVariationIndex](
        DeviceOrVariationIndex.Device(DeviceTable(a.value(), b.value(), format_, delta.take()))
    )
