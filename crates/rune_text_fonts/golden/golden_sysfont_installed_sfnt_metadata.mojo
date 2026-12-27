# Rust-backed end-to-end fixtures from installed/sfnt.rs::reader_sfnt_meta.

@fieldwise_init
struct InstalledSfntMetadataCase(Movable):
    var data: List[UInt8]
    var family: String
    var weight: Optional[UInt16]
    var axis: Optional[Tuple[Float32, Float32]]
    var monospace: Bool


def _put_u16(mut data: List[UInt8], pos: Int, value: UInt16):
    data[pos] = UInt8(value >> UInt16(8))
    data[pos + 1] = UInt8(value & UInt16(0xFF))


def _put_u32(mut data: List[UInt8], pos: Int, value: UInt32):
    data[pos] = UInt8((value >> UInt32(24)) & UInt32(0xFF))
    data[pos + 1] = UInt8((value >> UInt32(16)) & UInt32(0xFF))
    data[pos + 2] = UInt8((value >> UInt32(8)) & UInt32(0xFF))
    data[pos + 3] = UInt8(value & UInt32(0xFF))


def _name_table(family: String) -> List[UInt8]:
    var raw = List[UInt8]()
    for byte in family.as_bytes():
        raw.append(UInt8(0))
        raw.append(byte)
    var table = List[UInt8](length=18, fill=0)
    _put_u16(table, 2, UInt16(1))
    _put_u16(table, 4, UInt16(18))
    _put_u16(table, 6, UInt16(3))
    _put_u16(table, 8, UInt16(1))
    _put_u16(table, 10, UInt16(0x0409))
    _put_u16(table, 12, UInt16(16))
    _put_u16(table, 14, UInt16(len(raw)))
    _put_u16(table, 16, UInt16(0))
    for byte in raw:
        table.append(byte)
    return table^


def _table_record(mut data: List[UInt8], index: Int, tag: String, table: List[UInt8]):
    var record = 12 + index * 16
    var bytes = tag.as_bytes()
    for i in range(4):
        data[record + i] = bytes[i]
    _put_u32(data, record + 8, UInt32(len(data)))
    _put_u32(data, record + 12, UInt32(len(table)))
    for byte in table:
        data.append(byte)


def _font(
    family: String,
    weight: UInt16,
    panose_type: UInt8,
    panose_proportion: UInt8,
    fixed_pitch: UInt32,
    with_axis: Bool,
) -> List[UInt8]:
    var count = 3 if not with_axis else 4
    var data = List[UInt8](length=12 + count * 16, fill=0)
    data[1] = 1
    _put_u16(data, 4, UInt16(count))
    var name = _name_table(family)
    var os2 = List[UInt8](length=42, fill=0)
    _put_u16(os2, 4, weight)
    os2[32] = panose_type
    os2[35] = panose_proportion
    var post = List[UInt8](length=16, fill=0)
    _put_u32(post, 12, fixed_pitch)
    _table_record(data, 0, "name", name)
    _table_record(data, 1, "OS/2", os2)
    _table_record(data, 2, "post", post)
    if with_axis:
        var fvar = List[UInt8](length=36, fill=0)
        _put_u16(fvar, 0, UInt16(1))
        _put_u16(fvar, 4, UInt16(16))
        _put_u16(fvar, 8, UInt16(1))
        _put_u16(fvar, 10, UInt16(20))
        fvar[16] = UInt8(0x77)
        fvar[17] = UInt8(0x67)
        fvar[18] = UInt8(0x68)
        fvar[19] = UInt8(0x74)
        _put_u32(fvar, 20, UInt32(0x00640000))
        _put_u32(fvar, 28, UInt32(0x03840000))
        _table_record(data, 3, "fvar", fvar)
    return data^


def installed_sfnt_metadata_cases() -> List[InstalledSfntMetadataCase]:
    return [
        InstalledSfntMetadataCase(
            _font("Inter", UInt16(400), UInt8(2), UInt8(9), UInt32(0), True),
            "Inter", Optional[UInt16](400),
            Optional[Tuple[Float32, Float32]]((Float32(100), Float32(900))), True,
        ),
        InstalledSfntMetadataCase(
            _font("Mono Family", UInt16(1000), UInt8(2), UInt8(8), UInt32(1), False),
            "Mono Family", Optional[UInt16](900), Optional[Tuple[Float32, Float32]](), True,
        ),
        InstalledSfntMetadataCase(
            _font("Invalid Weight", UInt16(0), UInt8(1), UInt8(9), UInt32(0), False),
            "Invalid Weight", Optional[UInt16](), Optional[Tuple[Float32, Float32]](), False,
        ),
    ]
