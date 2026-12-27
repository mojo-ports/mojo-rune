# Rust-backed directory reader fixtures from installed/sfnt.rs::sfnt_table_records.

@fieldwise_init
struct SfntRecordsCase(Movable):
    var data: List[UInt8]
    var index: UInt32
    var expected: Optional[List[UInt8]]


def _put_u16(mut data: List[UInt8], pos: Int, value: UInt16):
    data[pos] = UInt8(value >> UInt16(8))
    data[pos + 1] = UInt8(value & UInt16(0xFF))


def _put_u32(mut data: List[UInt8], pos: Int, value: UInt32):
    data[pos] = UInt8((value >> UInt32(24)) & UInt32(0xFF))
    data[pos + 1] = UInt8((value >> UInt32(16)) & UInt32(0xFF))
    data[pos + 2] = UInt8((value >> UInt32(8)) & UInt32(0xFF))
    data[pos + 3] = UInt8(value & UInt32(0xFF))


def _put_face(mut data: List[UInt8], pos: Int, flavor: String = "OTTO", count: UInt16 = 1):
    for i in range(4):
        data[pos + i] = flavor.as_bytes()[i]
    _put_u16(data, pos + 4, count)
    if count > 0:
        for i in range(16):
            data[pos + 12 + i] = UInt8(0xA0 + i)


def sfnt_records_cases() -> List[SfntRecordsCase]:
    var valid = List[UInt8](length=28, fill=0)
    _put_face(valid, 0, "OTTO", 1)
    var ttc = List[UInt8](length=76, fill=0)
    ttc[0] = 0x74
    ttc[1] = 0x74
    ttc[2] = 0x63
    ttc[3] = 0x66
    _put_u32(ttc, 8, UInt32(2))
    _put_u32(ttc, 12, UInt32(20))
    _put_u32(ttc, 16, UInt32(48))
    _put_face(ttc, 20, "true", 1)
    _put_face(ttc, 48, "typ1", 1)
    var bad_magic = List[UInt8](copy=valid)
    bad_magic[0] = 0x78
    var zero_tables = List[UInt8](copy=valid)
    _put_u16(zero_tables, 4, UInt16(0))
    var too_many = List[UInt8](length=12, fill=0)
    too_many[0] = 0
    too_many[1] = 1
    _put_u16(too_many, 4, UInt16(1025))
    var truncated = List[UInt8](length=27, fill=0)
    truncated[1] = 1
    _put_u16(truncated, 4, UInt16(1))
    var expected = List[UInt8](capacity=16)
    for i in range(16):
        expected.append(UInt8(0xA0 + i))
    return [
        SfntRecordsCase(List[UInt8](copy=valid), UInt32(0), Optional[List[UInt8]](expected.copy())),
        SfntRecordsCase(List[UInt8](copy=ttc), UInt32(0), Optional[List[UInt8]](expected.copy())),
        SfntRecordsCase(List[UInt8](copy=ttc), UInt32(1), Optional[List[UInt8]](expected.copy())),
        SfntRecordsCase(List[UInt8](copy=ttc), UInt32(2), Optional[List[UInt8]]()),
        SfntRecordsCase(List[UInt8](copy=valid), UInt32(1), Optional[List[UInt8]]()),
        SfntRecordsCase(bad_magic^, UInt32(0), Optional[List[UInt8]]()),
        SfntRecordsCase(zero_tables^, UInt32(0), Optional[List[UInt8]]()),
        SfntRecordsCase(too_many^, UInt32(0), Optional[List[UInt8]]()),
        SfntRecordsCase(truncated^, UInt32(0), Optional[List[UInt8]]()),
    ]
