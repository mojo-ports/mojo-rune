# Rust-backed family-name table fixtures from installed/sfnt.rs::parse_sfnt_family_name.

@fieldwise_init
struct SfntNameRecord(Movable):
    var platform: UInt16
    var encoding: UInt16
    var language: UInt16
    var name_id: UInt16
    var raw: List[UInt8]


@fieldwise_init
struct SfntNameCase(Movable):
    var table: List[UInt8]
    var expected: Optional[String]


def _put_u16(mut data: List[UInt8], pos: Int, value: UInt16):
    data[pos] = UInt8(value >> UInt16(8))
    data[pos + 1] = UInt8(value & UInt16(0xFF))


def _utf16(text: String) -> List[UInt8]:
    var raw = List[UInt8]()
    for cp in text.codepoints():
        if cp <= UInt32(0xFFFF):
            raw.append(UInt8(cp >> UInt32(8)))
            raw.append(UInt8(cp & UInt32(0xFF)))
        else:
            var scalar = cp - UInt32(0x10000)
            var high = UInt32(0xD800) + (scalar >> UInt32(10))
            var low = UInt32(0xDC00) + (scalar & UInt32(0x3FF))
            raw.append(UInt8(high >> UInt32(8)))
            raw.append(UInt8(high & UInt32(0xFF)))
            raw.append(UInt8(low >> UInt32(8)))
            raw.append(UInt8(low & UInt32(0xFF)))
    return raw^


def _utf16_ascii(text: String) -> List[UInt8]:
    var raw = List[UInt8]()
    for byte in text.as_bytes():
        raw.append(UInt8(0))
        raw.append(byte)
    return raw^


def _record(platform: UInt16, encoding: UInt16, language: UInt16, name_id: UInt16, text: String) -> SfntNameRecord:
    return SfntNameRecord(platform, encoding, language, name_id, _utf16_ascii(text))


def _raw_record(
    platform: UInt16, encoding: UInt16, language: UInt16, name_id: UInt16, raw: List[UInt8]
) -> SfntNameRecord:
    return SfntNameRecord(platform, encoding, language, name_id, raw^)


def _table(records: List[SfntNameRecord]) -> List[UInt8]:
    var storage = List[UInt8]()
    var table = List[UInt8](length=6 + len(records) * 12, fill=0)
    _put_u16(table, 2, UInt16(len(records)))
    _put_u16(table, 4, UInt16(6 + len(records) * 12))
    for i in range(len(records)):
        var base = 6 + i * 12
        _put_u16(table, base, records[i].platform)
        _put_u16(table, base + 2, records[i].encoding)
        _put_u16(table, base + 4, records[i].language)
        _put_u16(table, base + 6, records[i].name_id)
        _put_u16(table, base + 8, UInt16(len(records[i].raw)))
        _put_u16(table, base + 10, UInt16(len(storage)))
        for byte in records[i].raw:
            storage.append(byte)
    for byte in storage:
        table.append(byte)
    return table^


def sfnt_family_name_cases() -> List[SfntNameCase]:
    var invalid_offset = _table([
        _record(UInt16(3), UInt16(1), UInt16(0x0409), UInt16(16), "Valid Name")
    ])
    _put_u16(invalid_offset, 6 + 10, UInt16(0xFF00))
    return [
        SfntNameCase(
            _table([
                _record(UInt16(3), UInt16(1), UInt16(0x0409), UInt16(1), "Legacy"),
                _record(UInt16(3), UInt16(10), UInt16(0x0409), UInt16(16), "Typographic"),
            ]),
            Optional[String]("Typographic"),
        ),
        SfntNameCase(
            _table([
                _record(UInt16(3), UInt16(1), UInt16(0x0411), UInt16(16), "First Equal Rank"),
                _record(UInt16(0), UInt16(4), UInt16(0), UInt16(16), "Second Equal Rank"),
            ]),
            Optional[String]("First Equal Rank"),
        ),
        SfntNameCase(
            _table([_record(UInt16(1), UInt16(0), UInt16(0), UInt16(16), "Mac Family")]),
            Optional[String]("Mac Family"),
        ),
        SfntNameCase(invalid_offset^, Optional[String]()),
        SfntNameCase(List[UInt8](), Optional[String]()),
    ]
