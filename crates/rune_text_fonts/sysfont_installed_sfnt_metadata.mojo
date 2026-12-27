# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/installed/sfnt.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from rune_text_fonts.sysfont_fvar_weight_axis import fvar_wght_axis
from rune_text_fonts.sysfont_os2_metadata import Os2Metadata, read_os2_metadata
from rune_text_fonts.sysfont_sfnt_family_name import sfnt_family_name
from rune_text_fonts.sysfont_sfnt_records import sfnt_table_records


@fieldwise_init
struct InstalledSfntMetadata(Movable):
    var family: String
    var weight_class: Optional[UInt16]
    var wght_axis: Optional[Tuple[Float32, Float32]]
    var monospace: Bool


def _read_u32(data: List[UInt8], pos: Int) -> UInt32:
    return (
        (UInt32(data[pos]) << UInt32(24))
        | (UInt32(data[pos + 1]) << UInt32(16))
        | (UInt32(data[pos + 2]) << UInt32(8))
        | UInt32(data[pos + 3])
    )


def _table_bytes(data: List[UInt8], records: List[UInt8], tag: String) -> Optional[List[UInt8]]:
    var wanted = tag.as_bytes()
    if len(wanted) != 4:
        return None
    var found = False
    var offset = UInt32(0)
    var length = UInt32(0)
    for i in range(len(records) // 16):
        var base = i * 16
        var matches = True
        for j in range(4):
            if records[base + j] != wanted[j]:
                matches = False
                break
        if matches:
            offset = _read_u32(records, base + 8)
            length = _read_u32(records, base + 12)
            found = True
    if not found:
        return None
    var start = Int(offset)
    var size = Int(length)
    if start > len(data) or size > len(data) - start:
        return None
    var out = List[UInt8](capacity=size)
    for pos in range(start, start + size):
        out.append(data[pos])
    return Optional[List[UInt8]](out^)


def read_installed_sfnt_metadata(data: List[UInt8], index: UInt32 = 0) -> Optional[InstalledSfntMetadata]:
    var records = sfnt_table_records(data, index)
    if not records:
        return None
    var name_table = _table_bytes(data, records.value(), "name")
    if not name_table or len(name_table.value()) < 6 or len(name_table.value()) > 256 * 1024:
        return None
    var family = sfnt_family_name(name_table.value())
    if not family:
        return None
    var os2 = _table_bytes(data, records.value(), "OS/2")
    var post = _table_bytes(data, records.value(), "post")
    var fvar = _table_bytes(data, records.value(), "fvar")
    var os2_meta = read_os2_metadata(os2.value()) if os2 else Os2Metadata(Optional[UInt16](), False)
    var axis = (
        fvar_wght_axis(fvar.value())
        if fvar and len(fvar.value()) <= 64 * 1024
        else Optional[Tuple[Float32, Float32]]()
    )
    var fixed_pitch = False
    if post and len(post.value()) >= 16:
        fixed_pitch = _read_u32(post.value(), 12) != UInt32(0)
    return InstalledSfntMetadata(
        family.take(),
        os2_meta.weight_class,
        axis^,
        fixed_pitch or os2_meta.monospace,
    )
