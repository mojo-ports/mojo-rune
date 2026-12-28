# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/avif/orientation.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Hardened, zero-dependency ISO-BMFF parser for AVIF primary-item orientation properties
(`irot` and `imir`, ISO/IEC 23008-12 6.5.10 and 6.5.12).

Deviations: Rust `Result<_, ()>` becomes `raises` (the error value is discarded, as upstream
does, and `parse_orientation` returns `Optional`). Byte slices are `List[UInt8]` plus absolute
offsets into the same list; `payload` fields are copies. `u8`/`u32`/`usize` are `Int`.
"""

from rune_image.decode.orient import Orientation, apply_rgba as orient_apply_rgba

comptime MAX_BOX_DEPTH: Int = 8
"""Maximum ISO-BMFF container nesting depth inspected while reading AVIF orientation boxes."""
comptime MAX_BOXES: Int = 4096
"""Maximum total ISO-BMFF boxes visited during a single AVIF orientation scan."""
comptime MAX_PROPERTIES: Int = 4096
"""Maximum `ipco` item properties collected during a single AVIF orientation scan."""
comptime MAX_ASSOCIATIONS: Int = 4096
"""Maximum `ipma` entries and property associations visited during a single AVIF orientation scan."""


@fieldwise_init
struct AvifOrientation(Copyable, ImplicitlyCopyable):
    """Composed dihedral (`D4`) display transform from AVIF/HEIF `irot` and `imir` item properties.

    Canonical form: apply `cw_turns * 90` degrees clockwise first, then mirror left-to-right when
    `flip_h` is true. Every ordered sequence of `irot` and `imir` properties reduces uniquely to
    one of the 8 elements of `D4`.
    """

    var cw_turns: Int
    """Clockwise 90-degree quarter-turns applied first (`0..=3`)."""
    var flip_h: Bool
    """Horizontal (left-to-right) flip applied after rotation."""

    @staticmethod
    def identity() -> AvifOrientation:
        """Identity transform (no rotation or mirroring)."""
        return AvifOrientation(0, False)

    def apply_irot(mut self, angle: Int):
        """Composes an `irot` property (ISO/IEC 23008-12 6.5.10) after the current transform.

        `angle` (2 LSBs, `0..=3`) specifies `angle * 90` degrees counter-clockwise.
        """
        var cw = (4 - (angle & 0x03)) & 0x03
        if self.flip_h:
            self.cw_turns = (self.cw_turns + 4 - cw) & 0x03
        else:
            self.cw_turns = (self.cw_turns + cw) & 0x03

    def apply_imir(mut self, axis: Int):
        """Composes an `imir` property (ISO/IEC 23008-12 6.5.12) after the current transform.

        `axis` (1 LSB): 0 flips top-to-bottom (vertical mirror); 1 flips left-to-right.
        """
        if (axis & 0x01) == 0:
            # Top-to-bottom flip equals FlipH o Rot180, and Rot180 commutes with FlipH.
            self.cw_turns = (self.cw_turns + 2) & 0x03
        self.flip_h = not self.flip_h

    def apply_rgba(
        self, w: Int, h: Int, var rgba: List[UInt8]
    ) raises -> Tuple[Int, Int, List[UInt8]]:
        """Applies this `D4` transform to a straight-alpha RGBA8 buffer (see `orient.apply_rgba`)."""
        return orient_apply_rgba(self.to_image_orientation(), w, h, rgba^)

    def to_image_orientation(self) -> Orientation:
        """Converts into `decode/orient.mojo` `Orientation` (`Rotate90FlipH` = rotate 90 CW then
        flip horizontally; `Rotate270FlipH` = rotate 270 CW then flip horizontally)."""
        var t = self.cw_turns & 0x03
        if not self.flip_h:
            if t == 0:
                return Orientation.NoTransforms
            if t == 1:
                return Orientation.Rotate90
            if t == 2:
                return Orientation.Rotate180
            return Orientation.Rotate270
        if t == 0:
            return Orientation.FlipHorizontal
        if t == 1:
            return Orientation.Rotate90FlipH
        if t == 2:
            return Orientation.FlipVertical
        return Orientation.Rotate270FlipH


@fieldwise_init
struct ScanBudget(Copyable, ImplicitlyCopyable):
    var boxes_left: Int
    var assocs_left: Int


@fieldwise_init
struct RawBox(Movable):
    var kind: Int
    """Four-character code packed big-endian (see `fcc`)."""
    var payload: List[UInt8]


@fieldwise_init
struct Assoc(Copyable, ImplicitlyCopyable):
    var item_id: Int
    var prop_index: Int


union TransformProp(Copyable, ImplicitlyCopyable):
    case Irot(Int)
    case Imir(Int)
    case Other()


def fcc(s: StaticString) -> Int:
    """Packs a four-character code big-endian, as the ISO-BMFF box type field reads it."""
    var v = 0
    for b in s.as_bytes():
        v = (v << 8) | Int(b)
    return v


def sub_bytes(bytes: List[UInt8], start: Int, end: Int) -> List[UInt8]:
    var out = List[UInt8](capacity=end - start)
    for i in range(start, end):
        out.append(bytes[i])
    return out^


def be_u32(bytes: List[UInt8], off: Int) -> Int:
    return (
        (Int(bytes[off]) << 24)
        | (Int(bytes[off + 1]) << 16)
        | (Int(bytes[off + 2]) << 8)
        | Int(bytes[off + 3])
    )


def be_u64(bytes: List[UInt8], off: Int) -> UInt64:
    var v = UInt64(0)
    for i in range(8):
        v = (v << 8) | UInt64(bytes[off + i])
    return v


def read_u8(data: List[UInt8], mut off: Int) raises -> Int:
    if off + 1 > len(data):
        raise Error("avif orientation: truncated")
    var v = Int(data[off])
    off += 1
    return v


def read_u16(data: List[UInt8], mut off: Int) raises -> Int:
    if off + 2 > len(data):
        raise Error("avif orientation: truncated")
    var v = (Int(data[off]) << 8) | Int(data[off + 1])
    off += 2
    return v


def read_u32(data: List[UInt8], mut off: Int) raises -> Int:
    if off + 4 > len(data):
        raise Error("avif orientation: truncated")
    var v = be_u32(data, off)
    off += 4
    return v


def fullbox_header(data: List[UInt8]) raises -> Tuple[Int, Int]:
    """`(version, flags)` of a full box; the payload proper starts at offset 4."""
    if len(data) < 4:
        raise Error("avif orientation: truncated fullbox")
    var flags = (Int(data[1]) << 16) | (Int(data[2]) << 8) | Int(data[3])
    return (Int(data[0]), flags)


def next_box(
    bytes: List[UInt8], mut pos: Int, mut budget: ScanBudget, mut out: RawBox
) raises -> Bool:
    """Reads the box at `pos` into `out`; returns False at the end of `bytes`."""
    var n = len(bytes)
    if pos == n:
        return False
    if pos > n or budget.boxes_left == 0:
        raise Error("avif orientation: box budget")
    budget.boxes_left -= 1

    if pos + 8 > n:
        raise Error("avif orientation: truncated box header")
    var size32 = be_u32(bytes, pos)
    var kind = be_u32(bytes, pos + 4)
    var hdr_end = pos + 8
    var payload_start: Int
    var end: Int
    if size32 == 0:
        payload_start = hdr_end
        end = n
    elif size32 == 1:
        var wide_end = pos + 16
        if wide_end > n:
            raise Error("avif orientation: truncated largesize")
        var size64 = be_u64(bytes, hdr_end)
        if size64 < UInt64(16):
            raise Error("avif orientation: bad largesize")
        if size64 > UInt64(n - pos):
            raise Error("avif orientation: box past end")
        end = pos + Int(size64)
        payload_start = wide_end
    elif size32 < 8:
        raise Error("avif orientation: bad box size")
    else:
        if size32 > n - pos:
            raise Error("avif orientation: box past end")
        end = pos + size32
        payload_start = hdr_end

    if kind == fcc("uuid"):
        payload_start += 16
        if payload_start > end:
            raise Error("avif orientation: uuid past end")
    if payload_start > end:
        raise Error("avif orientation: payload past end")
    out = RawBox(kind, sub_bytes(bytes, payload_start, end))
    pos = end
    return True


def parse_ipma(
    data: List[UInt8], mut budget: ScanBudget, mut assocs: List[Assoc]
) raises:
    var hdr = fullbox_header(data)
    var version = hdr[0]
    var flags = hdr[1]
    if version > 1:
        raise Error("avif orientation: ipma version")
    var off = 4
    var entry_count = read_u32(data, off)
    var min_entry = 3 if version == 0 else 5
    if entry_count > (len(data) - off) // min_entry or entry_count > budget.assocs_left:
        raise Error("avif orientation: ipma count")
    var assoc_bytes = 2 if (flags & 1) != 0 else 1

    for _ in range(entry_count):
        if budget.assocs_left == 0:
            raise Error("avif orientation: association budget")
        budget.assocs_left -= 1
        var item_id: Int
        if version == 0:
            item_id = read_u16(data, off)
        else:
            item_id = read_u32(data, off)
        var assoc_count = read_u8(data, off)
        if assoc_count > (len(data) - off) // assoc_bytes or assoc_count > budget.assocs_left:
            raise Error("avif orientation: ipma assoc count")
        for _ in range(assoc_count):
            budget.assocs_left -= 1
            var prop_index: Int
            if (flags & 1) != 0:
                prop_index = read_u16(data, off) & 0x7FFF
            else:
                prop_index = read_u8(data, off) & 0x7F
            if prop_index != 0:
                assocs.append(Assoc(item_id, prop_index - 1))


def parse_ipco(
    data: List[UInt8], depth: Int, mut budget: ScanBudget, mut props: List[TransformProp]
) raises:
    if depth >= MAX_BOX_DEPTH:
        raise Error("avif orientation: depth")
    var pos = 0
    var p = RawBox(0, List[UInt8]())
    while next_box(data, pos, budget, p):
        if len(props) >= MAX_PROPERTIES:
            raise Error("avif orientation: property budget")
        if p.kind == fcc("irot"):
            if len(p.payload) != 1:
                raise Error("avif orientation: irot size")
            props.append(TransformProp.Irot(Int(p.payload[0]) & 0x03))
        elif p.kind == fcc("imir"):
            if len(p.payload) != 1:
                raise Error("avif orientation: imir size")
            props.append(TransformProp.Imir(Int(p.payload[0]) & 0x01))
        else:
            props.append(TransformProp.Other())


def parse_iprp(
    data: List[UInt8],
    depth: Int,
    mut budget: ScanBudget,
    mut props: List[TransformProp],
    mut assocs: List[Assoc],
) raises:
    if depth >= MAX_BOX_DEPTH:
        raise Error("avif orientation: depth")
    var saw_ipco = False
    var pos = 0
    var b = RawBox(0, List[UInt8]())
    while next_box(data, pos, budget, b):
        if b.kind == fcc("ipco"):
            if saw_ipco:
                raise Error("avif orientation: duplicate ipco")
            saw_ipco = True
            parse_ipco(b.payload, depth + 1, budget, props)
        elif b.kind == fcc("ipma"):
            parse_ipma(b.payload, budget, assocs)
        else:
            raise Error("avif orientation: unexpected iprp child")


def parse_meta(
    data: List[UInt8], depth: Int, mut budget: ScanBudget
) raises -> AvifOrientation:
    if depth >= MAX_BOX_DEPTH:
        raise Error("avif orientation: depth")
    var hdr = fullbox_header(data)
    if hdr[0] != 0 or hdr[1] != 0:
        raise Error("avif orientation: meta fullbox")

    var primary_item_id = -1
    var saw_iprp = False
    var props = List[TransformProp]()
    var assocs = List[Assoc]()
    var pos = 4
    var b = RawBox(0, List[UInt8]())

    while next_box(data, pos, budget, b):
        if b.kind == fcc("pitm"):
            if primary_item_id != -1:
                raise Error("avif orientation: duplicate pitm")
            var ph = fullbox_header(b.payload)
            if ph[1] != 0:
                raise Error("avif orientation: pitm flags")
            var off = 4
            if ph[0] == 0:
                primary_item_id = read_u16(b.payload, off)
            elif ph[0] == 1:
                primary_item_id = read_u32(b.payload, off)
            else:
                raise Error("avif orientation: pitm version")
        elif b.kind == fcc("iprp"):
            if saw_iprp:
                raise Error("avif orientation: duplicate iprp")
            saw_iprp = True
            parse_iprp(b.payload, depth + 1, budget, props, assocs)

    if primary_item_id == -1:
        raise Error("avif orientation: no pitm")
    var orientation = AvifOrientation.identity()
    for a in assocs:
        if a.item_id != primary_item_id:
            continue
        if a.prop_index >= len(props):
            continue
        var prop = props[a.prop_index]
        match prop:
            case TransformProp.Irot(angle):
                orientation.apply_irot(angle)
            case TransformProp.Imir(axis):
                orientation.apply_imir(axis)
            case _:
                pass
    return orientation


def parse_top_level(
    bytes: List[UInt8], depth: Int, mut budget: ScanBudget
) raises -> AvifOrientation:
    if depth >= MAX_BOX_DEPTH:
        raise Error("avif orientation: depth")
    var pos = 0
    var saw_meta = False
    var parsed = AvifOrientation.identity()
    var b = RawBox(0, List[UInt8]())
    while next_box(bytes, pos, budget, b):
        if b.kind == fcc("meta"):
            if saw_meta:
                raise Error("avif orientation: duplicate meta")
            saw_meta = True
            parsed = parse_meta(b.payload, depth + 1, budget)
    if not saw_meta:
        raise Error("avif orientation: no meta")
    return parsed


def parse_orientation(bytes: List[UInt8]) -> Optional[AvifOrientation]:
    """Parses the composed primary-item `irot`/`imir` orientation from an ISO-BMFF AVIF container.

    Bounds-checked with explicit box-depth, box-count, property-count, and association caps, so
    malformed, truncated, zero-size, or deeply nested inputs return `None` without panicking.
    """
    var budget = ScanBudget(MAX_BOXES, MAX_ASSOCIATIONS)
    try:
        return Optional[AvifOrientation](parse_top_level(bytes, 0, budget))
    except:
        return None
